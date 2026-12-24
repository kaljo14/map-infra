-- Run once in geopulse after creating a dedicated non-owner login.
GRANT CONNECT ON DATABASE geopulse TO rental_publisher;
GRANT USAGE ON SCHEMA public TO rental_publisher;
GRANT SELECT, UPDATE(last_successful_cursor) ON sources TO rental_publisher;
GRANT SELECT, INSERT, UPDATE ON ingestion_runs, offers TO rental_publisher;
GRANT SELECT, INSERT ON offer_observations TO rental_publisher;
GRANT INSERT ON offer_events, scan_reused_observations TO rental_publisher;
GRANT USAGE ON SEQUENCE offer_observations_id_seq, offer_events_id_seq TO rental_publisher;
