"""Load one model's precomputed vectors into vec.embeddings, then build its HNSW index.

    pip install -r examples/requirements.txt
    python examples/load_embeddings.py --model-id bge-m3 --hf-name BAAI/bge-m3 \
        --ids ids.parquet --vectors embeddings.npy --half

--ids is a parquet file with a `message_id` column in the database's form ('x.com:1846...', 'news:<doc_id>');
row i names row i of --vectors, a float32 .npy matrix (n, dims). Each vector is stored as the whole message's
(chunk_no 0). Rows whose message or chunk 0 is not in core are skipped and counted.

Logs in as POSTGRES_USER (the owner: `agent` is read-only) with the password and PG_PORT from .env.
Vectors stream through COPY in blocks, so no temporary files are written.
"""
import argparse
import time
from pathlib import Path

import numpy as np
import psycopg
import pyarrow.parquet as pq

BLOCK = 5_000

parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
parser.add_argument("--model-id", required=True, help="short name used in queries, e.g. bge-m3")
parser.add_argument("--hf-name", required=True, help="e.g. BAAI/bge-m3")
parser.add_argument("--ids", required=True, type=Path, help="parquet with a message_id column")
parser.add_argument("--vectors", required=True, type=Path, help=".npy matrix, one row per id")
parser.add_argument("--distance", default="cosine", choices=["cosine", "l2", "ip"])
parser.add_argument("--text-prefix", default=None, help="prefix the texts were encoded with, e.g. 'passage: '")
parser.add_argument("--notes", default=None, help="revision, max length, precision...")
parser.add_argument("--half", action="store_true", help="build the index on halfvec (fp16): half the size")
parser.add_argument("--no-index", action="store_true", help="load only")
parser.add_argument("--maintenance-work-mem", default="4GB", help="memory for the index build")
args = parser.parse_args()

env_file = Path(__file__).resolve().parents[1] / ".env"
env = dict(l.split("=", 1) for l in env_file.read_text().splitlines() if "=" in l and not l.startswith("#"))

ids = pq.read_table(args.ids, columns=["message_id"])["message_id"].to_pylist()
vectors = np.load(args.vectors, mmap_mode="r")
if vectors.ndim != 2 or len(ids) != vectors.shape[0]:
    raise SystemExit(f"{len(ids)} ids but vectors of shape {vectors.shape}; they must match row for row")
dims = vectors.shape[1]

with psycopg.connect(host="127.0.0.1", port=env.get("PG_PORT", "5432"), dbname="fimi",
                     user=env["POSTGRES_USER"], password=env["POSTGRES_PASSWORD"]) as conn:
    conn.execute(
        "INSERT INTO vec.models (model_id, hf_name, dims, distance, normalized, text_prefix, notes) "
        "VALUES (%s, %s, %s, %s, true, %s, %s) ON CONFLICT (model_id) DO NOTHING",
        (args.model_id, args.hf_name, dims, args.distance, args.text_prefix, args.notes),
    )
    conn.execute(f"CREATE TEMP TABLE stage (message_id text, embedding vector({dims})) ON COMMIT DROP")
    started = time.time()
    with conn.cursor().copy("COPY stage (message_id, embedding) FROM STDIN") as copy:
        for start in range(0, len(ids), BLOCK):
            block = np.asarray(vectors[start:start + BLOCK], dtype=np.float32)
            copy.write("".join(
                f"{mid}\t[{','.join(f'{x:.7g}' for x in row.tolist())}]\n" for mid, row in zip(ids[start:start + BLOCK], block)
            ))
    print(f"staged {len(ids):,} vectors in {time.time() - started:.0f} s")
    loaded = conn.execute(
        """INSERT INTO vec.embeddings (model_id, message_id, chunk_no, embedding, posted_at, platform, source_id)
           SELECT %s, s.message_id, 0, s.embedding, m.posted_at, m.platform, m.source_id
           FROM stage s
           JOIN core.messages m USING (message_id)
           JOIN core.message_chunks c ON c.message_id = s.message_id AND c.chunk_no = 0
           ON CONFLICT DO NOTHING""",
        (args.model_id,),
    ).rowcount
    print(f"loaded {loaded:,}, skipped {len(ids) - loaded:,} (not in core or already loaded)")
    conn.commit()

    if not args.no_index:
        started = time.time()
        conn.execute("SELECT set_config('maintenance_work_mem', %s, false)", (args.maintenance_work_mem,))
        idx = conn.execute("SELECT vec.create_hnsw_index(%s, p_half => %s)", (args.model_id, args.half)).fetchone()[0]
        conn.execute("ANALYZE vec.embeddings")
        conn.commit()
        print(f"index {idx} built in {time.time() - started:.0f} s")
