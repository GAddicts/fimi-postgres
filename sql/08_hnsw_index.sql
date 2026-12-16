-- HNSW index builder for one model's vectors. Applied on first start by init/92_vec_functions.sh, after the restore;
-- on a running database: docker compose exec -T db psql -U fimi -d fimi -f /sql/08_hnsw_index.sql
--
-- Build (or rebuild) after loading a model's vectors:
--   SET maintenance_work_mem = '4GB';  SELECT vec.create_hnsw_index('me5-base');
--   SELECT vec.create_hnsw_index('bge-m3', p_half => true);   -- halfvec: fp16 index, half the size
-- Queries must repeat the same cast and model filter to use it:
--   SELECT message_id, chunk_no FROM vec.embeddings
--   WHERE model_id = 'me5-base'
--   ORDER BY embedding::vector(768) <=> $1::vector(768) LIMIT 20;
-- With p_half the cast is halfvec, on both sides: embedding::halfvec(1024) <=> $1::halfvec(1024).
-- halfvec stores 2 bytes per dimension instead of 4, so the index takes half the memory and disk; on 1.47M BGE-M3
-- vectors the 100 nearest it returned were 96 of the 100 an exact scan returns at ef_search 400.

-- Dumps made before this file carry the three-argument version; drop it so calls stay unambiguous.
DROP FUNCTION IF EXISTS vec.create_hnsw_index(text, int, int);

CREATE OR REPLACE FUNCTION vec.create_hnsw_index(p_model text, p_m int DEFAULT 16, p_ef int DEFAULT 64,
                                                 p_half boolean DEFAULT false)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    d int; dist text; typ text; ops text; idx text;
BEGIN
    SELECT dims, distance INTO d, dist FROM vec.models WHERE model_id = p_model;
    IF d IS NULL THEN RAISE EXCEPTION 'unknown model %', p_model; END IF;
    typ := CASE WHEN p_half THEN 'halfvec' ELSE 'vector' END;
    ops := typ || CASE dist WHEN 'cosine' THEN '_cosine_ops' WHEN 'l2' THEN '_l2_ops' ELSE '_ip_ops' END;
    idx := 'emb_hnsw_' || regexp_replace(lower(p_model), '[^a-z0-9]+', '_', 'g');
    EXECUTE format('DROP INDEX IF EXISTS vec.%I', idx);
    EXECUTE format('CREATE INDEX %I ON vec.embeddings USING hnsw ((embedding::%s(%s)) %s) WITH (m = %s, ef_construction = %s) WHERE model_id = %L',
                   idx, typ, d, ops, p_m, p_ef, p_model);
    RETURN idx;
END $$;
