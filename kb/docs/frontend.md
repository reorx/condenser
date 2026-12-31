---
created: 2026-09-28
updated: 2026-12-27
tags:
  - frontend
  - react
  - architecture
  - scroll-to-read
  - vibe-reader
---

# Frontend — cross-cutting behavior

Read the relevant behavior sections before changing anything that spans components.
The behavior guide moved from the root AGENTS.md on 2026-09-28. The
[module inventory](#module-inventory) below follows the [frontend maintenance and verification rules](../../frontend/AGENTS.md).

Stack: React 19 + Vite 6 + TS (strict) + Tailwind v4 + shadcn/ui (new-york) + TanStack
Query v5 + React Router v7, pnpm. The backend serves `frontend/dist` at `/` when it exists.
`lib/api.ts` is the typed fetch client (`ApiError`), `lib/types.ts` mirrors the backend JSON.

## Auth gate

The gate is the `tg-status` query (`App.tsx`, `useTgStatus`): a 401 renders `AppLogin`,
anything else lets `status` decide between `TgLogin` and the app.

- The global 401 handler in `lib/queryClient.ts` re-runs `tg-status` when any *other*
  query gets a 401. It must skip `tg-status` itself, or the gate refetch-loops.
- The Telegram login is a wall only for a Telegram-only install. If `GET /api/sources`
  reports any non-Telegram subscription, an unauthorized Telegram session does not block
  the app: an HN- or X-only install has content to show. The App Store review demo server
  is exactly that shape.
- Three details hold this up. The gate waits for the sources query instead of deciding
  early, or the wall flashes at an install that has other sources. A failed sources
  request falls back to walling. `/connect-telegram` renders `TgLogin` from inside the
  app, and `SettingsDialog`'s Telegram row links there when disconnected — it is the only
  way to reach the Telegram login.
- `useSources` is `enabled`-gated in the gate so it never fires behind `AppLogin`.

## Scroll-to-read（看过即读）

`useScrollToRead` marks items read through an IntersectionObserver and a debounced batch
`POST /api/read`. The window is the scroll container, so the IO root is the viewport. iOS
mirrors the same semantics (Kit `ScrollReadModel` + `ReadReporter.unsyncedKeys`).

- A card is judged read once the user has scrolled in the view (armed) and the card's
  bottom edge is at or above the viewport bottom: fully seen, not scrolled away.
- Three states: unread = sky dot, pending sync = emerald dot (`pendingKeys`, also the
  divider-mode border colors), read = none.
- The cache flip and the badge decrement run only on server confirmation. A failed batch
  stays green and retries at debounce × 5; the lit green dot is the "sync is stuck" signal.
- Arming does a one-shot `getBoundingClientRect` sweep of observed elements, because the
  IO does not re-fire without an intersection change.
- The IO uses a dense threshold ladder (0 → 1 in steps of 0.05) so a card taller than the
  viewport still fires when its bottom edge crosses.
- `disarm()` re-gates after `jumpToNewest`. A page unload drops the unsynced queue, and
  those items reload as unread.
- Search results are deliberately not wired to it: scrolling past an old message while
  hunting for another is not reading it.

## Reading-view shell

- `PageHeader` is the top bar of `TimelineView` and `RecordsView`: leading icon
  (`ChannelAvatar` for a channel, an `IconBadge`-wrapped lucide icon for All / Unread /
  Saved), title and unread-count line on the left, icon-only actions on the right. The
  actions use native `title` tooltips rather than the shadcn Tooltip, which would nest
  Radix `asChild` on the Popover triggers.
- The timeline `useInfiniteQuery` lives in `useTimeline`, lifted to `TimelineView`, so the
  header can build the channel filter from loaded items. `useChannelFilter` is owned by
  `TimelineView`; `Timeline` is presentational.
- Unread count is `sub.unread` for a channel, or the sum over enabled subscriptions for
  All / Unread. The backend does not expose a total message count.
- `Timeline` renders a static day label between day groups, not a sticky bar. The channel
  filter sits in `PageHeader` on multi-channel views only.
- ⚠️ Never put a whole query object in an effect's dependency list. It is a new reference
  every render and rebuilds the IntersectionObserver each time; list the fields used, as
  `useInfiniteScrollSentinel` does.
- Timeline items carry only `channel_id`; titles are joined client-side (`useChannelLabels`).
- Saved, Search and Forwards use `DatedItemRow`, where each item states its own date,
  because those views jump across days and sources.

## Dates and media

- Backend datetimes are UTC. `lib/format.ts:parseDate` accepts both tz-aware (`+00:00`)
  and naive strings, appending `Z` to the naive ones. Day grouping and the calendar use
  the UTC day key.
- Telegram media tries the thumbnail first; `<img onError>` falls back to a file chip
  (video and file both report `media_type='document'`). Thumbnails open `Lightbox`.
  Message entities are not rendered, because the backend does not persist them.
- `MediaThumb` reserves space with an inline `aspectRatio`: exact when the API sent
  `width` / `height`, else 4/3 for a single image and 1/1 in a grid. It shows a `Skeleton`
  until `<img>.onLoad`, then fades the image in. A single image without API dimensions
  takes its natural aspect after load; `lockAspect` keeps grid cells square.
  `WebPagePreview` thumbs use the same skeleton and fade at a fixed size.
- Avatars, tweet media and link-preview images all go through backend proxies
  (`/api/channels/{id}/avatar`, `/api/x/avatar/{handle}`, `/api/preview/image`), so
  reading never contacts Telegram or X from the browser. A failed avatar falls back to a
  colored initial.

## Item detail pane and link previews

Clicking a card's time opens `ItemDetailPane`, a shadcn `Sheet` (`sm:max-w-xl`) mounted
once in `AppShell` that covers every list view. The `lib/itemDetailPane.tsx` context holds
the clicked `TimelineItem` envelope. Top to bottom:

1. `ItemDetailInfo`, the per-source label/value block.
2. The action row: 收藏, 评论 (`ItemNoteDialog`) and 转发 (`ForwardDialog`) on every
   source, plus Telegram's live `MessageStatsRow`. 转发 without a configured
   `forward_channel` toasts toward Settings instead of opening the dialog.
3. `ItemDetailBody`, the annotatable body (see the next section).
4. 链接预览: a Telegram message's links, or one URL for the other sources (the HN story
   URL, whose ingest-prefetched `preview` renders at once; a tweet's first outbound link
   via `xPreviewUrls`). The live fetch runs only when there is no prefetched preview.
5. A footer with the original link and 隐藏 (`useHideItem`: optimistic removal, close,
   toast with 撤销).

Rules the parts share:

- The envelope is a click-time snapshot. The pane mirrors its own save and note writes in
  local state keyed on the envelope **object**; a reopen hands over a new object and the
  overrides drop.
- The body per source: Telegram text (linkified); the HN self-post HTML under its
  `AiSummaryBlock`; X's `xBodyText`, the same derivation `XCard` prints, so a highlight
  relocates across surfaces and iOS; the full RSS article via `useRssArticle`. An X
  long-form post takes RSS's shape through `useXArticle`. A saved snapshot's inline body
  skips either fetch.
- Cards never expand an article in place. RSS 「查看全文」 and the X article card open the
  pane, so there is exactly one rendering of an article to annotate.
- AI summaries sit outside `AnnotatedText`: machine words are not highlightable, as on iOS.
- While an RSS article is loading, the excerpt stands in and highlighting is off; a quote
  taken against the excerpt would relocate against different text.
- An X article body can arrive after the list did, so it is fetched even under
  `has_content: false`, and a bodiless answer is not cached forever (`staleTime` is a
  function). Only a promised body shows 加载中 or 「正文加载失败」; otherwise the pane says
  「未获取到 article 正文」.
- 评论's 保存并转发 saves the note first and only then opens `ForwardDialog` with it
  prefilled, so nothing reaches Telegram without also reaching the notebook.

Link previews: Telegram message previews come from
`GET /api/messages/{cid}/{mid}/previews`, a single URL from `GET /api/preview`.
`lib/extractUrls.ts` is the URL source shared by linkify and the pane. Preview thumbnails
are proxied unless `CONDENSER_PREVIEW_IMAGE_PROXY` is off, falling back to the media proxy
for images that came with the Telegram message.

## Annotations and notes (schema v18)

The web side of iOS's notes and highlights. A `saved_items` row exists while an item is
saved or has a note or annotations, so these writes also move the Saved list.

- Notes (`ItemNoteDialog`, `useNote`) and highlight comments (`AnnotationCommentDialog`)
  are whole-text overwrites: saving empty is the delete. `useNote` invalidates
  `['records']`, since the first note creates the saved row and clearing the last writing
  drops it.
- `lib/annotate.ts` is a behavior-identical port of CondenserKit's `Annotations.swift`,
  pinned by the same test cases. Change both sides together. `lib/domText.ts` is the DOM
  half: text index, offset ↔ Range, selection and caret readers.
- `AnnotatedText` never mutates nodes React owns. It paints with the CSS Custom Highlight
  API (`::highlight(condenser-annotation)` in `index.css`). Without that API, creating
  still works and located highlights just are not painted. A click on overlapping
  highlights picks the shortest one, as on iOS.
- Orphans, quotes the text no longer contains, are listed by `AnnotationOrphans`, never
  dropped: a re-derived body demotes highlights visibly instead of eating them.
- `useItemAnnotations.add` is not optimistic, since the server assigns the id. Removing
  and commenting are optimistic with whole-list rollback.
- Every card's time line carries up to three marks, none of them buttons:
  `ForwardedBadge`, `AnnotationBadge`, `VibeReaderBadge`.

## Search

- `SearchView` keeps the box's draft locally (300ms debounce). The URL holds the committed
  query and every filter, written with `replace`, so a search is a shareable link and Back
  leaves the page instead of un-typing a word.
- Status defaults to All, unlike the timeline's unread-first default.
- `useSearch.scopeParams` is the one place a picked scope becomes the API's `source` /
  `channel_id` / `feed`. A `feed` always travels with its source, because X and RSS key
  feeds on different things and the server 422s a bare `feed`.
- A 422 from the search endpoint renders as "nothing searchable" (the box holds only
  punctuation or emoji), not as an error.

## Forwards

- A message forwarded *into* a channel (`telegram.is_forwarded`) renders a `Forwarded`
  label above an indented soft-background box, with the source name as the box's first
  line. `forwardSourceName(msg)` picks `from_channel_name`, then `from_user_name`, then
  `post_author`; null means the label alone (private source, cache miss or unresolvable
  peer).
- An item the reader forwarded *out* carries `forwarded_by_me`, drawn by `ForwardedBadge`
  on the time line of all four cards. The two flags point in opposite directions and can
  sit on the same card.
- `/forwards` (`ForwardsView`, `useForwards`, `ForwardRecordRow`) lists the publish log
  with the record's own metadata above the item, because the comment belongs to the
  forward and one item can be forwarded twice. Deleting a record leaves the Telegram
  message in place, and the dialog says so.
- On success `ForwardDialog` patches `forwarded_by_me` across the item caches and
  invalidates `['forwards']`. When the response says `recorded: false` it patches nothing
  and warns instead.

## Cache mutation rules

- Item envelopes live in several caches at once: the paged timelines, search results, the
  saved list and the forwards log. Patch them through `lib/itemCaches.ts` (`patchItem` /
  `removeItem` / `findItem`), never through one query key, or two copies of a card drift
  apart.
- Optimistic updates are timeline-wide via `setQueriesData({queryKey: ['timeline']})` and
  use `setQueryData(['subscriptions'])` for subscriptions.
- Keyword filter CRUD invalidates `['filters-all']`, `['timeline']` and
  `['subscriptions']`, because the backend recomputes `is_filtered`.
- Errors surface as `sonner` toasts through `api.errorMessage`.
- shadcn primitives in `components/ui/` use the individual `@radix-ui/react-*` packages,
  not the unified `radix-ui`.

## Theme and new-content poll

- UI copy lives in `src/locales/{zh,en}/<namespace>.json`, Chinese first. A key
  missing in English shows the Chinese copy. `lib/openLanguages.ts` lists what readers can get (`zh`,
  `en`). The stored choice wins, else the first system language on the list, else English.
  `condenser-language` (`system` / `zh` / `en`) is per device and switching reloads the page, so no
  cached label survives. 摘要与转发语言 is the server's `content_language` in app meta, shared by all
  devices. Both rows name languages in themselves (`displayLanguageName`), 推文过滤语言 in the UI
  language (`languageName`).
  `index.html` repeats the resolution inline to set `<html lang>` before paint, with the list filled
  in by `vite.config.ts`.
- `lib/theme.tsx` provides light / dark / system (default system), stored in localStorage
  under `condenser-theme`. An inline script in `index.html` sets the class before mount
  to avoid a flash.
- `useNewContent` polls `/api/timeline/new?after=<head_cursor>` every 30s, paused while
  the tab is hidden. A hit shows a floating banner; clicking it refetches and scrolls to
  the top.

## PWA

- `vite-plugin-pwa` in prompt mode, production builds only; dev registers nothing. The
  service worker precaches the app shell so the installed app opens from local cache. A new
  build found in the background raises a persistent 「发现新版本」 toast, and confirming
  activates it and reloads. Checks run hourly and on `visibilitychange`
  (`lib/swUpdate.ts`, wired in `main.tsx` through `virtual:pwa-register`).
- `/sw.js` is served with `Cache-Control: no-cache` (`SPAStaticFiles` in `condenser/app.py`).
  Without it Cloudflare keeps the old file for 4 hours after a deploy and installed apps get no
  prompt. Verified in production on 2026-12-31: repeated requests answer `cf-cache-status:
  REVALIDATED`. The `max-age=14400` still seen there is Cloudflare's browser TTL, which
  browsers ignore when they check a service worker for updates.
- ⚠️ The navigation-fallback denylist (`lib/swDenylist.ts`, pinned by its test) excludes
  `/api`, `/p` and `/pa`. The Mac Catalyst app opens Purifier `/p/…?_pt=` links in the
  system browser, where the PWA's worker lives; without the entry the worker answers with
  the SPA shell and the ticket exchange never reaches the backend. Any new
  server-rendered path needs an entry. An installed worker keeps the old list until the
  reader accepts the update prompt.
- `lib/pwa.ts` snaps an installed desktop PWA window to phone size (420 × 920), since the
  layout is mobile-first.

## Vibe Reader link mode

Pairs with the `../vibe-reader-hn` browser extension and involves no backend. The full
contract is in `lib/vibeReader.ts`'s comments and its test; the plan is
`kb/plans/2026-09-02-vibe-reader-link-mode-and-hn-summary.md`.

- Transport is `window.postMessage` on our own origin, accepted only from
  `event.source === window` under the `vibe-reader` namespace, `v: 1`, pinned by a test.
- `index.html`'s `<meta name="application-name" content="condenser">` is how the
  extension recognizes a tab and injects its bridge. The bridge's presence means the
  sidepanel is open; there is no heartbeat, and `bye` arrives when the port drops.
- The link switch's truth lives in the extension. `setLink` only asks, and `linked` flips
  on the extension's answer, never optimistically.
- Only announced clicks are processed. One click / auxclick delegate on the document
  posts `condenser:open` for each new-tab http(s) link while linked, skipping
  `NO_ARTICLE_HOSTS`, and never calls `preventDefault`.
- Per-URL status (`vibe-reader:status`) is keyed by the `new URL().href` form and drawn by
  `VibeReaderBadge` for the card's last-touched link. It is never persisted and never in
  React Query.

## X surfaces

- Each X feed has its own view at `/s/:source/:feed`, with a `SidebarXFeedLink` row.
  `feed` threads through `useTimeline` / `useTimelineDays` / `useNewContent` /
  `useBulkRead` and the matching endpoints.
- For You joins the aggregate timeline only as far as its `aggregate` mode admits
  (`XAggregateMenu`); its sidebar row is the way to the full feed.
- The Subscriptions page's X block (`XSection`, `XSubscriptionRow`) shows `last push` and
  `parse errors`, so a silent feed can be traced to the probe rather than the server.
  A user feed's `name` stays NULL until the first push teaches the display name, and the
  row shows `@handle` until then.
- Feedback (thumbs and down-reason chips) is documented in `kb/docs/x-feedback.md`.

## Module inventory

Paths start at `frontend/src/` under `components/`, `pages/`, `hooks/` or `lib/`.
Keep one purpose line per module when adding, removing,
renaming, moving or changing responsibilities. See [frontend rules](../../frontend/AGENTS.md#rules)
for placement and generated UI exclusions. Related Swift views are noted below.

### Components

#### Shared components

| Component | Purpose |
|---|---|
| `Sidebar` | Unread `/`, All `/?all=1`, Saved, Forwards, Search, Filters, Subscriptions, settings and one source group per `GET /api/sources` entry |
| `SidebarSourceGroup` | Collapsible `/s/:source` header (`useCollapsedSources`), private `SidebarSubLink` dispatch |
| `SidebarChannelLink` + `navLinkClass` | Telegram channel row and shared nav class |
| `SidebarHnFeedLink` | Single HN feed → `/s/hn` |
| `SidebarXFeedLink` | Full feed → `/s/x/:feed` (`XGlyph` for For You/Following, `XAvatar` for accounts). Aggregate obeys `XAggregateMenu` |
| `SidebarRssFeedLink` | `/s/rss/:feed` with percent-encoded URL key |
| `PageHeader` + `IconBadge` | Reading header (icon, title, meta, actions) and muted lucide circle |
| `CalendarPopover` | Only dates with content in current channel/source/feed |
| `ChannelFilter` + `AllChannelsHidden` | Multi-channel visibility dropdown and all-hidden empty state |
| `ChannelFilterOption` | Channel visibility row |
| `ChannelAvatar` / `XAvatar` | Proxied avatars with colored initial fallback |
| `HnGlyph` / `TgGlyph` / `XGlyph` / `RssGlyph` | Matching colored squares (RSS uses em) |
| `HnFeedRulesMenu` | Future HN admissions (day quota, score floor, peak rank). Server merges one-key PATCHes |
| `SettingsDialog` | Telegram, theme, unread, 界面语言 + 摘要与转发语言 (once `OPEN_LANGUAGES` has two), 推文过滤语言, forward channel, Vibe Reader, devices, lock. Only post-gate login via Connect Telegram → `/connect-telegram` |
| `LanguageOption` | 推文过滤语言 pill, PATCH whole list per toggle |
| `SegmentedOption` | Settings single-choice segment (theme, unread, languages), optional icon above label |
| `DeviceList` | List and revoke device tokens in Settings |
| `ConfirmDialog` | Confirm modal with destructive and pending states |
| `VibeReaderPrompt` | Renders nothing, raises one-time 「开启联动？」 toast on unlinked hello. Only dismissal persists locally |
| `VibeReaderDot` | Settings bridge indicator (green linked, grey unlinked, absent without bridge) |
| `UnreadBadge` | Hide zero, cap at `999+` |
| `Spinner` + `FullScreenSpinner` | Inline and full-screen spinners |

#### components/timeline

| Component | Purpose |
|---|---|
| `Timeline` | Presentational day list, infinite scroll, new banner, loading/error/empty states |
| `TimelineDayGroup` | Static day divider and source dispatch |
| `TimelineSkeleton` | Loading rows |
| `DatedItemRow` | Per-item date and source dispatch for Saved, Search and Forwards |
| `MessageCard` | `item.telegram` header, text, media, webpage preview, forwarded-in box |
| `HnCard` | Title link, AI summary, admission badge (`hn.day_rank` from `qualified_rank`), meta, prefetched `LinkPreviewCard`, clamped self-post HTML. Vibe Reader links use `hnLinkAttrs` |
| `RssCard` | Feed, title link, AI summary or server text excerpt (no list HTML), 「查看全文」 opens pane |
| `XCard` | Author, linkified body with RT caption or article card, `XMedia`, `XQuoteCard`. Always render `XVerdictBadge` · metrics · `XFeedbackButtons` footer |
| `XQuoteCard` | Depth-one quote styled like a forward |
| `MessageMedia` / `MediaThumb` | Telegram single or 2/3-column grid and skeleton thumb with reserved aspect and file fallback |
| `XMedia` / `XMediaThumb` | Tweet layout and thumb (video badge, images via `/api/preview/image`) |
| `Lightbox` / `XLightbox` | Fullscreen Telegram message proxy / X proxied origin URLs (video links out) |
| `WebPagePreview` | Telegram inline preview |
| `LinkPreviewCard` | Self-fetched preview in pane and `HnCard` |
| `AiSummaryBlock` + `displaySummary` | Shared summary quote and presence check (iOS `AiSummaryBlock`) |
| `XFeedbackButtons` | 👍/👎 via `useFeedback`, click lit side to clear, 👎 opens one-shot reason chips. See [X feedback](x-feedback.md) |
| `XVerdictBadge` | For You chip opens pane, hidden for `neutral` and `null` |
| `XVerdictDetail` | 判定 row with score, neighbours, channel votes and model version |
| `ForwardedBadge` | 「我转发过这条」 from outbound `forwarded_by_me`, independent of inbound `telegram.is_forwarded` |
| `AnnotationBadge` | 「我在这条上写过东西」 via `hasNotes` (note or highlight) |
| `VibeReaderBadge` | Last-touched outbound link status via `useVibeReaderStatus` |
| `ItemDetailPane` | Single 条目详情 sheet in `AppShell` (see [pane structure](#item-detail-pane-and-link-previews)) |
| `ItemDetailInfo` | Source label/value pairs including pane-only HN admission time, X down reason and verdict details |
| `ItemDetailBody` | `AnnotatedText` around Telegram text, HN self-post, `xBodyText` or lazy RSS/X article |
| `MessageStatsRow` + `ReactionChip` | Live Telegram views, forwards, reactions via `useMessageStats`, never stored |
| `ItemNoteDialog` | 条目评论 (iOS `ItemNoteSheet`), replace or clear. 保存并转发 saves before prefilling `ForwardDialog` |
| `ForwardDialog` | 转发到我的频道 for all sources (`POST /api/forward`), stamp success unless `recorded: false` |

#### components/annotations

| Component | Purpose |
|---|---|
| `AnnotatedText` | Locate DOM quotes and paint with CSS Custom Highlight API without React node changes. Select for 高亮, click for 评论 / 删除 |
| `AnnotationCommentDialog` | Highlight comment (iOS `AnnotationCommentSheet`), empty removes only the comment |
| `AnnotationOrphans` | List 「失效的高亮」 for missing quotes |

#### components/search

| Component | Purpose |
|---|---|
| `SearchFilters` | Scope, All / Unread / Saved and sort below box |
| `SearchScopeMenu` + `SearchScopeOption` | Flat all/source/subscription menu from `GET /api/sources` including paused rows, exports `sourceGlyph` |
| `SearchFilterChip` | Header-size icon and label |
| `SearchResults` | Offset-paged `DatedItemRow` list, no scroll-to-read, 422 means “nothing searchable” |

#### components/forwards

| Component | Purpose |
|---|---|
| `ForwardRecordRow` | `/forwards` time, target, comment and actions above optional snapshot (`DatedItemRow`). Delete only local record |

#### components/filters

| Component | Purpose |
|---|---|
| `CreateFilterDialog` | Scope, channel, keyword and live preview |
| `ScopeOption` | Global / Single channel card |
| `ChannelPicker` + `ChannelPickerOption` | Searchable single channel and option |
| `FilterPreviewResult` + `FilterPreviewSample` | Loading/error/summary, near-miss rewrite (`Use arc*`), samples and one match |
| `HighlightedText` | Wrap server code-point ranges in `<mark>`, never match locally |
| `FilterGroupSection` + `FilterGroup` type | Scope section and type for `FiltersView.groupFilters` |
| `FilterKeywordChip` | Removable keyword pill |

#### components/subscriptions

| Component | Purpose |
|---|---|
| `TelegramSection` | Browse, add by handle and list channels |
| `SubscriptionRow` | Channel enable switch, actions and confirmations |
| `AddByHandleDialog` | Public @handle or t.me link |
| `BrowseChannelsDialog` + `BrowseChannelRow` | Joined-channel multi-select and row |
| `HackerNewsSection` | Subscribe, pause sampling, `HnFeedRulesMenu` and status |
| `XSection` | Add For You/Following/account, list rows, probe status (last push, parse errors, `XVerdictLine` inactivity explanation) |
| `XSubscriptionRow` | Archive size, last push, filter counts, `XLangFilterToggle`, `XAggregateMenu`, pause, unsubscribe |
| `XAggregateMenu` | For You/Following inclusion (`config.aggregate`), no “recommended only” for unjudged Following |
| `XLangFilterToggle` | For You ingest uses global language list (`config.lang_filter`), warn on empty |
| `RssSection` | URL add, browser OPML import, sorted `RssSubscriptionRow` list, polling and summary status lines. See module for adaptive `refetchInterval` and sort tiers |
| `RssSubscriptionRow` | Miniflux-style facts, verbatim error, refresh, pause, unsubscribe. Separate 异常 (yellow), failure (red), recovered warning (amber) |

### Pages

| Page | Purpose |
|---|---|
| `AppShell` | Desktop sidebar, mobile drawer, content, `ItemDetailPane`, `VibeReaderPrompt`, `installVibeReader(document)` |
| `TimelineView` | Owns timeline query and channel filter for `/`, `/c/:channelId`, `/s/:source`, `/s/:source/:feed` |
| `RecordsView` | `/saved` |
| `ForwardsView` | `/forwards` offset-paged publish log |
| `SearchView` | `/search` local debounced draft, committed query and filters in URL |
| `FiltersView` | `/filters` keywords by scope |
| `SubscriptionsView` | `/subscriptions` tab per source |
| `AppLogin` / `TgLogin` | Password unlock / Telegram step login (also `/connect-telegram`) |
| `AuthorizeView` | iOS device authorization via cookie in `App.tsx` before Telegram gate |

### Hooks

| Hook | Purpose |
|---|---|
| `useTgStatus` | `tg-status` auth gate |
| `useSources` | `GET /api/sources` tree for sidebar, search and Telegram gate |
| `useSubscriptions` + `useChannelLabels` | Telegram subscriptions and timeline channel ID → title join |
| `useSubscriptionMutations` | Enable/delete Telegram subscription |
| `useTimeline` / `useTimelineDays` / `useNewContent` / `useBulkRead` | Pages / calendar / poll / mark all read, all scoped by `source` and `feed` |
| `useInfiniteScrollSentinel` | Tail sentinel for Timeline, SearchResults and ForwardsView |
| `useScrollToRead` | 看过即读 |
| `useChannelFilter` | Visibility per channel on multi-channel views |
| `useRefresh` | Refresh one/all channels, fetch older or reset one |
| `useCollapsedSources` | Persist sidebar collapse |
| `useSaveToggle` / `useHideItem` + `useUnhideItem` / `useFeedback` / `useNote` | Optimistic changes across item caches via `lib/itemCaches.ts`, rollback on error |
| `useItemAnnotations` | Pane highlights (iOS `ItemAnnotationsModel`) |
| `useForwards` + `useDeleteForward` | Paged `['forwards']` log, non-optimistic deletion |
| `useSearch` + `scopeParams` | Paged `['search']`, sole scope → API translation |
| `useRssArticle` / `useXArticle` | On-demand pane article |
| `useLinkPreviews` + `useUrlPreview` | Telegram message previews / single URL preview |
| `useMessageStats` | Live Telegram pane stats (`staleTime: 0`) |
| `useAppMeta` + `useSetForwardChannel` / `useSetLanguages` | Runtime settings |
| `useAllFilters` + `useCreateFilter` / `useDeleteFilter` | Keyword filter CRUD |
| `useHnFeedRules` | Admission options, defaults, tooltip and single-key PATCH |
| `useXAggregate` | Aggregate modes and PATCH |
| `useVibeReader` | Bridge `available`, `linked`, `version`, `setLink` |

### Lib

| Module | Purpose |
|---|---|
| `api.ts` | Typed fetch (`ApiError` with the server's `code`, `errorMessage` = copy for that code or the caller's fallback, raw `detail` to the console) and proxy URLs |
| `types.ts` | Backend JSON mirror |
| `queryClient.ts` | Query client and global 401 handling |
| `itemCaches.ts` | All item caches, `patchItem`, `removeItem`, `findItem`, `invalidateItemLists` |
| `itemDetailPane.tsx` | Open envelope context |
| `sources.ts` | Source/row labels (`subRowLabel` under a source heading, `subTitleLabel` alone), URLs (`hnCommentsUrl`, `xTweetUrl`), synthetic X keys, `FEEDBACK_REASONS` |
| `xUrls.ts` | t.co expansion and shared `xBodyText` for `XCard` and pane |
| `format.ts` | UTC day keys, dates and numbers in the UI language, `tgMessageUrl`, `channelName`, `compactNumber`, `fullNumber` |
| `i18n.ts` | i18next setup over `src/locales/`, `t`, `Trans`, `TextKey`, `uiLanguage` (typed by `src/i18next.d.ts`) |
| `language.ts` / `openLanguages.ts` | Per-device language preference and its resolution / the languages readers can get |
| `names.ts` | Product names that are never translated |
| `linkify.tsx` / `extractUrls.ts` | Render links / extract URLs for links and pane |
| `sanitize.ts` | DOMPurify for HN, RSS and X articles, `proxyImages` |
| `annotate.ts` | Quote relocation matching Kit `Annotations.swift`, `selectionContext`, `hasNotes` |
| `domText.ts` | DOM text index, offset ↔ Range, selection and caret |
| `vibeReader.ts` | Protocol copy, bridge store, click delegate, per-URL status |
| `theme.tsx` / `unreadIndicator.tsx` | Theme and unread providers |
| `swUpdate.ts` / `swDenylist.ts` / `pwa.ts` | Update prompt / service-worker navigation denylist / standalone sizing |
| `utils.ts` | `cn` |
