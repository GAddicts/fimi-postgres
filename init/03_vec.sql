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

-- Build (or rebuild) the HNSW index for one model. Run after loading its vectors:
--   SET maintenance_work_mem = '4GB';  SELECT vec.create_hnsw_index('me5-base');
-- Queries must repeat the same cast and model filter to use it:
--   SELECT message_id, chunk_no FROM vec.embeddings
--   WHERE model_id = 'me5-base'
--   ORDER BY embedding::vector(768) <=> $1::vector(768) LIMIT 20;
CREATE OR REPLACE FUNCTION vec.create_hnsw_index(p_model text, p_m int DEFAULT 16, p_ef int DEFAULT 64)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    d int; dist text; ops text; idx text;
BEGIN
    SELECT dims, distance INTO d, dist FROM vec.models WHERE model_id = p_model;
    IF d IS NULL THEN RAISE EXCEPTION 'unknown model %', p_model; END IF;
    ops := CASE dist WHEN 'cosine' THEN 'vector_cosine_ops' WHEN 'l2' THEN 'vector_l2_ops' ELSE 'vector_ip_ops' END;
    idx := 'emb_hnsw_' || regexp_replace(lower(p_model), '[^a-z0-9]+', '_', 'g');
    EXECUTE format('DROP INDEX IF EXISTS vec.%I', idx);
    EXECUTE format('CREATE INDEX %I ON vec.embeddings USING hnsw ((embedding::vector(%s)) %s) WITH (m = %s, ef_construction = %s) WHERE model_id = %L',
                   idx, d, ops, p_m, p_ef, p_model);
    RETURN idx;
END $$;
