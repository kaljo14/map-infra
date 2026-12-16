-- Only for the empty, dependency-free view in the recovered Sofia database.
-- Keep the previous definition available for rollback.
BEGIN;
SET LOCAL ROLE geopulse;
SET LOCAL jit = off;
SET LOCAL work_mem = '24MB';
SET LOCAL max_parallel_workers_per_gather = 0;
SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '30min';
DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM schema_migrations WHERE version=41 AND dirty)
       OR (SELECT relispopulated FROM pg_class WHERE oid='sofiaplan_pedestrian_syntax_tiles'::regclass)
       OR EXISTS (SELECT FROM pg_depend WHERE refobjid='sofiaplan_pedestrian_syntax_tiles'::regclass AND deptype='n')
    THEN RAISE EXCEPTION 'Unexpected recovery state'; END IF;
END $$;
ALTER MATERIALIZED VIEW sofiaplan_pedestrian_syntax_tiles RENAME TO pedestrian_tiles_empty_recovery;
ALTER INDEX idx_pedestrian_syntax_tiles_geom RENAME TO pedestrian_empty_geom;
ALTER INDEX idx_pedestrian_syntax_tiles_neighborhood RENAME TO pedestrian_empty_neighborhood;
CREATE MATERIALIZED VIEW sofiaplan_pedestrian_syntax_tiles AS
WITH parts AS MATERIALIZED (
    SELECT n.id, part.geom
    FROM sofiaplan_neighborhoods n
    CROSS JOIN LATERAL ST_Subdivide(n.geom, 96) part(geom)
), assignments AS MATERIALIZED (
    -- Strict containment within a piece implies containment in the parent.
    -- Check points on subdivision seams against the original polygon.
    SELECT DISTINCT p.id AS segment, part.id AS district
    FROM parts part
    CROSS JOIN LATERAL (
        SELECT s.id, ST_Centroid(s.geom) AS center
        FROM sofiaplan_pedestrian_syntax s
        WHERE s.geom && part.geom AND ST_Covers(part.geom, ST_Centroid(s.geom))
        OFFSET 0
    ) p
    WHERE CASE WHEN ST_Contains(part.geom, p.center) THEN true
               ELSE (SELECT ST_Contains(n.geom, p.center)
                     FROM sofiaplan_neighborhoods n WHERE n.id = part.id) END
)
SELECT
    id,
    score,
    choice,
    connectivity,
    segment_length,
    neighborhood,
    PERCENT_RANK() OVER (
        PARTITION BY neighborhood_id
        ORDER BY score
    ) AS local_percentile,
    geom::geometry(Geometry, 4326) AS geom
FROM (
    SELECT
        p.id,
        COALESCE((p.properties->>'t1024_inte')::numeric, 0)  AS score,
        COALESCE((p.properties->>'t1024_choi')::numeric, 0)  AS choice,
        COALESCE((p.properties->>'connectivi')::numeric, 0)  AS connectivity,
        COALESCE((p.properties->>'segment_le')::numeric, 0)  AS segment_length,
        n.id                                                  AS neighborhood_id,
        (n.properties->>'kvname')                            AS neighborhood,
        p.geom
    FROM sofiaplan_pedestrian_syntax p
    LEFT JOIN assignments a ON a.segment = p.id
    LEFT JOIN sofiaplan_neighborhoods n ON n.id = a.district
) matched;

-- Spatial index so Martin (and PostGIS) can efficiently clip to tile bbox.
CREATE INDEX idx_pedestrian_syntax_tiles_geom
    ON sofiaplan_pedestrian_syntax_tiles USING GIST(geom);

-- Optional: speed up neighbourhood-filter queries from the frontend.
CREATE INDEX idx_pedestrian_syntax_tiles_neighborhood
    ON sofiaplan_pedestrian_syntax_tiles (neighborhood);

ANALYZE sofiaplan_pedestrian_syntax_tiles;
DO $$
BEGIN
    IF NOT (SELECT count(*)=305500 AND count(neighborhood)=305500 AND count(DISTINCT id)=305500
            AND sum(id)=766833869750 AND sum(score)=3687845085.3511749
            FROM sofiaplan_pedestrian_syntax_tiles)
    THEN RAISE EXCEPTION 'Unexpected pedestrian projection'; END IF;
END $$;
COMMIT;
