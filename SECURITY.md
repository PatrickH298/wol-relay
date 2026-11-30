# Security policy

This repository holds wol-relay, a small HTTP service that sends Wake-on-LAN
packets for callers holding a token, and its container image. A weakness in
it can let anyone who reaches the relay wake the machines it serves, or learn
which machines and callers it knows.

## Reporting a vulnerability

Please report privately, through GitHub: the repository's **Security** tab,
then **Report a vulnerability**. Do not open a public issue or pull request for
a security problem.

Useful details: the request or configuration concerned, what an attacker can
do, and how to reproduce it against the relay or the published image.

## Scope

- In scope: `wol_relay.py`, the image (`Dockerfile`), the examples and CI in
  this repository.
- Out of scope: vulnerabilities in Python or the base image themselves; report
  those to their projects. New base image versions arrive here through
  Renovate, and the weekly rebuild picks up patches within the current one.
