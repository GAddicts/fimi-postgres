-- Core layer: ETL output (Ilona's block). One schema for social posts and news articles,
-- so clustering, interpretation and the agent read one messages table.
-- Contract: ids are stable across runs, every raw row is either a message or a row in etl_drops.

CREATE SCHEMA IF NOT EXISTS core;

CREATE TABLE IF NOT EXISTS core.etl_runs (
    etl_run_id   text PRIMARY KEY,                -- e.g. 'etl-2026-12-03-a'
    started_at   timestamptz NOT NULL DEFAULT now(),
    finished_at  timestamptz,
    code_version text,                            -- git commit of the ETL code
    config       jsonb NOT NULL DEFAULT '{}',
    notes        text
);

-- Who published a message. Social: one account on one platform. News: one outlet (registry row).
CREATE TABLE IF NOT EXISTS core.sources (
    source_id    text PRIMARY KEY,                -- social: '<domain>:<author hash>'; news: 'news:<domain><path_prefix>'
    kind         text NOT NULL CHECK (kind IN ('social_account', 'news_outlet')),
    platform     text NOT NULL,                   -- x.com, youtube.com, ... or 'news'
    handle       text,                            -- social: username (PII); news: domain + path prefix
    name         text,
    language     text,
    country      text,
    control      text,                            -- news only, from the registry (docs/source-typing.md)
    alignment    text,
    role         text,
    audience     text,
    outlet_group text,
    sanctioned   boolean,
    labels       jsonb NOT NULL DEFAULT '{}'      -- analyst-supplied lists, e.g. {"state_media": "RT"}
);

-- One post, comment or article. The unit everything downstream refers to.
CREATE TABLE IF NOT EXISTS core.messages (
    message_id        text PRIMARY KEY,           -- social: '<domain>:<external_id>'; news: 'news:<doc_id>'
    kind              text NOT NULL CHECK (kind IN ('social', 'news')),
    platform          text NOT NULL,
    source_id         text NOT NULL REFERENCES core.sources(source_id),
    posted_at         timestamptz NOT NULL,       -- UTC; news: corrected published_at
    lang              text,
    title             text,
    text              text NOT NULL,              -- cleaned text that embeddings are computed from
    permalink         text,
    parent_message_id text,                       -- reply target as '<domain>:<external_parent_id>'; may be outside the corpus, so no FK
    in_jobs           text[],                     -- social: export jobs that returned it ({local}, {en} or both)
    copy_group_id     text,                       -- same-text family (social) or copy group anchor (news)
    metrics           jsonb NOT NULL DEFAULT '{}',-- engagement snapshot at collection time: likes, views, followers
    provider          jsonb NOT NULL DEFAULT '{}',-- provider fields kept for reference: topic label, sentiment, text_status, page_kind
    etl_run_id        text NOT NULL REFERENCES core.etl_runs(etl_run_id)
);
CREATE INDEX IF NOT EXISTS messages_source_time   ON core.messages (source_id, posted_at);
CREATE INDEX IF NOT EXISTS messages_time          ON core.messages (posted_at);
CREATE INDEX IF NOT EXISTS messages_platform_time ON core.messages (platform, posted_at);
CREATE INDEX IF NOT EXISTS messages_parent        ON core.messages (parent_message_id) WHERE parent_message_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS messages_copy_group    ON core.messages (copy_group_id) WHERE copy_group_id IS NOT NULL;

-- What gets embedded and clustered. chunk_no 0 is the whole message when it is not split.
CREATE TABLE IF NOT EXISTS core.message_chunks (
    message_id  text     NOT NULL REFERENCES core.messages(message_id) ON DELETE CASCADE,
    chunk_no    smallint NOT NULL,
    text        text     NOT NULL,
    char_start  integer,                          -- offsets into messages.text, for quoting evidence
    char_end    integer,
    PRIMARY KEY (message_id, chunk_no)
);

-- Extracted before the text is stripped: coordination analysis needs them.
CREATE TABLE IF NOT EXISTS core.message_urls (
    message_id text NOT NULL REFERENCES core.messages(message_id) ON DELETE CASCADE,
    url        text NOT NULL,
    domain     text,
    posted_at  timestamptz NOT NULL,              -- copied from messages, so time-window queries need no join
    PRIMARY KEY (message_id, url)
);
CREATE INDEX IF NOT EXISTS message_urls_url    ON core.message_urls (url, posted_at);
CREATE INDEX IF NOT EXISTS message_urls_domain ON core.message_urls (domain, posted_at);

CREATE TABLE IF NOT EXISTS core.message_hashtags (
    message_id text NOT NULL REFERENCES core.messages(message_id) ON DELETE CASCADE,
    tag        text NOT NULL,                     -- lowercased, without '#'
    posted_at  timestamptz NOT NULL,
    PRIMARY KEY (message_id, tag)
);
CREATE INDEX IF NOT EXISTS message_hashtags_tag ON core.message_hashtags (tag, posted_at);

CREATE TABLE IF NOT EXISTS core.message_mentions (
    message_id text NOT NULL REFERENCES core.messages(message_id) ON DELETE CASCADE,
    handle     text NOT NULL,                     -- lowercased, without '@'
    posted_at  timestamptz NOT NULL,
    PRIMARY KEY (message_id, handle)
);
CREATE INDEX IF NOT EXISTS message_mentions_handle ON core.message_mentions (handle, posted_at);

-- Every raw row that did not become a message, with the reason: coverage stays auditable.
CREATE TABLE IF NOT EXISTS core.etl_drops (
    etl_run_id text NOT NULL REFERENCES core.etl_runs(etl_run_id),
    raw_ref    text NOT NULL,                     -- 'social:<source_file>:<line_no>' or 'news:<doc_id>'
    stage      text NOT NULL,                     -- e.g. 'dedup', 'empty', 'spam', 'too_short'
    reason     text,
    kept_as    text,                              -- message_id of the copy that was kept, for duplicates
    PRIMARY KEY (etl_run_id, raw_ref)
);
