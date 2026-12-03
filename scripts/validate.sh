#!/usr/bin/env bash
set -euo pipefail

KUBECONFORM_FLAGS=(
  -strict
  -summary
  -skip Secret
  -ignore-missing-schemas
  -schema-location default
  -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
)

found=0
while IFS= read -r dir; do
  found=1
  echo "==> $dir"
  kustomize build --enable-helm "$dir" | kubeconform "${KUBECONFORM_FLAGS[@]}"
done < <(find . -name kustomization.yaml -not -path '*/charts/*' -exec dirname {} \; | sort)

if [ "$found" -eq 0 ]; then
  echo "No kustomization.yaml found, nothing to validate."
fi
