-- Project renamed from amem to Hongandi: databases created before the rename
-- carry the text search configurations under their former names. Renaming
-- keeps their OIDs, so stored tsvectors and indexes stay valid.
DO $$
DECLARE cfg text;
BEGIN
  FOREACH cfg IN ARRAY ARRAY['simple', 'fr', 'en'] LOOP
    IF EXISTS (SELECT 1 FROM pg_ts_config WHERE cfgname = 'amem_' || cfg)
       AND NOT EXISTS (SELECT 1 FROM pg_ts_config WHERE cfgname = 'hongandi_' || cfg) THEN
      EXECUTE format('ALTER TEXT SEARCH CONFIGURATION %I RENAME TO %I', 'amem_' || cfg, 'hongandi_' || cfg);
    END IF;
  END LOOP;
END $$;
