#!/usr/bin/env bash
set -euo pipefail

# Checks the Grafana dashboards: valid JSON, a fixed uid, no uid used twice.
# Always checks the whole folder, a duplicate uid involves files that did not change.

dir="${1:-monitoring/configs/dashboards}"

status=0
for file in "$dir"/*.json; do
  if ! jq empty "$file"; then
    echo "$file: invalid JSON"
    status=1
  elif ! jq -e '.uid | type == "string" and length > 0' "$file" >/dev/null; then
    echo "$file: uid missing"
    status=1
  fi
done

if [ "$status" -eq 0 ]; then
  duplicates="$(jq -r '.uid' "$dir"/*.json | sort | uniq -d)"
  if [ -n "$duplicates" ]; then
    echo "uid used more than once: $duplicates"
    status=1
  fi
fi

exit "$status"
