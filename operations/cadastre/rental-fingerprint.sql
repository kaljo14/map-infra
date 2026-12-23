-- Production compatibility repair for schema 56 on hosts without MD5.
-- Run as the rental_inputs owner. Never change identity under saved reviews.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '20s';
LOCK TABLE rental_reviews IN SHARE MODE;
DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM schema_migrations WHERE version=56 AND NOT dirty)
       OR EXISTS (SELECT FROM rental_reviews) THEN
        RAISE EXCEPTION 'Requires clean schema 56 and no rental reviews';
    END IF;
END $$;

CREATE OR REPLACE VIEW rental_inputs AS
 SELECT o.source,o.external_id,o.current_observation,o.location,c.dataset_id,b.fields,
   encode(sha256(convert_to(jsonb_build_array(1,c.dataset_id,o.match_generation,
     rental_evidence(b.fields),ST_AsEWKB(o.location))::text,'UTF8')),'hex') fingerprint,
   b.fields->>'property_type'='Парцел/Терен' land,
   o.location IS NOT NULL AND count(*) OVER (PARTITION BY o.source,ST_AsEWKB(o.location))>1 shared
 FROM offers o JOIN offer_observations b ON b.id=o.current_observation CROSS JOIN cadastre_current c
 WHERE o.source IN ('address','bgproperties','home2u') AND o.lifecycle='active';

DO $$
BEGIN
    IF EXISTS (SELECT FROM rental_inputs WHERE length(fingerprint) IS DISTINCT FROM 64) THEN
        RAISE EXCEPTION 'Unexpected fingerprint';
    END IF;
    PERFORM resolution FROM rental_map LIMIT 1;
END $$;
COMMIT;
