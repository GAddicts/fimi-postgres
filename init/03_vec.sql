-- Vector layer: embeddings in the same database as the messages (pgvector >= 0.8).
-- One table for every model. The column has no fixed dimension; each model gets its own
-- partial HNSW index on a cast to its dimension, built after the bulk load.

CREATE EXTENSION IF NOT EXISTS vector;
CREATE SCHEMA IF NOT EXISTS vec;

CREATE TABLE IF NOT EXISTS vec.models (
    model_id   text PRIMARY KEY,                  -- short name used in queries, e.g. 'me5-base'
    hf_name    text NOT NULL,                     -- e.g. 'intfloat/multilingual-e5-base'
    dims       integer NOT NULL CHECK (dims > 0 AND dims <= 2000),   -- HNSW limit for vector
    distance   text NOT NULL DEFAULT 'cosine' CHECK (distance IN ('cosine', 'l2', 'ip')),
    normalized boolean NOT NULL DEFAULT true,
    text_prefix text,                             -- e.g. 'passage: ' for e5 models
    notes      text
);

CREATE TABLE IF NOT EXISTS vec.embeddings (
    model_id   text     NOT NULL REFERENCES vec.models(model_id),
    message_id text     NOT NULL,
    chunk_no   smallint NOT NULL DEFAULT 0,
    embedding  vector   NOT NULL,
    -- Filter columns copied from core.messages: an HNSW scan can only filter on columns of this
    -- table (ORDER BY distance LIMIT k on one table), so a filter through a join would skip the index.
    posted_at  timestamptz NOT NULL,
    platform   text        NOT NULL,
    source_id  text        NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (model_id, message_id, chunk_no),
    FOREIGN KEY (message_id, chunk_no) REFERENCES core.message_chunks(message_id, chunk_no) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS embeddings_model_time ON vec.embeddings (model_id, posted_at);

-- The HNSW index builder, vec.create_hnsw_index, is defined in sql/08_hnsw_index.sql, which init/92_vec_functions.sh
-- applies after the dump is restored (the restore replaces this schema, functions included).
