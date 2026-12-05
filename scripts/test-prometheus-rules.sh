#!/usr/bin/env bash
set -euo pipefail

# Runs the promtool unit tests (*.test.yaml) for the PrometheusRule manifests.
# promtool cannot read PrometheusRule manifests, so the spec of every manifest in a
# test's folder is extracted into a temporary copy of that folder first. A test file
# names the manifest it tests in rule_files, e.g. "fritzbox.yaml".

# without yq no rule file would be extracted and every test would fail with a confusing error
command -v yq >/dev/null || { echo "yq is required"; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

status=0
found=0
while IFS= read -r test; do
  found=1
  dir="$(dirname "$test")"
  work="$tmp/$dir"
  if [ ! -d "$work" ]; then
    mkdir -p "$work"
    for file in "$dir"/*.yaml; do
      if yq -e 'select(.kind == "PrometheusRule")' "$file" >/dev/null 2>&1; then
        yq 'select(.kind == "PrometheusRule") | .spec' "$file" > "$work/$(basename "$file")"
      fi
    done
  fi
  cp "$test" "$work/"
  echo "==> $test"
  promtool test rules "$work/$(basename "$test")" || status=1
done < <(git ls-files '*.test.yaml')

if [ "$found" -eq 0 ]; then
  echo "No *.test.yaml found, nothing to test."
fi

exit "$status"
