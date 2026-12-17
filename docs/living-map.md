# Living map on the Pi

The ARM64 frontend comes from my-map commit 6b86dc5. The API comes from geoapi commit 4bd17b4 and the comparison worker from b3e2d0f. The frontend passes the Clerk bearer token through nginx to Envoy on the places-scraper Service. Only the internal application container listens on 8080 for direct API reads. Never set LOCAL_MAP or VITE_LOCAL_GUEST on this deployment.

## Recovery prerequisites

The app and Martin currently use the existing places-scraper-secret connection to the recovered geopulse database. The database-restore namespace is outside Flux. Do not tear it down or assume backups of the separate database namespace cover it. See [the database runbook](postgresql.md) before changing either server.

For the December incident, migration 41 had failed because the pedestrian materialized view was empty after restore. The guarded SQL in operations/postgres-restore/pedestrian-recovery.sql is specific to that snapshot. It retains the old empty definition and assigns segments using subdivided neighborhoods, with a parent polygon check at subdivision boundaries. Compare the ordered segment ID and neighborhood checksum with the restored reference before proceeding. Never clear a dirty version without checking every migration effect.

The API requires schema 47, including the April baselines. Load the original BulgarianProperties rows before migration 47 freezes them. Preserve the existing manual listings. Verify both portals, the unplaced queue, history, and populated Martin views before resuming map-apps.

## Read-only pilot

The rental-shadow CronJob compares Address.bg with the published snapshot at 08:00, 10:00, 12:00, 14:00, 16:00, 18:00 and 20:00 Sofia time. It has no publication or notification path. Provision the rental-shadow Secret in lonctus separately with key url for a dedicated read-only role with SELECT on sources, ingestion_runs, offers and offer_observations. The matching network policy under operations/postgres-restore is manual. Check the completed job logs for compared, missing, changed, and withdrawn counts. The Rental Scrapes dashboard opens at 24 hours and reads up to seven days of outcomes and counts from Prometheus, subject to its 1 GB retention setting. The Pi overview uses the same Prometheus instance. Update the schedule-since annotation when changing the scan hours so monitoring ignores earlier time slots. A successful comparison does not advance the last published scan time.

Keep publication off until the review and rollback exercise are complete. To pause scans, set suspend to true in the CronJob and reconcile. To roll back the UI and API, pin the previous compatible digests in Git and verify Flux readiness. Keep the recovered database, migration history, and Martin configuration intact. The retired tileserver remains at zero replicas. Its lost PVC requires separate storage recovery before use.
