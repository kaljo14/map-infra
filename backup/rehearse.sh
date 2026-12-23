#!/usr/bin/env bash
# Read R2 via the selected cluster's secret. PostgreSQL has no network interface.
set -euo pipefail
context=${1:?Supply Kubernetes context and explicit snapshot ID}
snapshot=${2:?Supply explicit snapshot ID}
[[ "$snapshot" =~ ^[a-f0-9]{8,64}$ ]] || exit 2
cd "$(dirname "$0")/.."
client=$(awk '/image: ghcr.io/{print $2}' infrastructure/database/backups/cronjob.yaml)
server=$(awk '/image: ghcr.io/{print $2}' operations/postgres-restore/server.yaml)
socket=$(docker volume create)
db=''
cleanup() {
  if [[ -n "$db" ]]; then docker rm -fv "$db" >/dev/null; fi
  docker volume rm "$socket" >/dev/null
}
trap cleanup EXIT
db=$(docker run -d --network none -v "$socket:/var/run/postgresql" \
  -e POSTGRES_USER=drill_admin -e POSTGRES_DB=postgres -e POSTGRES_HOST_AUTH_METHOD=trust \
  "$server" -c listen_addresses=)
for _ in {1..60}; do
  if docker exec "$db" sh -c 'test "$(cat /proc/1/comm)" = postgres && pg_isready -U drill_admin -d postgres' >/dev/null; then break; fi
  sleep 1
done
docker exec "$db" pg_isready -U drill_admin -d postgres
kubectl --context="$context" -n database get secret postgres-backup-storage -o json |
  docker run --rm -i -v "$socket:/var/run/postgresql" --env-file infrastructure/database/backups/settings.env \
    -e PGHOST=/var/run/postgresql -e PGUSER=drill_admin -e BACKUP_WORK_DIR=/tmp/drill \
    --entrypoint bash "$client" -ec '
      creds=$(jq -e .data)
      for key in AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY RESTIC_PASSWORD RESTIC_REPOSITORY; do
        value=$(jq -er --arg key "$key" ".[\$key] | @base64d" <<< "$creds")
        export "$key=$value"
      done
      exec bash /opt/backup/backup.sh restore --snapshot "$1" --confirm-target "$PGHOST"
    ' _ "$snapshot"
docker exec -i "$db" psql -X -v ON_ERROR_STOP=1 -U drill_admin -d geopulse <<'SQL'
SELECT postgis_full_version();
SELECT version,dirty FROM schema_migrations;
SET ROLE geopulse;
SELECT source,lifecycle,count(*),count(location) AS pinned FROM offers GROUP BY 1,2 ORDER BY 1,2;
SELECT count(*) AS places FROM places;
SELECT count(*) AS population_cells FROM population_grid;
-- Older snapshots may predate the picker. Require the precise delivery when
-- the caller supplies one, without changing historical rehearsal behaviour.
SQL
if [[ -n "${EXPECTED_CADASTRE:-}" ]]; then
  docker exec -i "$db" psql -X -v ON_ERROR_STOP=1 -U drill_admin -d geopulse \
    -v delivery="$EXPECTED_CADASTRE" <<'SQL'
SET ROLE geopulse;
SELECT 1 / (EXISTS (SELECT FROM cadastre_current WHERE dataset_id=:'delivery'))::int AS active_delivery;
SELECT count(*) AS buildings FROM cadastre_buildings JOIN cadastre_current USING (dataset_id);
SELECT count(*) AS units FROM cadastre_units JOIN cadastre_current USING (dataset_id);
SELECT 1 / (EXISTS (SELECT FROM cadastre_units JOIN cadastre_current USING (dataset_id)
  WHERE building_id='68134.105.59.2' AND unit_id='68134.105.59.2.5'
  AND floor='3' AND area=76.5))::int AS reference_unit;
SELECT count(resolution) AS resolved_rows FROM rental_map;
SQL
fi
docker exec -i "$db" psql -X -v ON_ERROR_STOP=1 -U drill_admin -d geopulse <<'SQL'
SET ROLE geopulse;
WITH tile AS (SELECT ST_TileEnvelope(10,578,377) AS bounds),
features AS (SELECT ST_AsMVTGeom(ST_Transform(location,3857),bounds) AS geom
 FROM places,tile WHERE ST_Intersects(location,ST_Transform(bounds,4326)))
SELECT length(ST_AsMVT(features,'places')) AS tile_bytes FROM features \gset
SELECT :tile_bytes AS tile_bytes;
SELECT 1 / ((:tile_bytes > 0 AND EXISTS (SELECT FROM offers WHERE lifecycle='active')
 AND NOT EXISTS (SELECT FROM schema_migrations WHERE dirty))::int) AS passed;
SQL
echo "Restore and checks took $SECONDS seconds"
