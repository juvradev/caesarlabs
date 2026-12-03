#!/usr/bin/env bash
set -euo pipefail

# Fails if any given file contains a plain Kubernetes Secret.
# Sealed Secrets (kind: SealedSecret) do not match.

status=0
for file in "$@"; do
  if grep -nHE '^kind:[[:space:]]*Secret[[:space:]]*$' "$file"; then
    status=1
  fi
done

if [ "$status" -ne 0 ]; then
  echo "Plain Secrets must not be committed. Seal them with kubeseal (*.sealed.yaml)."
fi

exit "$status"
