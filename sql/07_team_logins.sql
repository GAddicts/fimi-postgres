-- Writer logins (group fimi_writer: SELECT on raw, read/write rows in core, vec, clu; no DDL).
-- Run by init/95_logins.sh on the first start with -v vanya_pw=... -v clu_pw=...
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L IN ROLE fimi_writer', u.name, u.pw)
FROM (VALUES ('vanya', :'vanya_pw'), ('clustering', :'clu_pw')) AS u(name, pw)
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = u.name) \gexec

-- Writers run long loads, so no statement_timeout; only drop sessions left hanging in a transaction.
ALTER ROLE vanya      SET idle_in_transaction_session_timeout = '10min';
ALTER ROLE clustering SET idle_in_transaction_session_timeout = '10min';
