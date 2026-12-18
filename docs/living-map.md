# Living map on the Pi

The frontend and API image pins live in their respective deployment manifests. The frontend passes the Clerk bearer token through nginx to Envoy on the places-scraper Service. Only the internal application container listens on 8080 for direct API reads. Never set LOCAL_MAP or VITE_LOCAL_GUEST on this deployment.

## Recovery prerequisites

The app connects to geopulse through places-scraper-secret. The old database-restore namespace is outside Flux and is not the active database endpoint. See [the database runbook](postgresql.md) before changing either server.

For the December incident, migration 41 had failed because the pedestrian materialized view was empty after restore. The guarded SQL in operations/postgres-restore/pedestrian-recovery.sql is specific to that snapshot. It retains the old empty definition and assigns segments using subdivided neighborhoods, with a parent polygon check at subdivision boundaries. Compare the ordered segment ID and neighborhood checksum with the restored reference before proceeding. Never clear a dirty version without checking every migration effect.

The API requires schema 53, including the April baselines. Load the original BulgarianProperties rows before migration 47 freezes them. Preserve the existing manual listings. Verify both portals, the unplaced queue, history, and populated Martin views before resuming map-apps.

## Weekday rental publication

The rental-shadow CronJob retains its historical name for RBAC. It runs Address.bg, BulgarianProperties and Home2U in separate containers at 09:00, 12:00 and 15:00 Monday through Friday in Europe/Sofia. Each provider commits independently. The monitor sums the last successful job and flags any failed job. Update schedule-since on schedule changes.

Provision a dedicated rental_publisher login in the active geopulse database, apply operations/rental-publisher/grants.sql and supply its connection URL in the lonctus rental-publisher Secret under key url. Keep credentials outside Git. The database currently used by the API is postgres-postgresql.database.svc.cluster.local. Verify the live endpoint before recovery. Never grant the publisher administrative privileges.

Suspend the CronJob and reconcile to pause publication. Inspect ingestion_runs, offers and offer_events by source before resuming. Withdrawals preserve history and require three complete misses across at least 24 hours. Drops above 30 percent fail closed. Roll back by suspending and restoring the previous compatible image pins and worker manifest, retaining schema and offer history.

## Apartment sales

The apartment-sales CronJob runs at minute 20 every three hours UTC, including weekends. Address.bg, BulgarianProperties and Home2U publish independently using the existing rental-publisher Secret and schema 53. Each source uses its own sale history and ingestion lock. The 90-minute collector timeout fits inside the 95-minute job deadline. Overlapping scheduled runs are forbidden.

Check the sale sources in the market monitor and inspect job logs per container. The rental dashboard only tracks rentals. To pause new sales scans, set suspend to true on apartment-sales in Git and reconcile map-apps. Leave the rental job and existing offer history intact.
