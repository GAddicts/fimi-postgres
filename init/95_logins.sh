#!/bin/bash
# First start only: the login users, passwords from .env.
#   agent       read-only (core, vec, clu), for the interpretation agent and MCP
#   vanya       writer (group fimi_writer), for the interpretation tables
#   clustering  writer, for the clustering export into clu
psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -q -v pw="$AGENT_PASSWORD" -f /sql/06_agent_login.sql
psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -q \
  -v vanya_pw="$VANYA_PASSWORD" -v clu_pw="$CLUSTERING_PASSWORD" -f /sql/07_team_logins.sql
echo "fimi-init: logins agent, vanya, clustering created"
