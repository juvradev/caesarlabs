#!/usr/bin/env bash
set -euo pipefail

# Checks the rules of every PrometheusRule manifest with promtool.
# promtool expects a plain rule file (groups: ...), so the spec is extracted first.
# Files without a PrometheusRule are skipped.
# without yq every file would be skipped and the check would pass silently
command -v yq >/dev/null || { echo "yq is required"; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

status=0
for file in "$@"; do
  if ! yq -e 'select(.kind == "PrometheusRule")' "$file" >/dev/null 2>&1; then
    continue
  fi
  yq 'select(.kind == "PrometheusRule") | .spec' "$file" > "$tmp/rules.yaml"
  echo "==> $file"
  promtool check rules --lint=all --lint-fatal "$tmp/rules.yaml" || status=1
done

exit "$status"
