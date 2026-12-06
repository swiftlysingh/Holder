#!/usr/bin/env bash
# Main-thread hang sinks that Sentry caught in production (HOLDER-IOS-F, -G, -J).
# Fails when a file holds more banned calls than Scripts/rules/hang-safe.baseline allows.
set -u
cd "$(dirname "$0")/../.."
baseline=Scripts/rules/hang-safe.baseline
status=0

ANIMATION='withAnimation[[:space:]]*[({]|\b(animation|transition|matchedGeometryEffect|contentTransition)\('

swift_hits() {
  grep -rnE --include='*.swift' "$1" cards Widgets 2>/dev/null \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' \
    | grep -v 'contentTransition(\.identity)'
}

allowed() {
  awk -v f="$1" '$1 == f { print $2; found = 1 } END { if (!found) print 0 }' "$baseline" 2>/dev/null
}

check() {
  local pattern=$1 fix=$2 hits file count
  hits=$(swift_hits "$pattern") || true
  [ -z "$hits" ] && return
  while IFS= read -r file; do
    count=$(printf '%s\n' "$hits" | grep -c "^$file:")
    if [ "$count" -gt "$(allowed "$file")" ]; then
      printf '%s\n' "$hits" | grep "^$file:"
      echo "  ^ $file has $count of these; $(allowed "$file") allowed. $fix"
      status=1
    fi
  done < <(printf '%s\n' "$hits" | cut -d: -f1 | sort -u)
}

check "$ANIMATION" \
  "Animating Text hangs the main thread. Use HangSafeUI.withoutTextAnimation { } or .withoutInterpolatingText() from cards/Extensions.swift. If this animation never touches Text, ask the owner to raise this file's count in $baseline."

# The image check has no baseline: nothing may decode card photos on the main thread.
IMAGE_FIX="UIImage(data:) / NSImage(data:) defer full-resolution decode to first paint on the main thread. Use CardImageData.decodeOffMain or CardImageData.downsampledImage from cards/Platform/PlatformTypes.swift."
image_hits=$(
  find cards Widgets -name '*.swift' -exec awk '
    BEGIN {
      initializer = "(^|[^[:alnum:]_])(UIImage|NSImage|PlatformImage)([[:space:]]*\\.init)?[[:space:]]*"
      opening = "\\([[:space:]]*"
      label = "(data|contentsOf|contentsOfFile|byReferencing(File)?)[[:space:]]*"
    }
    FNR == 1 { pending = "" }
    /^[[:space:]]*(\/\/|$)/ { next }
    {
      source = pending $0
      if (match(source, initializer opening label ":")) {
        if (RSTART < length(pending)) print FILENAME ":" start ":" source
        else print FILENAME ":" FNR ":" $0
      }
      # Keep only an unfinished initializer so matches cannot span unrelated code.
      if (match(source, initializer "(" opening "(" label ")?)?$")) {
        if (RSTART >= length(pending)) start = FNR
        pending = substr(source, RSTART) " "
      } else {
        pending = ""
      }
    }
  ' {} +
)
if [ -n "$image_hits" ]; then
  printf '%s\n' "$image_hits"
  echo "  ^ $IMAGE_FIX"
  status=1
fi

[ "$status" -eq 0 ] && echo "hang-safe: ok"
exit $status
