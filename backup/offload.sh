#!/usr/bin/env bash
# Docker Desktop client on a trusted Mac. No secrets in arguments or on disk.
set -euo pipefail
umask 077
context=${1:?Supply the serving Kubernetes context}
cd "$(dirname "$0")/.."
client=$(awk '/image: ghcr.io/{print $2}' infrastructure/database/backups/cronjob.yaml)
kube() { kubectl --context="$context" "$@"; }
log=$(mktemp)
forward=''
cleanup() {
  if [[ -n "$forward" ]]; then kill "$forward" 2>/dev/null || true; fi
  rm -f "$log"
}
trap cleanup EXIT
kube -n database port-forward --address 127.0.0.1 pod/postgres-postgresql-0 :5432 >"$log" 2>&1 &
forward=$!
for _ in {1..60}; do
  grep -q '^Forwarding from 127.0.0.1:' "$log" && break
  kill -0 "$forward" || break
  sleep 1
done
port=$(sed -nE 's/^Forwarding from 127\.0\.0\.1:([0-9]+) .*/\1/p' "$log")
[[ "$port" =~ ^[0-9]+$ ]] || { echo 'PostgreSQL tunnel unavailable' >&2; exit 1; }
kube -n database get secret postgres-backup-storage postgres-auth-secret -o json |
  jq -e '.items | map(.data) | add | {AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY, RESTIC_PASSWORD, RESTIC_REPOSITORY, password: .["postgres-password"]}' |
  docker run --rm -i --env-file infrastructure/database/backups/settings.env \
    -e PGHOST=host.docker.internal -e PGPORT="$port" -e BACKUP_WORK_DIR=/tmp/drill \
    --entrypoint bash "$client" -ec '
      creds=$(jq -e .)
      for key in AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY RESTIC_PASSWORD RESTIC_REPOSITORY password; do
        value=$(jq -er --arg key "$key" ".[\$key] | @base64d" <<< "$creds")
        if [[ "$key" == password ]]; then export PGPASSWORD="$value"; else export "$key=$value"; fi
      done
      psql -X -w -v ON_ERROR_STOP=1 -d geopulse -c "SELECT 1 FROM public.offers LIMIT 1"
      exec bash /opt/backup/backup.sh backup'
