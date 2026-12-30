# Condenser

Self-hosted single-user timeline reader (Google Reader style) for Telegram channels, Hacker News,
X and RSS. Web + native iOS / Mac Catalyst. `spec.md`, `draft.md`, `M2.md` are Telegram-only history.

**Pushing to master deploys to <https://condenser.reorx.com>** via GitHub Actions image build +
webhook for `condenser/`, `frontend/` (excluding listed tests, preview and agent docs),
`pyproject.toml`, `uv.lock`, `Dockerfile`, `.dockerignore` and the workflow itself. Check
[deploy paths](.github/workflows/deploy.yml) for exact exclusions. Changes confined to `kb/`,
`ios/`, `probe/`, `tests/`, `scripts/` or root docs skip the build. Manual rebuild via
`workflow_dispatch`. Host config lives in the deploy workspace (Ansible role `condenser`).

## Before editing

Read [the glossary](kb/docs/glossary.md) before changing user-facing copy.

Read module docstrings and inline comments. Check [known issues and unverified features](kb/known-issues.md)
for your area and [due checks](kb/next-up.md). Deferred ideas live in [todo](kb/todo.md).
Use `kb/docs/` for current behavior, dated `kb/plans/` for feature designs, `kb/reviews/` for reviews
and `kb/sessions/` for historical records. [Status and gaps](kb/docs/status-and-gaps.md) covers
measurements, deploy incidents and rejected designs through 2026-09-19. Its open items are historical.

- Web (React 19, Vite, TS, Tailwind v4, shadcn/ui, TanStack Query, pnpm) →
  [frontend rules and UI checks](frontend/AGENTS.md), [module inventory](kb/docs/frontend.md#module-inventory).
  Read [frontend behavior](kb/docs/frontend.md) before cross-component changes (auth, scroll-to-read,
  detail pane, caches). Before restructuring Telegram's `MessageCard`, read its
  [component tree](kb/docs/timeline-message-box-components.md) (June 2026, predates other cards and detail pane).
- SwiftUI → [iOS commands and rules](ios/AGENTS.md) (XcodeGen + Makefile, `Condenser/` app,
  `CondenserKit/` pure logic and tests). Read [feature decisions](kb/docs/ios.md) before feature work.
- **API changes** must update [Web types](frontend/src/lib/types.ts) together and check Kit models.
  Shipped builds decode the old shape. Add optional siblings (`feedback_reason` beside `feedback`).
  Unknown sources render blank rows on older builds, hence `CONDENSER_RSS_ENABLED=false` by default.
- **Private KB only** for app review, release, deployment and operations documents, including Apple IDs,
  hosts, ports and review forms. Keep only pointers here. See `~/Code/kb.private/README.md` and use
  `~/Code/kb.private/condenser/kb/{docs,plans,sessions}/` (sibling of the main checkout).
  Builds go via TestFlight pending store release. Before any release read private
  `docs/ios-app-store-release.md` (builds and review status), before submission also `docs/demo-server.md`.
  The review instance `condenser-demo.reorx.com` uses HN, RSS and Telegram snapshots without a Telegram session.

## Development and tests

Root and `probe/` have **independent uv environments**. In each, `uv sync --extra dev` then
`uv run pytest <path-or-nodeid>` for affected tests. Root pytest collects only `tests/`.
For a fresh root setup use `envops copy .env.example .env --full` only if missing, then set
`TELEGRAM_API_ID`, `TELEGRAM_API_HASH`, `CONDENSER_APP_PASSWORD`, `CONDENSER_SECRET_KEY` via envops.

```bash
uv run uvicorn condenser.app:create_app --factory --reload --reload-dir condenser --port 8792
uv run python -m condenser                 # alternative production-style bind on 0.0.0.0
cd frontend && pnpm install && pnpm dev    # portless condenser.localhost (:5792), /api → :8792
# From frontend/ use CONDENSER_BACKEND to override, pnpm exec vite --port N for a second
# instance without claiming the name, pnpm test <file> for Vitest, pnpm build for dist.
```

From root, `tmuxp load .tmuxp.yaml` starts both panes. Before a UI walkthrough confirm
`--reload` via `ps -o command -p $(lsof -ti :8792 -sTCP:LISTEN)` to avoid stale code.
`scripts/dev-browser-login.sh [session] [--backend URL] [--frontend URL] [--env FILE]` injects
an agent-browser cookie without exposing the password in commands or transcripts.
PostToolUse formats to single quotes on save.

- Tests stay offline. Use real temporary SQLite and in-process TestClient. Mock Telegram and
  external services (including xbird), inject HN/RSS/summary calls (`fetch_json`, `fetch_feed`, `summarize`).
  Keep real RSS parsing non-injectable. [Fixtures](tests/conftest.py) blank paid keys and close
  the main-thread peewee connection before and after each case. Lifespan uses a separate portal
  thread, so a stale main connection can silently reuse the previous DB.
- Fixed old timestamps require disabling the corresponding startup sweep in that module, e.g.
  `CONDENSER_CLEANUP_RSS_ENABLED=false` in [RSS](tests/test_rss_timeline.py) or
  `CONDENSER_CLEANUP_X_ENABLED=false` in [X](tests/test_x_following.py).

## Storage

FastAPI and Telethon MTProto (user account, ToS gray area) share one Python process and asyncio loop.
Peewee binds to PyPI telememo's `db` (one SQLite file, one connection per thread).
Read [database](kb/docs/database.md) **before any schema work or touching init_db** (ownership,
migrations, v3–21). Keep all SQL in `db.py`, including retention. Each destructive function’s
docstring names what it intentionally preserves.

- `db.init_db()` must run `vectors.load()` before migrations and shape-based `ADD COLUMN` before
  `create_tables`. Violating either can cause `database disk image is malformed`. Rebuild caches
  (`is_filtered`, `search_index`, `x_embeddings`, `x_vec_labeled`) instead of migrating them.
- **Read before write requires outermost `atomic(lock_type='IMMEDIATE')`.** Nesting makes a
  savepoint and loses the lock type. Deferred upgrades fail immediately with `database is locked`
  regardless of retry or timeout. Write-first `atomic()` and bare `get_or_create` are fine.
  See [locking tests](tests/test_db_locking.py).
- Separate repo `../telememo` (relative to main checkout) has its own AGENTS.md. For local edits use
  the [README](README.md) “Co-developing telememo locally” overlay. Telegram fetch/storage lives in
  `service.py` (`TelegramService`), `db.py`, `telegram.py` converters and `entity_cache.py`.
  `save_message_smart` updates in place. Write native columns only, never full-row
  `INSERT OR REPLACE`, to preserve condenser's `messages.is_filtered` overlay.

## Backend modules

Python modules live in `condenser/` unless otherwise specified.

- `app.py` factory/lifespan owns `app.state` managers (tg, hn, rss, verdict, cleanup).
  `SPAStaticFiles` serves `frontend/dist` with index.html fallback except unknown `/api/*` (404).
  `SelectiveGZipMiddleware` skips images, video, audio and fonts.
- `config.py` loads `CONDENSER_*`. `crypto.py` uses `CONDENSER_SECRET_KEY` for Fernet sessions and
  signed cookies. Protected API routes use `auth.py:require_auth` (app-password cookie or device
  Bearer from `/authorize`, stored as sha256). Invalid Bearer never falls back. Device management
  requires the session cookie. See Purifier exceptions below.
- `items.py` maps `tg:{cid}:{mid}`, `hn:{sid}`, `x:{tweet_id}`, `rss:{entry_id}` to reader-state
  triples `(source, ref1, ref2)`. Use `routers/common.py:parse_key_or_422`. All lists share
  `{source, key, datetime, is_read, is_saved, <source payload>}`. X IDs are **strings**.
  RSS/X lists carry `content_excerpt` / `article.has_content`, bodies require `with_content=True`
  (details and snapshots).
- `timeline.py` performs a k-way merge of `sources/` providers' `SourceUnit` pages by time with
  `base64(json {source: pos})` cursors (missing source restarts at top, invalid cursor → 422).
  `query_new` / `query_new_count` serve the Web poll / iOS pill. Albums share a date and adjacent
  IDs. Fetch `limit + buffer`, merge by `grouped_id`, anchor on minimum ID, keep `has_more` conservative.
- `records.py` keeps a `saved_items` row exactly while saved, annotated or carrying a note.
  `build_item_snapshot` (also for forwards) must render after source retention. Include article
  body and computed fields like RSS `sort_at` in `saved_items.raw_data`.
- `forward.py` renders non-Telegram items for Telegram. `forwards.py` reads `forward_records`
  (one per publish) for `/forwards` and outbound `forwarded_by_me` (Telegram `is_forwarded` is inbound).
  After a send, `tg.forward_item` swallows log failure and returns `recorded: false`.
  A 500 invites a duplicate post.
- `search.py` owns FTS5 (Python CJK bigrams, phrase queries). Bump `TOKENIZER_VERSION` for tokenizer
  **or indexed document** changes. `preview.py` fetches metadata for all sources, caches in
  `link_previews` and fetches proxy images.
- `cleanup.py` checks `app_meta` hourly so restarts cannot reset the daily X/RSS sweep and
  VACUUM decision on a worker thread. Last round at `GET /api/cleanup/status`.

### Sources

For HN, X and RSS follow the same basename in the package root, `sources/` and `routers/`.

- `tg.py` (`TgManager`) handles lifecycle, encrypted step login, ingest, backfill, subscriptions
  and forwarding. Before ingest or sync read [content updates](kb/docs/content-update-mechanism.md)
  (push, backfill, refresh, fetch-older, reset). Use `tg._channel_handle` preferring @username.
  StringSession loses entity cache on restart so `get_entity(int)` fails for unseen peers.
  Resolve realtime forward names with `allow_network=False`. Only backfill may call `get_entity` here.
- `filters.py` materializes `messages.is_filtered` on ingest/rule change. Timeline only reads it.
  [Latin whole words](kb/plans/2026-10-25-keyword-filter-word-boundary.md) use custom edges
  (CJK counts as boundary, avoid `\b`), CJK matches substrings, `*` opens an end.
  Bump `MATCHER_VERSION` on semantic changes so init_db reprocesses every archived channel.
- `hn.py` (`HNManager`) samples the front page into `hn_stories` once subscribed.
  Admission (`qualified_at`) is permanent, never re-rank on read. Merge PATCH into `sub_config`
  to preserve the other two admission settings.
- `x.py` receives pushed JSON only (503 if `CONDENSER_X_ENABLED=false`). Parse tolerantly,
  archive raw for reprocessing, fail open on ad/age/language filters. Dedup account > Following >
  For You. For You orders by `first_seen_at`. Share `aggregate` (none/positive/all) with
  `bulk_read_scope`. A bodiless re-push must preserve `article_detail`.
- Before touching `probe/` or debugging silent feeds read [probe](kb/docs/probe.md) for credentials,
  xbird and scheduling. Local `condenser-probe` reads `probe-config`, uses xbird with the logged-in
  browser session and POSTs to ingest. Server never fetches X. Restart launchd's `watch` with
  **`launchctl kickstart`** to deploy probe changes. A push alone leaves old code running.
- `rss.py` (`RssManager`) uses conditional requests. All-301/308 chains migrate the URL key
  (PATCH/DELETE via `?url=`). Failures back off exponentially up to a week and mark `abnormal`,
  never auto-pause. Keep list SELECT columns explicit (500-char excerpt, SQL-only `sort_at`).
  Full body at `GET /api/rss/entries/{id}`.
- `xarticle.py` escapes raw HTML in X Markdown → HTML. `text.py` converts feed HTML to plain text
  and excerpts. Neither imports package modules (`items.py` depends on both). Keep `text._drop_noise`
  a manual scan to avoid quadratic regexes on unclosed tags.

### X verdict and billing

- **No fallback keys.** Cap each billed channel per round. Channel C requires `CONDENSER_ATTR_API_KEY`.
  RSS `summary.py` and `hn_summary.py` require `CONDENSER_SUMMARY_API_KEY`.
  HN also requires `CONDENSER_HN_SUMMARY_ENABLED`.
  Summarize once per item at poll end. `summary_model` records provenance
  or `skip:short` / `skip:empty`.
- Read [X feedback](kb/docs/x-feedback.md) before changing endpoints or down reasons. Tests pin
  `FEEDBACK_REASONS` across db.py, Web lib/sources.ts and Kit. For `engagement_farming` see
  `attributes.py:REASON_FLAGS` and the July credit decisions in status-and-gaps.
- Before editing verdict modules or their scripts read [X verdict](kb/docs/x-verdict.md).
  Ingest triggers `app.state.verdict` in `verdict.py`
  (cold-start/OOD gates, active + shadow channels, `CONDENSER_VERDICT_CHANNELS` defaults to b).
  No embedding key means no pipeline. Channels A (author prior, `authors.py`), B (kNN),
  C (LLM attributes, `attributes.py`) feed the pipeline. D (`ngram.py`) runs offline only.
  `channels.py` defines shared terms and combines votes (`None` abstains, 0.0 votes).
  `vectors.py` alone handles sqlite-vec, `embedding.py` the client, `prospective.py` online precision.
- `scripts/x_verdict_backtest.py` runs leave-one-out on real labels against a DB copy. It rewrites
  and restores the KNN index. Only `--embed-missing` calls the API and stores missing embeddings.
  `scripts/x_verdict_prospective.py` is read-only on a live copy.

### Purifier (iOS reading proxy)

Before sanitizer, URL or host-guard edits read the [review](kb/reviews/2026-09-07-purifier-code-review.md)
and [plan](kb/plans/2026-09-07-purifier.md). Pin every security fix with a test.

- `purifier.py`, `purifier_html.py`, `routers/purifier.py` serve self-contained `GET /p/<host>/<path>`
  via `readable` (default), `proxy` or fallback-only `puremd`. Walk HTML with lxml, never regex.
  Drop scripts, rewrite assets to `/pa/…` and links to `/p/…`.
- `/p` and `/pa` accept only session or reader cookies, never Bearer. A device Bearer obtains a
  5-minute ticket for the reader cookie, which requires the device to still exist.
- Only `purifier_x.py` knows FxEmbed. Build X status pages from anonymous JSON. Empty
  `CONDENSER_PURIFIER_X_API_BASE` disables this and redirects (302) to the original.
  Keep URL rules aligned with iOS `isPurifierExcluded(host:path:)`.

## Other scripts

See `scripts/` headers for usage and rationale. `opml_picker.py` selects an OPML subset via
localhost checkboxes without DB access. Review demo scripts `demo_bootstrap.py` (init/health)
and `demo_tg_snapshot.py` (public t.me/s/ previews → backfill rows inside demo container)
follow private `demo-server.md`.
