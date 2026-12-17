\set ON_ERROR_STOP on
BEGIN READ ONLY;
SET LOCAL statement_timeout = '5s';

SELECT name, setting, unit, source, pending_restart
FROM pg_settings
WHERE name IN ('shared_buffers', 'work_mem', 'maintenance_work_mem',
               'max_connections', 'max_parallel_workers_per_gather', 'track_io_timing')
ORDER BY name;

SELECT datname, backend_type, state, count(*) AS sessions
FROM pg_stat_activity
WHERE datname IS NOT NULL
GROUP BY datname, backend_type, state
ORDER BY datname, sessions DESC;

SELECT stats_reset, blks_read, blks_hit, temp_files, temp_bytes
FROM pg_stat_database
WHERE datname = current_database();

SELECT
    relation.schemaname,
    relation.relname,
    relation.seq_scan,
    relation.seq_tup_read,
    relation.idx_scan,
    relation.n_live_tup,
    column_info.attname AS spatial_column,
    spatial.indexrelid::regclass AS spatial_index,
    spatial.indisvalid AS index_valid
FROM pg_stat_user_tables AS relation
JOIN pg_attribute AS column_info
  ON column_info.attrelid = relation.relid
 AND column_info.attnum > 0
 AND NOT column_info.attisdropped
JOIN pg_type AS column_type
  ON column_type.oid = column_info.atttypid
 AND column_type.typname IN ('geometry', 'geography')
LEFT JOIN LATERAL (
    SELECT index_info.indexrelid, index_info.indisvalid
    FROM pg_index AS index_info
    JOIN pg_class AS index_relation ON index_relation.oid = index_info.indexrelid
    JOIN pg_am AS access_method ON access_method.oid = index_relation.relam
    WHERE index_info.indrelid = relation.relid
      AND access_method.amname IN ('gist', 'spgist', 'brin')
      AND EXISTS (
          SELECT 1
          FROM unnest(index_info.indkey) WITH ORDINALITY AS key(column_number, position)
          WHERE key.column_number = column_info.attnum
            AND key.position <= index_info.indnkeyatts
      )
) AS spatial ON true
ORDER BY relation.seq_tup_read DESC, relation.relname, column_info.attname
LIMIT 30;

COMMIT;
