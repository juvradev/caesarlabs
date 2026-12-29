#!/usr/bin/env bash
# Fails if a route outside apps/public uses the public entry point.
set -euo pipefail

cd "$(dirname "$0")/.."

failed=0
for dir in infrastructure/controllers infrastructure/configs monitoring apps/internal/*/; do
  echo "Checking ${dir}"
  rendered=$(kustomize build --enable-helm "$dir")
  hits=$(yq -N 'select(
      (.kind == "IngressRoute*" and (.spec.entryPoints // [] | contains(["public"]))) or
      (.kind == "Ingress" and (.metadata.annotations["traefik.ingress.kubernetes.io/router.entrypoints"] // "" | test("public")))
    ) | .kind + "/" + .metadata.name' <<<"$rendered")
  if [ -n "$hits" ]; then
    echo "ERROR: public route outside apps/public in ${dir}: ${hits}"
    failed=1
  fi
done

exit "$failed"
