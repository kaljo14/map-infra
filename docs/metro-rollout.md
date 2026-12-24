# Sofia metro rollout

Deploy in dependency order. The API and Martin share the GeoPulse database. Martin has an explicit source list and mounts its ConfigMap via subPath. Starting this configuration before migration 63 risks interrupting all tile layers.

1. Release **GeoPulse** first with the existing environment. Wait for the new places-scraper image to finish its startup migration. Check readiness and the previous station count. The 24 December 2026 baseline was 47 distinct IDs and 12 on M3. Verify the current feed using the read-only CLI below.
2. Apply **map-infra** after the database and image are ready. Keep the newly released image digest when integrating this branch. The manifest enables daily publication and changes Martin’s pod annotation so the new source takes effect. Wait for both rollouts and the first successful import. Check the service day and tile layers.
3. Release **my-map** after the smoke check passes. Open the infrastructure layers, check that M3 reaches General Vladimir Vazov, M4 ends at Slivnitsa, M1 and M2 have distinct routes, and shared M1/M4 stops show both lines. Switching the plans period should leave 50 operating stop IDs.

## Read-only checks

Set `KUBE_CONTEXT` explicitly to the intended cluster. These commands use the application's existing environment. Avoid printing connection strings.

```sh
kubectl --context="${KUBE_CONTEXT:?}" -n lonctus rollout status deployment/places-scraper
kubectl --context="${KUBE_CONTEXT:?}" -n lonctus exec deployment/places-scraper -c places-scraper -- /metro -action verify
kubectl --context="${KUBE_CONTEXT:?}" -n lonctus rollout status deployment/martin
kubectl --context="${KUBE_CONTEXT:?}" -n lonctus logs deployment/places-scraper -c places-scraper --since=2h | grep -E 'migrations applied|metro (service|refresh)'
```

For an authorized release check, run the two loopback forwards in separate terminals. Close both after verification.

```sh
kubectl --context="${KUBE_CONTEXT:?}" -n lonctus port-forward deployment/places-scraper 18539:8080
kubectl --context="${KUBE_CONTEXT:?}" -n lonctus port-forward deployment/martin 13539:3000
```

```sh
python3 scripts/check_metro.py --api-port 18539 --martin-port 13539
```

The check expects today's Sofia service, 63 memberships across 50 IDs, eight directions and four Martin layers for the same revision. An unknown revision must return an empty tile. For a dated rehearsal add `--date 2026-12-24`. The defaults without port arguments match local Compose. Review these expectations when a service change is confirmed.

## Recovery

If a feed fails validation, the worker keeps the last good revision and retries hourly. For a bad publication use the API image's `/metro -action rollback` with the usual release authorization. This also pauses refresh. Check the previous revision, or the legacy baseline after a first publication. Clear Martin's unversioned cache with a rollout if reverting to legacy service. Verify the repaired feed before using `/metro -action resume` and `/metro -action publish`.

For an application rollback, revert the map first, then the Martin source configuration and refresh setting, then the API image. Preserve the snapshot tables for recovery. Follow [the PostgreSQL runbook](postgresql.md) for any separate database change.
