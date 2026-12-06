#!/usr/bin/env bash
# Runs every Scripts/rules/*.sh. Needs only bash and grep, so it runs on Linux CI and on a Mac.
set -u
cd "$(dirname "$0")/.."
status=0
for rule in Scripts/rules/*.sh; do
  echo "== $(basename "$rule")"
  bash "$rule" || status=1
done
exit $status
