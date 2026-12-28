#!/bin/sh

set -e

if [[ ! -d "${CI_ARCHIVE_PATH:-}" ]]; then
  exit 0
fi

if [[ -d "$CI_APP_STORE_SIGNED_APP_PATH" ]]; then
  TESTFLIGHT_DIR_PATH="../TestFlight"
  mkdir -p "$TESTFLIGHT_DIR_PATH"

  BRANCH_NAME=$(git rev-parse --abbrev-ref HEAD)

  git fetch --deepen=3

  echo "Branch: $BRANCH_NAME" > "$TESTFLIGHT_DIR_PATH/WhatToTest.en-US.txt"

  git log -3 --pretty=format:" - %s" >> "$TESTFLIGHT_DIR_PATH/WhatToTest.en-US.txt"
fi
