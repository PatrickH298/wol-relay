FROM python:3.15-alpine

# Unbuffered so log lines reach `docker logs` immediately.
ENV PYTHONUNBUFFERED=1

COPY wol_relay.py /app/wol_relay.py

# Overridden by `user:` in compose; this is just a non-root default.
USER 65534:65534

# Reads the config named by WOL_RELAY_CONFIG (else /etc/wol-relay/config.json),
# as the relay does; it never sees the relay's own --config. --start-interval
# probes every second until the first success, so `docker compose up --wait`
# returns as soon as the relay listens instead of after the 30 s interval
# (engines before Docker 25 ignore it and wait for the interval).
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --start-interval=1s --retries=3 \
    CMD ["python3", "-I", "/app/wol_relay.py", "--healthcheck"]

ENTRYPOINT ["python3", "-I", "/app/wol_relay.py"]
