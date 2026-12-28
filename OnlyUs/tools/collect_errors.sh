#!/bin/bash
# Prints compiler errors from an xcodebuild log as one GitHub annotation, so
# a failed cloud build shows exactly which lines need fixing.
log="$1"
errors=$(grep -E "(error:|fatal error|BUILD FAILED|ld: |Undefined symbol)" "$log" | sort -u | head -n "${2:-80}")
if [ -n "$errors" ]; then
  encoded=$(printf '%s' "$errors" | sed -e 's/%/%25/g' | awk 'BEGIN{ORS="%0A"}{print}')
  echo "::error title=Build errors::${encoded}"
fi
