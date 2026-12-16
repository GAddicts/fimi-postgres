# FIMI France: локальна база (Postgres 16 + pgvector)

База проєкту з аналізу соцмереж про події у Франції 2026, яку можна підняти на своїй машині однією командою.
Усередині: повідомлення (`core`), ембединги e5-small (`vec`), кластеризація (`clu`). Сирих даних (`raw`, там юзернейми)
у дампі немає.

## Що потрібно

- **Docker** з Compose v2: Docker Desktop (Windows, macOS) або Docker Engine (Linux). Перевірка: `docker compose version`.
- ~4 ГБ вільної RAM для Docker і ~6 ГБ диска (дамп 0.7 ГБ + база).
- Файл дампу `fimi_core_vec_clu_20261212.dump` (718 МБ). Він не в git, див. крок 2.

Windows: Docker Desktop з бекендом WSL 2. Команди нижче однакові для PowerShell, bash і zsh,
крім `cp` (у PowerShell теж працює) і перевірки контрольної суми (дано обидва варіанти).

## Запуск (3 кроки)

### 1. Клонувати репозиторій і створити `.env`

```bash
git clone <URL репозиторію> fimi-local
cd fimi-local
cp .env.example .env
```

У `.env` уже стоять робочі локальні паролі. База слухає лише `127.0.0.1`, тож ззовні її не видно.
Якщо порт 5432 зайнятий іншим Postgres, зміни `PG_PORT` у `.env` (наприклад, на 5433).

### 2. Покласти дамп у теку `dumps/`

Дамп лежить у релізі репозиторію (вкладка **Releases**, файл `fimi_core_vec_clu_20261212.dump`).
Завантаж його в теку `dumps/` браузером або через GitHub CLI:

```bash
gh release download db-20261212 -p "*.dump" -D dumps
```

Перевір, що файл завантажився цілим (сума має збігтися з `dumps/SHA256SUMS`):

```bash
sha256sum dumps/*.dump                                   # Linux, WSL
shasum -a 256 dumps/*.dump                               # macOS
Get-FileHash dumps\*.dump -Algorithm SHA256              # PowerShell
```

### 3. Підняти базу

```bash
docker compose up -d --wait
```

Перший запуск триває 1–3 хвилини (плюс завантаження образу ~700 МБ): контейнер створює схеми, відновлює дамп і створює логіни.
Команда повертається, коли база готова. Хід можна дивитись у `docker compose logs -f db`
(рядки `fimi-init: ...`). Наступні запуски миттєві: дані зберігаються в Docker-томі `fimi_pgdata`.

Без дампу в `dumps/` база теж підніметься, але з порожніми таблицями.

## Перевірка

```bash
docker compose exec db psql -U agent -d fimi -c "select count(*) from core.messages"
```

Очікується `1479130`. Ще кілька чисел:
`select count(*) from vec.embeddings` → `50000`, `show hnsw.ef_search` → `200`.

## Як підключатися

| | |
|---|---|
| Хост | `127.0.0.1` (або `localhost`) |
| Порт | `5432` (або `PG_PORT` з `.env`) |
| База | `fimi` |
| Паролі | у твоєму `.env` |

| Логін | Права | Для чого |
|---|---|---|
| `agent` | лише читання `core`, `vec`, `clu`; без `raw` і без `core.sources.handle`; запит до 30 с | агент інтерпретації, MCP |
| `vanya` | читання і запис рядків у `core`, `vec`, `clu` (група `fimi_writer`) | таблиці інтерпретації |
| `clustering` | те саме, що `vanya` | експорт кластеризації в `clu` |
| `fimi` | власник бази (суперкористувач) | створення нових таблиць (DDL), адміністрування |

Рядок підключення для коду: `postgresql://agent:<AGENT_PASSWORD>@127.0.0.1:5432/fimi`.
DBeaver / DataGrip: новий PostgreSQL-конект з тими самими полями, SSL вимкнено.

Нові таблиці (наприклад, для наративів) створюй під `fimi` у схемі `clu` або у своїй схемі. Права `vanya`
на нові таблиці в `core`, `vec`, `clu` додаються автоматично (default privileges).

### MCP для агента (лише читання)

Сервер [`@microsoft/postgres-mcp`](https://github.com/microsoft/postgres-mcp) (Node 22+), профіль тільки для читання:

```bash
npx -y @microsoft/postgres-mcp connection add fimi-ro "host=127.0.0.1 port=5432 user=agent dbname=fimi" --access-mode ro
npx -y @microsoft/postgres-mcp connection set-password fimi-ro          # пароль = AGENT_PASSWORD з .env
claude mcp add fimi -- npx -y @microsoft/postgres-mcp run --no-telemetry
```

Агент викликає `postgres_mcp_connect` з профілем `fimi-ro`, далі `postgres_mcp_db_context` (схема) і
`postgres_mcp_query` (SELECT). Тільки читання гарантує сама роль `agent`, профіль `ro` лише ховає інструменти запису.
Пакет у preview, тож команди звір з його актуальним README.

## Що в базі

| Схема / таблиця | Що там |
|---|---|
| `core.messages` | одне повідомлення на рядок: `message_id`, `platform`, `source_id`, `posted_at` (UTC), `lang`, `text`, … |
| `core.message_chunks` | тексти, від яких рахуються ембединги (`chunk_no = 0` = все повідомлення) |
| `core.message_urls`, `core.message_hashtags`, `core.message_mentions` | посилання, хештеги, згадки |
| `core.sources` | реєстр джерел (агенту без колонки `handle`) |
| `vec.models`, `vec.embeddings` | моделі і вектори; зараз `me5-small` (`intfloat/multilingual-e5-small`, 384 виміри, косинус) на 50 000 повідомлень |
| `clu.runs`, `clu.clusters`, `clu.message_clusters`, … | запуски кластеризації, кластери, призначення (у цьому дампі ще порожні) |

Повний опис колонок: `init/02_core.sql`, `init/03_vec.sql`, `init/04_clu.sql`.

Домовленості: `message_id` для соцмереж `'<домен>:<id>'` (напр. `x.com:1846...`), для новин `'news:<doc_id>'`;
ембединги й кластери посилаються на `(message_id, chunk_no)`; кожна таблиця результатів має id запуску
(`etl_run_id`, `clu.runs.run_id`, `vec.models.model_id`).

## Векторний пошук

Тексти в базі закодовані з префіксом `passage: `, запит кодуй з префіксом `query: `. Готовий приклад на Python:

```bash
pip install -r examples/requirements.txt
python examples/vector_search.py "blocage des lycées"
```

Правила, без яких HNSW-індекс не використовується:

- повторюй каст `embedding::vector(384)` і фільтр `model_id = 'me5-small'` (індекс частковий, на одну модель);
- фільтри (платформа, дата, джерело) став на колонки самої `vec.embeddings` (`platform`, `posted_at`, `source_id`);
  JOIN з текстами роби лише ззовні, навколо підзапиту з `ORDER BY ... LIMIT k`;
- новий вид запиту перевір `EXPLAIN`: має бути `Index Scan using emb_hnsw_me5_small`.

## Нова модель ембедингів

Готові вектори однієї моделі (parquet з `message_id` і `.npy`, рядок у рядок) завантажує `examples/load_embeddings.py`
під власником `fimi`; потім він будує HNSW-індекс цієї моделі:

```bash
python examples/load_embeddings.py --model-id bge-m3 --hf-name BAAI/bge-m3 \
    --ids ids.parquet --vectors embeddings.npy --half
```

- `message_id` у формі бази (`x.com:1846...`, `news:<doc_id>`); вектор пишеться як вектор усього повідомлення
  (`chunk_no = 0`), рядки без повідомлення в `core` пропускаються і рахуються.
- `--half` будує індекс на `halfvec` (fp16): удвічі менший за `vector`. На 1,47 млн векторів BGE-M3 (1024 виміри)
  він повертав 96 зі 100 найближчих, які дає точний перебір, при `hnsw.ef_search = 400`, за 14 мс замість 3 с.
  Запити тоді кастують обидва боки в `halfvec`: `embedding::halfvec(1024) <=> %(q)s::halfvec(1024)`.
- Функцію `vec.create_hnsw_index` задає `sql/08_hnsw_index.sql` (на першому старті її застосовує
  `init/92_vec_functions.sh`). У базі, піднятій раніше, застосуй файл один раз:
  `docker compose exec -T db psql -U fimi -d fimi -f /sql/08_hnsw_index.sql`.

## Корисні команди

| Команда | Що робить |
|---|---|
| `docker compose ps` | чи працює база (`healthy`) |
| `docker compose logs -f db` | логи |
| `docker compose stop` / `docker compose start` | зупинити / запустити (дані лишаються) |
| `docker compose exec db psql -U fimi -d fimi` | консоль psql під власником |
| `docker compose down -v` | **видалити** контейнер разом із даними |

База стартує сама разом із Docker (`restart: unless-stopped`).

### Почати з нуля або взяти новий дамп

Дамп, паролі і логіни застосовуються лише на першому старті порожнього тому. Щоб перезавантажити:

```bash
docker compose down -v          # видаляє всі дані бази, зокрема твої власні таблиці
# поклади новий .dump у dumps/ (береться найновіший за назвою), за потреби зміни .env
docker compose up -d --wait
```

Зберегти свої таблиці перед цим: `docker compose exec -T db pg_dump -U fimi -d fimi -Fc -n <схема> > my_tables.dump`.

## Якщо не працює

| Симптом | Що робити |
|---|---|
| `copy .env.example to .env first` | не створено `.env` (крок 1) |
| `port is already allocated` / `address already in use` | 5432 зайнятий: зміни `PG_PORT` у `.env`, потім `docker compose up -d --wait` |
| `up --wait` завершився помилкою на першому старті | `docker compose logs db`; найчастіше обірваний дамп (звір SHA256) або мало пам'яті. Виправ і почни з нуля: `docker compose down -v`, `docker compose up -d --wait` |
| `could not resize shared memory segment` | `PG_SHM_SIZE` має бути більшим за `PG_MAINTENANCE_WORK_MEM` |
| таблиці порожні | дамп не лежав у `dumps/` на першому старті: поклади і почни з нуля |
| `password authentication failed` | паролі з `.env` діють з першого старту; змінив `.env` пізніше – почни з нуля |
| `permission denied for schema raw` / `read-only transaction` під `agent` | так і задумано: `agent` лише читає і не бачить `raw` |
| `canceling statement due to statement timeout` | запит `agent` > 30 с: звузь фільтр, додай `LIMIT`, перевір `EXPLAIN` |

## Звіти

- Стан бази і цифри: https://claude.ai/artifact/K6zyVWdYdhHRGbZxyCUiX5
- Векторний пошук: https://claude.ai/artifact/NWHZQ4BoWoQm73Est8U9Jh
- Від вектора до кластерів: https://claude.ai/artifact/SCYD9PNVmPELEE92KYS1rc

## Будова репозиторію

```
docker-compose.yml      один сервіс db (pgvector/pgvector:1.0.0-pg16)
.env.example            паролі, порт, пам'ять
init/                   виконується на першому старті: 01–05 схеми і ролі, 90 відновлення дампу, 95 логіни
sql/                    логіни (06 agent, 07 vanya і clustering)
examples/               векторний пошук на Python
dumps/                  сюди кладеться дамп (не в git), SHA256SUMS
```
