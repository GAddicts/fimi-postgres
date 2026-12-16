#!/bin/bash
# First start only, after the restore (90): define the vec helper functions from /sql, so they do not depend on the dump.
psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -q -f /sql/08_hnsw_index.sql
