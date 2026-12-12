-- Login user for the interpretation agent (read-only, via MCP). Run once as fimi:
--   docker compose exec -T db psql -U fimi -d fimi -v pw="$AGENT_PASSWORD" -f /sql/06_agent_login.sql
-- Read-only is enforced here, by the role: fimi_reader has SELECT only (no raw, no core.sources.handle).
SELECT format('CREATE ROLE agent LOGIN PASSWORD %L IN ROLE fimi_reader', :'pw')
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'agent') \gexec
ALTER ROLE agent SET default_transaction_read_only = on;
ALTER ROLE agent SET statement_timeout = '30s';
ALTER ROLE agent SET idle_in_transaction_session_timeout = '60s';
ALTER ROLE agent CONNECTION LIMIT 5;

-- Search defaults for the agent (pgvector >= 0.8): recall@10 >= 0.95 with filters needs ef_search 200
-- (50k trial, docs/results/me5-small_report.json), and relaxed_order keeps filtered queries from returning fewer than k rows.
ALTER ROLE agent SET hnsw.ef_search = 200;
ALTER ROLE agent SET hnsw.iterative_scan = 'relaxed_order';
