-- Access: pipelines write, the agent only reads, and nobody but ETL reads raw (it holds usernames).
-- Group roles only; create login users and passwords outside git (re-run this file after adding tables):
--   CREATE ROLE ilona LOGIN PASSWORD '...' IN ROLE fimi_writer;

DO $$ BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'fimi_writer') THEN CREATE ROLE fimi_writer NOLOGIN; END IF;
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'fimi_reader') THEN CREATE ROLE fimi_reader NOLOGIN; END IF;
END $$;

-- Writers: ETL, clustering export, interpretation.
GRANT USAGE ON SCHEMA raw, core, vec, clu TO fimi_writer;
GRANT SELECT ON ALL TABLES IN SCHEMA raw TO fimi_writer;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA core, vec, clu TO fimi_writer;
ALTER DEFAULT PRIVILEGES IN SCHEMA core, vec, clu GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO fimi_writer;

-- Reader: the analysis agent. No raw, a time limit per query.
GRANT USAGE ON SCHEMA core, vec, clu TO fimi_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA core, vec, clu TO fimi_reader;
ALTER DEFAULT PRIVILEGES IN SCHEMA core, vec, clu GRANT SELECT ON TABLES TO fimi_reader;
REVOKE SELECT ON core.sources FROM fimi_reader;                     -- handle is PII
GRANT SELECT (source_id, kind, platform, name, language, country, control, alignment, role,
              audience, outlet_group, sanctioned, labels) ON core.sources TO fimi_reader;
-- Settings are not inherited from a group role, so put them on the agent's login user:
--   CREATE ROLE agent LOGIN PASSWORD '...' IN ROLE fimi_reader;
--   ALTER ROLE agent SET statement_timeout = '30s';
--   ALTER ROLE agent SET default_transaction_read_only = on;
