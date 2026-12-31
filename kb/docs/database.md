---
created: 2026-08-21
updated: 2026-12-27
tags:
  - database
  - sqlite
  - schema
  - migrations
---

# Database — ownership, initialization, schema changelog

One SQLite file, shared between [telememo](https://pypi.org/project/telememo/) (a PyPI
dependency) and condenser. condenser's peewee models bind to telememo's `db` instance, so
each thread shares a connection across both sets of models. `SCHEMA_VERSION` lives in
`condenser/db.py` (currently **21**).

## Table ownership

**telememo** owns `channels` / `messages` / `comments`. Two column groups on `messages`
deserve care:

- `media_width` / `media_height` — telememo-native, filled on ingest from
  `message.file.width/height` (frontend uses them to reserve image placeholder space;
  NULL on rows ingested before 2026-06-18).
- `is_filtered` — a **condenser overlay column**, a rebuildable keyword-filter cache.
  The extension-column contract: telememo write paths only touch native columns (never
  full-row `INSERT OR REPLACE`), so the overlay survives incremental edits.

**condenser** owns everything else:

| Group | Tables |
|---|---|
| Reader state | `read_items`, `saved_items`, `hidden_items`, `item_feedback`, `forward_records` |
| Subscriptions & rules | `subscriptions`, `keyword_filters` |
| Source archives | `hn_stories`; `x_tweets`, `x_feed_items`, `x_following`; `rss_feeds`, `rss_entries` |
| Verdict / vector layer | `x_embeddings`, `x_attributes`, `x_vec_labeled` (sqlite-vec `vec0` virtual table) |
| Full-text search | `search_index` (FTS5 virtual table) |
| App state & infra | `tg_session`, `devices`, `app_meta`, `link_previews` |

`app_meta` holds single settings and markers as text. `content_language` (`zh` / `en`, absent or
unknown reads as `zh`, `db.get_content_language()`) is the language of AI summaries and forward
captions. It is read when each one is written, so a switch leaves existing rows alone. It is not the
per-device UI language, which the server never stores.

## Initialization order (`condenser/db.py:init_db`)

`init_db()` initializes telememo tables (+ `is_filtered`), then condenser tables. Two
ordering constraints are load-bearing; both have bitten and both are pinned by regression
tests:

1. **`vectors.load()` runs before the migrations** (only the vec0 *table* waits until
   after `create_tables`). An `ALTER TABLE` makes SQLite reload the whole schema on the
   next statement, and a vec0 table it cannot parse reports that as
   `database disk image is malformed`.
2. **Shape-based `ADD COLUMN` migrations run before `create_tables`** (found in v14).
   peewee would otherwise create an index (e.g. `hnstory_qualified_at`) on a table that
   lacks the column — SQLite *accepts* that on a connection that has seen the table
   change, and the next write dies with `database disk image is malformed`.

Virtual tables (`x_vec_labeled`, `search_index`) are created with raw SQL in `init_db`
**after** the ordinary tables (and, for vec0, after the extension loads).

## Migration conventions

- **New table → plain `create_tables`**, no migration (v6, v7, v8, v10, v11, v15, v17).
- **New column → shape-based `ALTER TABLE ADD COLUMN`** (v5, v9, v13, v14): inspect the
  live table, add what is missing. Historical rows stay NULL, and every reader treats
  NULL as "the pre-feature behavior".
- **Backfill, not migration** (v12, v14): when the new data is fully derived from
  existing rows, a rebuild replays the rule once. The backfill is a **separate,
  marker-keyed step** (a flag in `app_meta`), so a crash between shape change and
  backfill cannot leave the shape check satisfied but the data missing.
- **Rebuildable caches never migrate**: `is_filtered`, `x_embeddings`, `x_attributes`,
  `x_tweets.urls`, `search_index`. The source of truth is still in the archive; a rule
  change re-derives rather than migrates. `is_filtered` is recomputed across all
  archived channels when `filters.MATCHER_VERSION` changes; `init_db` records
  `app_meta.keyword_filter_matcher_version` only after the rebuild completes.
- **Identity tags instead of migrations** for derived data: vectors are comparable
  within `model_tag` = `name@dims`, attributes within `model@TAXONOMY_VERSION`, the
  search index within the integer `TOKENIZER_VERSION`. Change the identity → re-embed /
  re-read / rebuild; never rewrite old rows in place.
- **Docstring convention** (the `delete_channel_messages` precedent): retention/delete
  SQL names what is *intentionally preserved*, not only what is removed.

## Schema changelog (newest first)

### v21 — 2026-09-16 · X Article full text

Adds `x_tweets.article_detail` (TEXT, JSON of xbird >= 1.3.0's six detail keys —
`content` Markdown / `plainText` / `coverMedia` / `media[]` / `publishedAt` /
`modifiedAt`; **not** `title` / `previewText`). `article` keeps its timeline pair
untouched — the verdict's `judge_text`, `search.x_document` and both cards read it as
"title + preview", so the body is opted into per reader, never slipped in under them.

Written by the ordinary ingest (plan 2026-09-17): the probe merges each new article's
TweetDetail `article` block into the tweet it pushes, and `x.split_article` keeps only
the card's pair (`ARTICLE_CARD_KEYS` = `title` / `previewText`, an **allowlist** — a
body-ish key xbird adds later cannot grow the list payload) in `article`; every other
key becomes `article_detail`, and only when `content` or `plainText` has text.
`ParsedTweet.row()` carries the key **only when there is a body**, so `upsert_x_tweet`
— which updates exactly the keys it is given — leaves a stored body alone when the next
round's timeline re-push arrives without one, while a push that does carry one (an edited
article, a `run --no-cache`) replaces it. `article_detail` is therefore **the body's
archive**; `raw` is *the last push as pushed* and loses the body on the first bodiless
re-push (review 2026-09-17 finding 3). In the envelope the list carries
`article.has_content` (true/false from the live row; **null** when a saved snapshot is
replayed that was taken before the body existed — it does not know, and both clients say
nothing on null). Shape-based ADD
COLUMN before `create_tables` (`_migrate_x_article_v21`, the v14–v20 position), verified
on copies of a v10 and a v19 archive (integrity ok, table writable after). No backfill —
historical rows are NULL = no body until a probe push brings one. `search.TOKENIZER_VERSION`
4 → 5 for the new document part (a rebuild at the first boot, finding nothing new — every
later body is indexed by the ingest that brought it). Plans
`kb/plans/2026-09-16-x-article-full-content.md`, `kb/plans/2026-09-17-x-article-inline-fetch.md`.

The first cut (2026-09-16, never deployed) also added `article_attempts` for an
end-of-round work order; plan 2026-09-17 removed both. A dev database that ran that build
keeps the dead column — the migration is shape-based and skips once `article_detail`
exists, and nothing reads it.

### v20 — 2026-09-16 · RSS failure backoff

Adds `rss_feeds.checked_at` (last attempt, any outcome — `fetched_at` stays
successes-only, which is what makes a stale feed visible) and
`rss_feeds.next_attempt_at` (not before this; NULL = due on the next round). Set only
by a failure — `rss.backoff_delay`: poll interval × 2^(n-1), capped at
`CONDENSER_RSS_BACKOFF_MAX_DAYS` — cleared by a success, by resume / re-subscribe and
by the manual refresh endpoint. `error_count` (v15) doubles as the *abnormal* line
(≥ `CONDENSER_RSS_ABNORMAL_FAILURES`), decided server-side in `describe_subscription`.
Shape-based ADD COLUMNs before `create_tables` (`_migrate_rss_backoff_v20`, the v14–v19
position). Historical rows stay NULL, no backfill: a feed that was failing before the
upgrade earns its first wait on its first post-upgrade failure. Reverses plan
2026-08-22 §3; plan `kb/plans/2026-09-16-rss-failure-backoff.md`.

### v19 — 2026-09-02 · HN story summaries

Adds `hn_stories.summary` / `summary_model` / `summary_attempts` — the `rss_entries`
triple (v15) copied column for column, semantics untouched: `summary_model` is
**provenance, not a re-do contract**, and it also carries the decision sentinel
(`hn_summary.SKIP_EMPTY` = "looked, nothing to read"), which is what keeps a story
with no article, no preview description and no comments from re-entering every
batch forever. Shape-based ADD COLUMNs before `create_tables`
(`_migrate_hn_summary_v19`, the v14/v16/v18 position — on the very table v14
found the ordering trap on). Historical rows stay NULL, no backfill: the pipeline
reads NULL as "not yet", and its own gate (admitted + unread + discussion formed)
decides what is still worth one. Pipeline: `condenser/hn_summary.py`; plan
`kb/plans/2026-09-02-vibe-reader-link-mode-and-hn-summary.md` §3.

### v18 — 2026-08-24 · Item notes + annotations

Adds `saved_items.is_saved` / `note` / `annotations` (shape-based ADD COLUMNs,
before `create_tables` — the v14/v16 position). The table is promoted from "the
bookmarks table" to "the items the reader acted on": `is_saved` becomes one state
among three, beside an item-level note and a JSON list of quote-anchored
highlights (`{id, quote, prefix, suffix, block?, comment?, created_at}` — the W3C
TextQuoteSelector model; ids increment per item, assigned server-side inside the
write lock).

- **`DEFAULT 1` on `is_saved` is the whole data migration**: every pre-v18 row
  exists because the reader bookmarked it, so the default states what was already
  true and no backfill step is needed.
- **Row lifecycle invariant**: a row exists iff `is_saved` OR `note` OR
  `annotations` is non-empty. Un-saving an annotated item flips the flag and keeps
  the row (`db.unsave_item`); deleting the last annotation of an unsaved, note-less
  row deletes the row — no shells. A first note/annotation on an untouched item
  creates the row **with the full `records.build_item_snapshot`**, because X/RSS
  retention takes source rows out from under old items and a highlight whose text
  is gone would dangle.
- **`annotations` is a JSON column, so every edit is a read-modify-write** — all
  write paths (`db.set_note` / `add_annotation` / `update_annotation_comment` /
  `delete_annotation` / `unsave_item`) run under `atomic(lock_type='IMMEDIATE')`,
  never nested (the `tests/test_db_locking.py` rule). Snapshot *building* stays
  outside the lock: the orchestrators in `records.py` pre-build it only when the
  pre-check saw no row, and a lost race wastes one build, never holds the lock.
- **`is_saved = 1` ripples into every "is it saved" read**: the four providers'
  envelope CASE, search's `status=saved` filter, `forwards.py`'s saved join, and —
  deliberately — the verdict's training queries (`x_labeled_samples`,
  `x_pending_verdict_rows`, `x_describable_rows`, `x_prospective_rows`,
  `x_verdict_label_coverage`): a row held up by a note alone is not an
  endorsement, the note may well say "this is wrong". **Retention exemptions are
  the exception**: `_x_untouched` / `_DELETE_RSS_ENTRIES` keep testing bare row
  existence, because an annotated item is a user asset whichever flags it carries.
- `note` / `annotations` reach clients as envelope fields via
  `records.stamp_notes` — `forwards.stamp`'s post-hoc arrangement, same rationale
  (sparse, single-digits-per-day rows vs. two more columns through five provider
  queries). `GET /api/records` now lists un-saved rows too, with the real
  `is_saved` per envelope. Plan: `kb/plans/2026-08-24-annotations.md`.

### v17 — 2026-08-23 · Forward records

Adds `forward_records` (new table, plain `create_tables`) — one row per publish into
the reader's own channel. Before it, forwarding was a one-shot side effect: the
message landed in the target channel and condenser kept nothing, so "have I already
sent this" and "what did I write about it" both needed a scroll through the channel.

- **A log, not a marker.** Every other triple-keyed table here (`read_items`,
  `saved_items`, `hidden_items`, `item_feedback`) is a state with a composite PK.
  This one has an `AutoField` and a **non-unique** index on `(source, ref1, ref2)`,
  because forwarding the same article again with a different comment is a real
  thing to do and an upsert would delete the first comment — the one part of the
  row the reader wrote themselves.
- **Two snapshot columns.** `raw_data` is `saved_items.raw_data`'s twin (built by the
  extracted `records.build_item_snapshot`), so a record renders after retention has
  taken the source row; `target` is the *configured* `app_meta.forward_channel` at
  forward time, because that value is mutable and a record that read it live would
  rewrite its own history. `comment` is **NULL** for a plain forward, never `''`.
- `link` is deliberately redundant with `target` + `message_id`: the link is what the
  UI opens, the pair is what a future "unpublish" hands `client.delete_messages`.
  Storing it also keeps `forwards.py` from importing `tg.py` to rebuild it, which
  would close a cycle (`tg.py` already imports `forward.py`).
- `raw_data` is nullable: a native Telegram forward reads no archive row, so it can
  publish a message we never stored. Those records render `item: null`.
- The one boolean this table feeds the API, `forwarded_by_me`, is **stamped after the
  envelopes are assembled** (`forwards.stamp`) rather than joined per source — one
  `SELECT DISTINCT` over a table that grows by single digits a day, against five
  LEFT JOINs and four envelope signatures. Plan:
  `kb/plans/2026-08-23-forward-records.md`.

### v16 — 2026-08-23 · RSS list excerpt

Adds `rss_entries.content_excerpt` (shape-based ADD COLUMN): `content` stripped to
prose and cut to `text.EXCERPT_CHARS` (500), so a timeline page carries an excerpt
per item instead of an article. Production before the split: 1583 entries, **13.9KB
of HTML on average, 7.1MB at the tail**, and every page of thirty shipped thirty of
them.

- **Materialized at ingest**, `is_filtered`'s rule, and that is where the win is:
  the list query names its columns and leaves `content` out, so SQLite never reads
  the body's overflow pages at all. Computing the cut per request would still have
  read (and regexed) 7.1MB to show 500 characters of it.
- Derived from a column that is still here, so it is a **rebuildable cache** — but
  unlike `is_filtered` it cannot stay NULL on upgrade (the payload has nothing else
  to show), hence a **marker-keyed backfill**, `app_meta.rss_excerpt_version`.
  The marker holds `RSS_EXCERPT_VERSION`, not a flag: a change to the cut or the
  stripping has to re-derive the archive, which is `TOKENIZER_VERSION`'s
  arrangement one table smaller. Backfill reads the archive in chunks of 200 —
  the megabyte body is exactly what must not be loaded all at once.
- The ADD COLUMN runs **before** `create_tables` with v14's. This column is not
  indexed, so the v14 trap does not apply today; the position is the one that stays
  safe if it ever becomes indexed, and that failure is silent until the next write.
- The article did not leave the database, only the list: search, the summariser and
  the saved snapshot all still read `content` (`sources/rss.rows_by_id`), and
  `GET /api/rss/entries/{id}` serves it per entry. Plan:
  `kb/plans/2026-08-23-rss-list-excerpt-detail-endpoint.md`.

### v15 — 2026-08-20 · RSS source

Adds `rss_feeds` + `rss_entries` (new tables, plain `create_tables`). The split mirrors
`x_feed_items` / `x_tweets`: `rss_feeds` (PK = the feed URL, which is also the
subscription's `channel_id` — what the reader typed is the key, the X-handle precedent)
is machine state rewritten every poll round (`etag` / `last_modified` validators,
`fetched_at`, a `last_error` / `error_count` streak); the subscription row is the
reader's decision.

- `rss_entries.id` is a **surrogate** (the item key's ref1): a feed's `guid` is only
  unique within its feed and is a string of arbitrary shape. Uniqueness lives on
  `(feed_url, guid)`; ingest is insert-if-absent on it.
- `guid` falls back three ways — `<guid>`/`<id>` → `link` → `sha256(title+published)` —
  and an entry with none of them is dropped rather than archived under a hash of nothing.
- `published_at` is stored **verbatim**, missing or absurd; clamping is a read-side
  concern (`sources/rss.SORT_AT_SQL`), so the archive keeps the evidence.
- `summary` / `summary_model` / `summary_attempts`: the LLM summary denormalized onto
  the entry (the `hn_stories.preview` precedent), written by Phase 3.

### v14 — 2026-08-14 · HN admission stamp

Adds `hn_stories.qualified_at` / `qualified_rank`. Timeline membership becomes an
**event written down once** instead of a predicate re-evaluated per request: the read
path is `WHERE qualified_at IS NOT NULL ORDER BY qualified_at DESC`, so "became visible"
and "sits at" are the same instant by construction.

- Admission is **one-way**. The old query-time rank let a story vanish after being read,
  and made a late climber appear *behind* the reader's cursor — unreachable by paging,
  invisible to `/timeline/new`.
- Upgrade is a **backfill** (`sources/hn.stamp_history`, marker
  `app_meta.hn_qualified_backfilled`): replays the old rule once, stamping each story at
  its own `first_seen_at`. Verified on a production snapshot — 316 items identical in
  order and badge.
- ⚠️ Source of both ordering traps in "Initialization order" above: the ADD COLUMN must
  precede `create_tables`, and the backfill is marker-keyed separately from the shape
  check. Both have regression tests.

### v13 — 2026-08-10 · t.co expansion

Adds `x_tweets.urls` (shape-based ADD COLUMN): a JSON list
`[{url, expanded_url, display_url, indices}]` — the metadata X's own UI uses to render
the original link in place of the rewritten t.co (xbird 1.2.0 `entities.urls`).

- A **rebuildable derived column**: `raw` archives the entities, so any row can be
  re-extracted (`tmp/backfill_x_urls.py` did exactly that for the 8 rows pushed by an
  upgraded-but-undeployed probe).
- Historical rows stay NULL = "keep the t.co", per entry — degradation is per-link,
  never per-page.

### v12 — 2026-08-09 · Full-text search

Adds `search_index`, an **FTS5 virtual table** (raw SQL in `init_db` after the ordinary
tables — the vec0 precedent): one indexed `text` column with the pre-tokenized document,
plus the `items.py` triple and a sort timestamp as `UNINDEXED` columns.

- One row per **item**, keyed the way `saved_items` is — a Telegram album is indexed
  once under its display anchor, so queries need no de-duplication.
- Upgrade is a **backfill** (`search.ensure_index`): everything in the table is derived
  from the source tables. Measured 80ms at 2630 items (~0.3s extrapolated to
  production), so it runs inline at startup.
- Tokenizer and query semantics live in `search.py` (see [backend modules](../../AGENTS.md#backend-modules)).
  `TOKENIZER_VERSION` bumps trigger a rebuild — including for a **new source** (4: RSS,
  2026-08-20), since an archive predating a source is missing from the index just as
  silently as a tokenizer change makes it wrong.

### v11 — 2026-07-30 · X Following

Adds `x_following` (new table): the accounts the user follows, pushed by the probe (a
paged follow crawl) and **replaced whole** every sync — an unfollowed account has to
*disappear*, which no incremental merge expresses.

- Exists for ad filtering: the Following timeline carries injected ads that are
  structurally indistinguishable from ordinary tweets (bird dumps the tweet result, not
  the timeline entry, so `promotedMetadata` never arrives; the structural markers hit
  0/20), while the follow-list test caught 7 of 7 with no false positive.
- A table rather than an `app_meta` blob: every ingest round reads it, and "is this
  author someone I follow" is a zero-cost prior for verdict channel A (still a TODO).
- The sync *timestamp* lives in `app_meta.x_following_synced_at`, not `max(synced_at)`:
  a sync that produced zero rows is still a sync, and reading the rows would re-crawl
  forever.

### v10 — 2026-07-28 · X attributes (判定 v2 step 2)

Adds `x_attributes` (new table): the LLM-read `topics` / `style_flags` per tweet, keyed
by `model@taxonomy`. A rebuildable cache in the `x_embeddings` spirit — the text is
still in `x_tweets`, so a taxonomy edit re-reads rather than migrates. Extraction and
scoring live in `attributes.py` (channel C — see `kb/docs/x-verdict.md`).

### v9 — 2026-07-26 · Down-reason chips

Adds `item_feedback.reason` (shape-based ADD COLUMN): the optional one-tap chip behind a
thumbs-down, naming *which attribute* earned it (`topic` / `promo` / `ai_slop` /
`author`; a closed set validated at the endpoint — `engagement_farming` joined
2026-07-27 as a constant-only change, no schema bump).

- Why: a bare down labels the whole tweet while the cause is usually one instance in it,
  and one embedding averages topic, tone and author into a single point — "I hate this
  phrasing" is indistinguishable from "I hate this topic" to a dense kNN. The chip lets
  a multi-channel model **route** the label instead of averaging it
  (`kb/notes/2026-07-24-x-verdict-multi-channel-discussion.md`).
- Pre-chip labels stay NULL: they *were* bag-level, and inventing a reason would invent
  data.
- Product surface and safety rules: `kb/docs/x-feedback.md`.

### v8 — 2026-07-25 · Vector layer (X Phase 4)

Purely additive:

- `x_embeddings` (`tweet_id` PK, float32 BLOB, `model` = `name@dims`, `created_at`) —
  the **storage of record** for vectors, and a rebuildable cache in the `is_filtered`
  spirit: the text stays in `x_tweets`, any row can be re-embedded.
- `x_vec_labeled` — a **sqlite-vec `vec0` virtual table** holding only the *labeled* set
  (hundreds of rows); raw SQL in `init_db` after the extension loads (`vectors.setup`,
  which also drops+recreates it when `CONDENSER_EMBEDDING_DIMENSIONS` changes).

Two properties decided sqlite-vec over an external vector DB: the index lives in the
same file (backup stays "copy one file"), and vec0 shadow tables **join the surrounding
transaction**, so a label and its vector cannot drift apart. Unlabeled vectors are
pruned after `CONDENSER_EMBEDDING_RETENTION_DAYS`; labeled ones are the training set and
stay.

### v7 — 2026-07-24 · X source (Phase 1)

Three new tables, plain `create_tables`:

- `x_tweets` — the tweet archive: author, text, `created_at`, media/metrics/article
  JSON, `quote_of` self-reference, `rt_of_handle`, and `raw` = the probe's entry
  verbatim (that JSON tracks X's internal API and is not a stable contract).
- `x_feed_items` (`(channel_id, tweet_id)` PK) — a tweet's *appearance in one feed*,
  with the sticky `first_seen_at` sort key and the Phase-4 `verdict` / `verdict_meta`
  columns. Split from the body because one tweet can appear in both For You and a
  followed account's feed, while a verdict belongs only to the For You appearance.
- `item_feedback` — source-generic up/down, triple-keyed like `hidden_items`; written
  since Phase 3 (2026-07-25). One row per item, so switching sides is a correction and
  undo deletes the row. **Not** album-expanded, unlike read/hide markers: a label
  belongs to the display unit the reader judged.

### v6 — 2026-07-22 · Hidden items

Adds `hidden_items` (new table): triple-keyed per-item "never show again" markers.

- TG rows are stored **album-expanded** (one row per raw sibling id, mirroring
  `mark_read`) so per-row anti-joins remove whole display units.
- Every timeline surface (pages, `/timeline/new`, day counts, unread counts) anti-joins
  it — hiding is server-enforced for web *and* iOS. HN exclusion happens **after**
  day-ranking, so hiding a top-N story never promotes a below-cut one.
- API: `POST /api/hidden {key}` / `DELETE /api/hidden/{key}` (undo). Saved records keep
  hidden items — they are user assets.

### v5 — 2026-07-20 · HN link previews

Adds `hn_stories.preview` / `preview_attempts` (the first shape-based ADD COLUMN — "the
v5 pattern"): the story URL's `LinkPreview` JSON, denormalized into the archive so it
outlives the TTL'd `link_previews` cache.

### v4 — 2026-07-19 · Source-generic read/saved (multi-source Phase 2)

`read_items` / `saved_items` get the triple PK `(source, ref1, ref2)` — TG
`(channel_id, message_id)`, HN `(story_id, 0)`. A shape-based migration copies
`read_messages` / `telegram_records` and keeps them as `*_legacy` for one version. The
API currency is the item-key string (`tg:{cid}:{mid}` / `hn:{sid}`, see `items.py`).

### v3 — 2026-07-19 · Multi-source subscriptions (multi-source Phase 1)

`subscriptions` gets a composite PK `(source, channel_id)`; `channel_id` becomes a
`BareField` (TG rows store an int, HN rows a feed-key string — v1 only `'front'`), plus
`name` / `config` columns. A shape-based migration in `db.init_db` rebuilds pre-v3
tables. All TG CRUD + timeline JOINs scope `source='telegram'`.
