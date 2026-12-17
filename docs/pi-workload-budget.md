# Workload budget for the 4 GB Pi

Martin uses two web workers, a 32 MB shared cache budget and a six-connection
PostgreSQL pool. The cache stays behind Clerk authentication and intentionally
limits how much tile data Martin keeps in memory. Treat six connections as a
starting point. Measure repeated map pans across several populated layers,
compare p95 tile latency and errors, and adjust the pool if it queues requests
while PostgreSQL has spare CPU and memory. Sample repeated tile requests after
a dataset refresh to verify freshness.

Martin and GeoPulse each use one Envoy worker and recreate their single Pods
during a release. Expect a short interruption for each Deployment, in exchange
for avoiding overlapping tile caches, database connections and application
processes. Test authenticated tiles and the rental API after each rollout.
GeoPulse uses its database-aware readiness route and a 384 MiB Go runtime
memory target. Its Kubernetes memory limit is 1 GiB. Measure RSS, working set
and restart reasons across peak traffic and a rental comparison before changing
hard limits.

## Collect PostgreSQL evidence

Run the read-only inventory against the database behind Martin and GeoPulse
through the existing DBA connection. Run it twice across a representative
traffic window and compare counter deltas. The counters are cumulative since
their reset.

```bash
psql -X --file operations/postgres-performance/audit.sql
```

Look at connection peaks, temp-file growth, and high-scan spatial relations.
The index columns show simple indexes on the geometry column, not expression
indexes or whether a specific query can use an index. Check the actual tile
query with `EXPLAIN` on a representative low-zoom tile. Use
`EXPLAIN (ANALYZE, BUFFERS)` on a verified restore or in a measured maintenance
window. For expensive queries, try a suitable GiST index or simplified
low-zoom data on the restore and compare tile output and p95 latency.

Set server memory only after sizing active sessions and query plans.
`work_mem` can be used multiple times per query and by each parallel worker.
The PostgreSQL runbook governs server changes that could recreate the
production PostGIS pod. [PostgreSQL runbook](postgresql.md)

## Check the second database and host services

The incident pod list included both `postgres-postgresql-0` and
`postgres-restore-0`. The latter serves Martin and GeoPulse, and the rental
comparison also uses it. Audit consumers and backups of both instances before
scheduling changes. Check idle connections and scheduled jobs as well as
workload configuration. Also check Docker workloads separately from K3s
containerd. Keep Traefik for ingress and Envoy for Clerk token validation
unless a tested replacement covers both paths.

Versioned PMTiles are candidates for distribution if you have layers explicitly
approved for public access. Serve them separately from protected Martin routes.
Keep the existing authenticated route for datasets and dynamic tiles until an
equivalent access-controlled cache has been tested.
