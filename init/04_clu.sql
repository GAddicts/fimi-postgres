-- Clustering layer: output of topikit runs. Every row names the run it came from,
-- so several runs (seeds, models, recipes) live side by side and can be compared.

CREATE SCHEMA IF NOT EXISTS clu;

-- The analyst's taxonomy (topics and subtopics), versioned. Used by the two-pass recipe's
-- LLM filter and later by interpretation.
CREATE TABLE IF NOT EXISTS clu.taxonomy (
    taxonomy_version text NOT NULL,
    topic_id         text NOT NULL,
    subtopic_id      text NOT NULL DEFAULT '',    -- '' is the topic row itself
    name             text NOT NULL,
    definition       text,
    PRIMARY KEY (taxonomy_version, topic_id, subtopic_id)
);

CREATE TABLE IF NOT EXISTS clu.runs (
    run_id           text PRIMARY KEY,            -- e.g. 'clu-2026-12-05-twopass-s42'
    created_at       timestamptz NOT NULL DEFAULT now(),
    finished_at      timestamptz,
    status           text NOT NULL DEFAULT 'running' CHECK (status IN ('running', 'done', 'failed')),
    recipe           text,                        -- 'one_pass' | 'two_pass'
    model_id         text REFERENCES vec.models(model_id),
    etl_run_id       text REFERENCES core.etl_runs(etl_run_id),
    taxonomy_version text,
    corpus_filter    jsonb NOT NULL DEFAULT '{}', -- which messages went in: platforms, dates, sample
    config           jsonb NOT NULL,              -- full topikit config (UMAP, HDBSCAN, LLM filter)
    config_hash      text,
    code_version     text,                        -- git commit of topikit
    seed             integer,
    n_items          integer,                     -- chunks clustered
    notes            text
);

-- level 1 = coarse pass, level 2 = fine pass (one-pass runs use level 1 only).
CREATE TABLE IF NOT EXISTS clu.clusters (
    run_id            text     NOT NULL REFERENCES clu.runs(run_id) ON DELETE CASCADE,
    level             smallint NOT NULL,
    cluster_id        integer  NOT NULL,          -- -1 = noise, as HDBSCAN labels it
    parent_cluster_id integer,                    -- the level-1 cluster a level-2 cluster came from
    size              integer  NOT NULL,
    keywords          text[],
    kept              boolean,                    -- two-pass: did the LLM filter keep it
    keep_reason       text,
    topic_id          text,                       -- topic the filter matched, if any
    PRIMARY KEY (run_id, level, cluster_id)
);

CREATE TABLE IF NOT EXISTS clu.message_clusters (
    run_id      text     NOT NULL REFERENCES clu.runs(run_id) ON DELETE CASCADE,
    level       smallint NOT NULL,
    message_id  text     NOT NULL,
    chunk_no    smallint NOT NULL DEFAULT 0,
    cluster_id  integer  NOT NULL,
    probability real,
    PRIMARY KEY (run_id, level, message_id, chunk_no),
    FOREIGN KEY (run_id, level, cluster_id) REFERENCES clu.clusters(run_id, level, cluster_id),
    FOREIGN KEY (message_id, chunk_no) REFERENCES core.message_chunks(message_id, chunk_no)
);
CREATE INDEX IF NOT EXISTS message_clusters_cluster ON clu.message_clusters (run_id, level, cluster_id);

-- Representative messages per cluster (what interpretation and the agent read first).
CREATE TABLE IF NOT EXISTS clu.cluster_examples (
    run_id     text     NOT NULL,
    level      smallint NOT NULL,
    cluster_id integer  NOT NULL,
    rank       smallint NOT NULL,                 -- 1 = most representative
    message_id text     NOT NULL,
    chunk_no   smallint NOT NULL DEFAULT 0,
    PRIMARY KEY (run_id, level, cluster_id, rank),
    FOREIGN KEY (run_id, level, cluster_id) REFERENCES clu.clusters(run_id, level, cluster_id) ON DELETE CASCADE,
    FOREIGN KEY (message_id, chunk_no) REFERENCES core.message_chunks(message_id, chunk_no)
);
