#!/bin/bash
# First start only (after 01-05): restore the newest ./dumps/*.dump into core, vec, clu, then re-apply the grants.
# Sourced by the postgres entrypoint, so no `exit` here; any failed command stops the init.
fimi_dump=$(ls -1 /dumps/*.dump 2>/dev/null | sort | tail -n 1)
if [ -z "$fimi_dump" ]; then
  echo "fimi-init: no ./dumps/*.dump found, the schemas stay empty"
else
  echo "fimi-init: restoring $fimi_dump (a few minutes)"
  psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -qc \
    "SET client_min_messages = warning; DROP SCHEMA IF EXISTS core, vec, clu CASCADE"
  pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --no-privileges --exit-on-error -j 4 "$fimi_dump"
  psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -qf /docker-entrypoint-initdb.d/05_roles.sql
  psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -qc "VACUUM ANALYZE"
  echo "fimi-init: restore done"
fi
