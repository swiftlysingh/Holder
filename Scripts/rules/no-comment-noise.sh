#!/usr/bin/env bash
# #124 stripped Xcode file banners and MARK separators, but four files kept them.
set -u
cd "$(dirname "$0")/../.."
status=0
files=$(find cards Widgets cardsTests -name '*.swift' 2>/dev/null | sort)

banners=$(
  for f in $files; do
    if head -8 "$f" | grep -qE '^//[[:space:]]+(Created by |[A-Za-z0-9_+ -]+\.swift[[:space:]]*$)'; then
      echo "$f:1: Xcode file banner"
    fi
  done
)
if [ -n "$banners" ]; then
  printf '%s\n' "$banners"
  echo "  ^ Delete the leading '//  File.swift / Created by' block. Git history has the author and date."
  status=1
fi

marks=$(grep -nE '^[[:space:]]*// MARK:' $files /dev/null)
if [ -n "$marks" ]; then
  printf '%s\n' "$marks"
  echo "  ^ Delete the MARK line. Split the file or name the type instead of labelling sections."
  status=1
fi

[ "$status" -eq 0 ] && echo "no-comment-noise: ok"
exit $status
