"""Semantic search over the local FIMI database as the read-only `agent` login.

    pip install -r examples/requirements.txt
    python examples/vector_search.py "blocage des lycées"

Reads AGENT_PASSWORD and PG_PORT from .env. The first run downloads the e5-small model (~470 MB).
"""
import sys
from pathlib import Path

import psycopg
from pgvector.psycopg import register_vector
from sentence_transformers import SentenceTransformer

env_file = Path(__file__).resolve().parents[1] / ".env"
env = dict(l.split("=", 1) for l in env_file.read_text().splitlines() if "=" in l and not l.startswith("#"))

text = " ".join(sys.argv[1:]) or "blocage des lycées"
model = SentenceTransformer("intfloat/multilingual-e5-small", device="cpu")
q = model.encode("query: " + text, normalize_embeddings=True)     # texts in the DB were encoded with "passage: "

# Filters (platform, posted_at, source_id) go INSIDE the subquery, on vec.embeddings columns, or the index is skipped.
SQL = """
SELECT t.message_id, t.platform, t.posted_at::date, round(t.distance::numeric, 3), left(c.text, 160)
FROM (SELECT message_id, chunk_no, platform, posted_at,
             embedding::vector(384) <=> %(q)s::vector(384) AS distance
      FROM vec.embeddings
      WHERE model_id = 'me5-small'
      ORDER BY embedding::vector(384) <=> %(q)s::vector(384)
      LIMIT 10) t
JOIN core.message_chunks c USING (message_id, chunk_no)
ORDER BY t.distance"""

with psycopg.connect(host="127.0.0.1", port=env.get("PG_PORT", "5432"), dbname="fimi",
                     user="agent", password=env["AGENT_PASSWORD"]) as conn:
    register_vector(conn)
    for row in conn.execute(SQL, {"q": q}):
        print(*row, sep=" | ")
