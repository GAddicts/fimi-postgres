-- Raw layer: the inputs exactly as delivered, one row per input row, nothing dropped.
-- ETL (Ilona) reads from here and writes to the core schema; nothing else should read raw.

CREATE SCHEMA IF NOT EXISTS raw;

-- Social media posts: Veronika's Exorde export (fr/*.jsonl.gz, 46 fields).
-- Key is the physical position in the export, because 22,589 rows repeat
-- (domain, external_id) and deciding which copy wins is ETL's job.
CREATE TABLE IF NOT EXISTS raw.social_posts (
    source_file   text        NOT NULL,          -- file name in fr/
    line_no       integer     NOT NULL,          -- 1-based line in that file
    export_part   text        NOT NULL,          -- 'local' (French job) or 'en' (English job), from MANIFEST.md
    created_at    timestamptz NOT NULL,          -- export states UTC
    collected_at  timestamptz,
    domain        text        NOT NULL,          -- x.com, youtube.com, tiktok.com, threads.net, reddit.com, ...
    url           text        NOT NULL,
    external_id   text        NOT NULL,
    external_parent_id text,
    language      text,                          -- equals the job ('fr' or 'en'), not detected from text
    title         text,
    raw_content   text,
    summary       jsonb,                         -- platform-specific metadata; keys differ per platform
    summary_invalid text,                        -- the original string when summary was not valid JSON
    author        text,                          -- provider's sha1 of the handle
    username      text,                          -- PII
    userprofile_url text,                        -- PII, almost always empty
    location      text,                          -- PII, free text typed by the user
    analysis_classification_label text,          -- mixed case in the export (Politics / politics)
    analysis_classification_score real,
    analysis_language_score real,
    analysis_sentiment real,
    analysis_top_keywords text[],
    analysis_emotion_admiration real, analysis_emotion_anger real, analysis_emotion_annoyance real,
    analysis_emotion_approval real, analysis_emotion_caring real, analysis_emotion_confusion real,
    analysis_emotion_curiosity real, analysis_emotion_desire real, analysis_emotion_disappointment real,
    analysis_emotion_disapproval real, analysis_emotion_disgust real, analysis_emotion_embarrassment real,
    analysis_emotion_excitement real, analysis_emotion_fear real, analysis_emotion_gratitude real,
    analysis_emotion_grief real, analysis_emotion_joy real, analysis_emotion_love real,
    analysis_emotion_nervousness real, analysis_emotion_neutral real, analysis_emotion_optimism real,
    analysis_emotion_pride real, analysis_emotion_realization real, analysis_emotion_relief real,
    analysis_emotion_remorse real, analysis_emotion_sadness real, analysis_emotion_surprise real,
    loaded_at     timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (source_file, line_no)
);

-- News corpus (corpus/*.parquet from the scraping repo, `fimi corpus` output).
CREATE TABLE IF NOT EXISTS raw.news_articles (
    doc_id            text PRIMARY KEY,          -- sha1(canonical_url), same rule in every collector
    url               text NOT NULL,
    canonical_url     text NOT NULL,
    source_domain     text NOT NULL,
    source_name       text,
    source_type       text NOT NULL,             -- legacy axis; analysis groups by control/alignment from news_sources
    language          text,                      -- from the registry, not detected
    published_at      timestamptz,               -- corrected value; see news_doc_meta.published_at_source
    collected_at      timestamptz NOT NULL,
    title             text,
    text              text,
    author            text,
    collection_method text NOT NULL,
    raw_path          text,
    query_terms       text[],
    loaded_at         timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS raw.news_doc_meta (
    doc_id                text PRIMARY KEY REFERENCES raw.news_articles(doc_id),
    published_at_original timestamptz,
    published_at_source   text,                  -- page_meta | feed | url_date | date_only | gdelt_seen
    published_precision   text,                  -- datetime | date
    pub_day_paris         date,                  -- the day to count by
    text_status           text,                  -- full | teaser | title_only | extraction_failed
    page_kind             text,                  -- article | live | show | factcheck
    lang_detected         text,
    lang_confidence       real,
    keyword_relevant      boolean,
    boilerplate_chars     integer,
    text_chars            integer
);

CREATE TABLE IF NOT EXISTS raw.news_copies (
    doc_id            text PRIMARY KEY REFERENCES raw.news_articles(doc_id),
    group_id          text NOT NULL,             -- the anchor (earliest member)
    group_size        integer,
    group_outlets     integer,
    kind              text,                      -- anchor | text | title
    first_doc_id      text,
    hours_after_first real,
    wire_credit       text
);

CREATE TABLE IF NOT EXISTS raw.news_crosslang_links (
    doc_a      text NOT NULL REFERENCES raw.news_articles(doc_id),
    doc_b      text NOT NULL REFERENCES raw.news_articles(doc_id),
    similarity real,
    hours      real,
    PRIMARY KEY (doc_a, doc_b)
);

-- Source registry: config/sources.csv from the scraping repo, column for column.
CREATE TABLE IF NOT EXISTS raw.news_sources (
    domain            text NOT NULL,
    path_prefix       text,                      -- e.g. '/ru' for dw.com/ru; NULL for the whole domain
    name              text,
    country           text,
    language          text,
    source_type       text,
    section_url       text,
    paywall           text,
    bot_protection    text,
    sheet_feed_tag    text,
    planned_method    text,
    found_by          text,
    status            text,
    flags             text,
    added_by          text,
    is_validation_set text,
    control           text,                      -- ru_state, ru_state_aligned, other_state_foreign, ua_state, western_external, domestic_public, exile_independent, private
    alignment         text,                      -- state, partisan, hyperpartisan_fringe, reference
    role              text,                      -- corpus, validation_factcheck, validation_fimi_research
    sanctioned        text,
    audience          text,                      -- domestic | foreign_facing
    outlet_group      text,
    coverage_status   text,
    type_evidence     text
);
CREATE UNIQUE INDEX IF NOT EXISTS news_sources_key ON raw.news_sources (domain, coalesce(path_prefix, ''));

-- Lookups ETL will need.
CREATE INDEX IF NOT EXISTS social_posts_ext   ON raw.social_posts (domain, external_id);
CREATE INDEX IF NOT EXISTS social_posts_time  ON raw.social_posts (created_at);
