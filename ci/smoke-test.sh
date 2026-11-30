#!/usr/bin/env bash
# Start the built image the way compose.example.yaml runs it (non-root,
# read-only, no capabilities, config and a token file in one directory
# mounted at /run/secrets and found through WOL_RELAY_CONFIG) and check the
# HTTP API, Docker's health check and a clean stop end to end. Magic packets
# go to 127.0.0.1 inside the container, so nothing hits a network.
#
# Usage: smoke-test.sh IMAGE VERSION
set -euo pipefail

image="$1"
version="$2"
name="wol-relay-smoke"
config="$(cd "$(dirname "$0")" && pwd)/smoke-config.json"
base="http://127.0.0.1:18098"
failures=0
secrets=$(mktemp -d)

cleanup() {
  echo "--- container logs"
  docker logs "$name" 2>&1 || true
  docker rm --force "$name" >/dev/null 2>&1 || true
  rm -rf "$secrets"
}
trap cleanup EXIT

# Readable by the image's default uid, which the container runs as here.
cp "$config" "$secrets/config.json"
printf 'ci-file-token\n' > "$secrets/ci_file_token"
chmod 0755 "$secrets"
chmod 0444 "$secrets/config.json" "$secrets/ci_file_token"

docker run --detach --name "$name" \
  --publish 127.0.0.1:18098:8098 \
  --read-only --cap-drop ALL --security-opt no-new-privileges:true \
  --volume "$secrets:/run/secrets:ro" \
  --env WOL_RELAY_CONFIG=/run/secrets/config.json \
  --env CI_TOKEN_ALL=ci-env-token \
  "$image" >/dev/null

for _ in $(seq 1 40); do
  if curl --silent --fail "$base/health" >/dev/null; then break; fi
  if [ "$(docker inspect --format '{{.State.Running}}' "$name")" != "true" ]; then
    echo "container exited during startup"; exit 1
  fi
  sleep 0.25
done

# expect NAME EXPECTED_STATUS CURL_ARGS...
expect() {
  local label="$1" want="$2"; shift 2
  local got
  # curl still prints 000 on connection failure; don't let set -e abort.
  got=$(curl --silent --output /dev/null --write-out '%{http_code}' --max-time 15 "$@" || true)
  if [ "$got" = "$want" ]; then
    echo "ok   $label ($got)"
  else
    echo "FAIL $label: expected $want, got $got"
    failures=$((failures + 1))
  fi
}

expect "health"                      200 "$base/health"
expect "wake, env token, * access"   200 -X POST -H "Authorization: Bearer ci-env-token" "$base/wake/ci-other"
expect "wake, inline token, allowed" 200 -X POST -H "Authorization: Bearer ci-limited-inline-token" "$base/wake/ci-target"
expect "wake, token_file, allowed"   200 -X POST -H "Authorization: Bearer ci-file-token" "$base/wake/ci-target"
expect "wake, not in allowed list"   404 -X POST -H "Authorization: Bearer ci-limited-inline-token" "$base/wake/ci-other"
expect "wake, unknown target"        404 -X POST -H "Authorization: Bearer ci-env-token" "$base/wake/nope"
expect "wake, wrong token"           401 -X POST -H "Authorization: Bearer wrong" "$base/wake/ci-target"
expect "wake, no token"              401 -X POST "$base/wake/ci-target"

reported=$(docker run --rm "$image" --version 2>&1 || true)
if [ "$reported" = "wol-relay $version" ]; then
  echo "ok   --version ($reported)"
else
  echo "FAIL --version: expected 'wol-relay $version', got '$reported'"
  failures=$((failures + 1))
fi

health=$(curl --silent --max-time 5 "$base/health" || true)
if [ "$health" = "{\"status\": \"ok\", \"version\": \"$version\"}" ]; then
  echo "ok   /health reports $version"
else
  echo "FAIL /health: got '$health'"
  failures=$((failures + 1))
fi

if docker exec "$name" python3 -I /app/wol_relay.py --healthcheck >/dev/null; then
  echo "ok   in-container --healthcheck"
else
  echo "FAIL in-container --healthcheck"
  failures=$((failures + 1))
fi

# The image's HEALTHCHECK must find the config through WOL_RELAY_CONFIG, and
# its start interval must report healthy within seconds, not after the 30 s
# interval: `docker compose up --wait` waits for exactly this.
health_status=""
for _ in $(seq 1 20); do
  health_status=$(docker inspect --format '{{.State.Health.Status}}' "$name")
  if [ "$health_status" = "healthy" ]; then break; fi
  sleep 0.5
done
if [ "$health_status" = "healthy" ]; then
  echo "ok   Docker reports the container healthy"
else
  echo "FAIL Docker health status is '$health_status' 10 s after the relay answered"
  failures=$((failures + 1))
fi

user=$(docker exec "$name" id -u)
if [ "$user" != "0" ]; then
  echo "ok   runs as non-root (uid $user)"
else
  echo "FAIL container is running as root"
  failures=$((failures + 1))
fi

# Last, as it stops the container. As PID 1, the relay must handle SIGTERM
# itself: otherwise Docker waits out the stop timeout and then kills it.
stop_start=$(date +%s)
docker stop --time 30 "$name" >/dev/null
stop_seconds=$(( $(date +%s) - stop_start ))
exit_code=$(docker inspect --format '{{.State.ExitCode}}' "$name")
if [ "$stop_seconds" -le 5 ] && [ "$exit_code" = "0" ]; then
  echo "ok   stops on SIGTERM (${stop_seconds} s, exit code 0)"
else
  echo "FAIL stop took ${stop_seconds} s with exit code $exit_code (want at most 5 s and 0)"
  failures=$((failures + 1))
fi

if [ "$failures" -ne 0 ]; then
  echo "$failures check(s) failed"
  exit 1
fi
echo "all checks passed"
