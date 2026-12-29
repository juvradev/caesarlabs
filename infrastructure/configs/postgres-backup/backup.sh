#!/bin/sh
# Dumps every CloudNativePG database to /backups/<namespace>/<name>-<UTC time>.dump.
# Runs in the postgres-backup CronJob. How to restore: docs/backup.md
set -eu
umask 077

BACKUP_DIR=/backups
KEEP_DAYS=30

# Usage: backup <namespace> <cluster> <pod> <database>
# Steps are chained with &&: a failed step skips the rest, so old dumps are only
# deleted after a new one was written and checked.
backup() {
  dir="$BACKUP_DIR/$1"
  file="$dir/$2-$(date -u +%Y-%m-%dT%H%M%SZ).dump"

  mkdir -p "$dir" &&
    kubectl exec -n "$1" "$3" -c postgres -- pg_dump --format=custom "$4" > "$file.tmp" &&
    # read the whole dump once, this finds a truncated file
    kubectl exec -i -n "$1" "$3" -c postgres -- pg_restore --file=/dev/null < "$file.tmp" &&
    mv "$file.tmp" "$file" &&
    find "$dir" -name "$2-[0-9][0-9][0-9][0-9]-*.dump" -mtime "+$KEEP_DAYS" -delete &&
    echo "OK $1/$2: $file ($(wc -c < "$file") bytes)"
}

# leftovers of an aborted run
find "$BACKUP_DIR" -name '*.dump.tmp' -delete

clusters="$(kubectl get clusters.postgresql.cnpg.io -A -o jsonpath='{range .items[*]}{.metadata.namespace} {.metadata.name} {.status.currentPrimary} {.spec.bootstrap.initdb.database}{"\n"}{end}')"
if [ -z "$clusters" ]; then
  echo "ERROR: no databases found" >&2
  exit 1
fi

status=0
while read -r namespace cluster pod database; do
  if ! backup "$namespace" "$cluster" "$pod" "$database"; then
    echo "ERROR: backup of $namespace/$cluster failed" >&2
    status=1
  fi
done <<EOF
$clusters
EOF

exit "$status"
