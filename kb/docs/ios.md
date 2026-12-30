---
created: 2026-08-21
updated: 2026-12-30
tags:
  - ios
  - swiftui
  - app-store
---

# iOS app (`ios/`, monorepo)

## 从列表到详情（2026-12-27）

[阅读体验方案](../plans/2026-12-27-ios-experience/index.md) · [走查入口](ios-walkthrough.md)。下文按日期保留功能来历，旧版行为以本节为准。

- iPhone 底部和 Mac 侧栏共用时间线、订阅、收藏、设置。订阅可按名称或账号搜索，取消时恢复原位置。RSS 状态单独按需读取，只展示归纳后的错误和下次尝试时间。设置预览与卡片共用四档字号。清空转发目标需确认，影响所有设备。退出登录只影响本机。
- 四来源卡片共用作者栏、时间、星标和文字样式。X 原站统计和读者反馈分开，只有新踩才追问理由。点正文进详情，链接、引用正文、媒体和操作按钮各自响应。
- 四种详情共用 `ReadingDetail`。iPhone 默认大抽屉，可下拉到半屏、点关闭或从左缘右滑退出。选字或子层打开时阻止边缘退出。Mac 在列表右侧展开，窄窗覆盖列表。
- `ItemActionBar` 在正文外用 `safeAreaInset` 固定，`DetailActions` 决定顺序。来源动作后是收藏、我的笔记、复制链接和更多。没有链接就省去复制。更多包含转发到频道、分享图片，长文和 RSS 要等正文可用才允许分享。

| 来源 | 首位 | 更多里的来源操作 |
|---|---|---|
| X 短帖和长文 | 仅 X 图标，读屏与悬停为「在 X 打开」，直达原帖 | 有账号时显示作者主页 |
| Telegram | 公开频道打开 Telegram，私有频道仅保留可复制的消息地址 | 有正文时可复制全文 |
| HN | 外链打开原文，自文打开 HN 评论 | 外链另有 HN 评论 |
| RSS | 有文章链接才显示打开原文 | 无 |

### 阅读现场和记录

`ReaderSession` 让各列表共享同一份 `RecordSync`，写入按条目排队，详情按 key 读取最新状态。空星可重新收藏。取消收藏后仍有笔记或高亮就保留该行，三者都没有时移除，打开的详情保留到退出。失败回滚，收藏刷新同步远端删除。

新内容检查只取计数。点胶囊或手动刷新先提交已读，拿到新页才替换、回顶和清计数。失败保留原列表、位置和计数，可重试。分页和 Telegram 回填各有重试入口。锚点在内存更新，合并写入，离开时补写。主时间线快照按页边界保留至多 300 条，串行后台读写并丢弃过期版本。单源仍只在首页找锚点，找不到时提示已显示最新内容。

`SessionScope` 按规范服务器地址和本机登录 UUID 隔离阅读位置、快照和图片。升级不认领旧共享缓存，首次可能重新加载。退出或本站 401 使当前会话失效，取消在途请求并清理对应缓存，保留地址和字号。重新登录使用新 UUID，不依赖系统即时擦除图片磁盘缓存。

### 点图与播放

时间线、订阅、收藏和详情用 `MediaTarget` 定位附件。引用图与主帖图独立，照片按图集索引翻页，放大后优先平移，复原才允许下拉退出。文章配图也能打开大图。图片按会话、URL 和用途合并请求，最后一个消费者离开时取消。后台按目标像素解码，解码缓存预算 32 MiB，内存警告时清理。全屏与分享各取所需尺寸。X 缺预览图仍回退原图片代理，缩略解码不保证节省下载流量。

视频只在点按后通过本站鉴权请求。先 HEAD 确认类型和长度，GET 携单段 Range（上限 2 MiB），成功返回 206，无效范围返回 416。服务端最多同时处理四个分段请求。客户端不给服务端传任意媒体 URL。

- `/api/playback/x/{tweet_id}/{main|quote}/{index}` 用主帖 ID、归属和原数组序号定位，校验 `expected_tweet_id` 和 `expected_media_id`，避免换片或引用错位。
- `/api/playback/telegram/{channel_id}/{message_id}` 用相册子消息 ID，核对归档或收藏快照及远端附件。沿用 telememo 0.2.0 的客户端分段读取，普通文件不当作视频。
- 播放交给系统控件，退到后台暂停，关闭释放播放器并取消读取。本站 401 回登录，片源失效或旧服务不支持时可手动返回原帖，不自动跳出。X 和 Telegram 分别验收，只有原帖入口的来源仍未完成内播。
- 保留原有媒体、图片和时间线契约。先让兼容后端提供新接口，再交付客户端。受控分段和模拟器走查的边界见[已知问题](../known-issues.md)。

## 复制原始链接（2026-10-11）

四个来源的详情底部操作区均提供「复制链接」，成功后短暂显示「已复制」并提供触感反馈。
Telegram 复制当前条目的 `https://t.me/<username>/<message-id>`；没有用户名时使用
`https://t.me/c/<channel-id>/<message-id>`，相册用当前展示单元的消息 ID。
X 复制原始 `x.com` 推文链接，不经过 fixupx 或阅读代理改写；HN 使用原文链接
（self-post 使用讨论页），RSS 使用文章链接。没有可用链接的条目不显示按钮。
按钮由 `ItemActionBar` 共用，链接规则位于 Kit `TimelineItem.originalURL`。

> Written as a running log while this lived inside AGENTS.md — "see the iOS section
> above" style references mean AGENTS.md; commands and build conventions are in
> `ios/AGENTS.md`.

Native SwiftUI read-only client (spec: `kb/plans/2026-07-16-ios-reader-app.md`; device-token
auth spec: `kb/plans/2026-07-16-mobile-client-api-device-token.md`). Pure-CLI workflow —
xcodegen `project.yml` (single source of truth, `.xcodeproj` gitignored) + Makefile
(`make build / test / run / gen / clean`, simulator via `simctl`). Two layers:
`CondenserKit/` local SPM package (pure logic + Swift Testing tests, no UIKit) and
`Condenser/` app target. See `ios/AGENTS.md` for commands and conventions.
Phases 1 (skeleton) + 2 (auth: `AuthFlow`/`TokenStore` in Kit, `AuthSession` + `LoginView`
via SwiftUI `webAuthenticationSession`) + 3 (core reading: Models mirrored from
`frontend/src/lib/types.ts` with real-JSON fixtures, `APIClient` (Bearer, 401 →
`APIError.unauthorized`), `CondenserAPI` protocol for test stubs, `TimelineStore` /
`ReadReporter` / `NewContentPoller` in Kit; app side: `ReaderSession` composition
root wiring 401 → `AuthSession.handleUnauthorized`, `TimelineScreen` with scroll-to-read via
`onGeometryChange`, infinite scroll, pull-to-refresh, new-content capsule, unread toggle,
`MessageCard` / `MessageDetailSheet` / authed `ImageLoader`; debug-token env injection for
simulator, see `ios/AGENTS.md`) + 4 (three-tab `TabView`: Timeline / channels / saved —
`MessageListView` extracted as the reusable list core, `ChannelsScreen` +
`ChannelTimelineScreen` (per-channel `TimelineStore`, no snapshot/poller), `SavedScreen` on
`RecordsStore` (optimistic unsave + positional rollback; records are self-contained via
`message.channel`), `SnapshotCache` (Caches-dir JSON; timeline page 1 + subscriptions render
before network on cold start), fullscreen `ImageViewerScreen` (paged album swipe, UIScrollView
pinch/double-tap zoom, drag-down dismiss), `SettingsScreen` (server/device name, sign-out),
`TokenStore.deviceName`; 79 Kit tests; DEBUG deep-link walkthrough via
`SIMCTL_CHILD_CONDENSER_DEBUG_ROUTE`, see `ios/AGENTS.md`) done. Reading-experience polish
(2026-07-18): default view is **unread** (eye / eye.slash toolbar toggle; both modes snapshot-
cached), Settings is a 4th tab (screen no longer wraps its own NavigationStack), nav + tab bars
auto-hide on scroll-down / reappear on scroll-up (`AutoHideBars` on the ScrollView; decision
logic lives in Kit's `BarsVisibilityModel` — bar toggles change safe-area insets which feed
back into scroll geometry, so direction detection runs only during user scroll phases plus a
post-toggle cooldown, else it self-oscillates into a main-thread relayout freeze), card links
+ photos + webpage cards are directly tappable (shared
`linkified` in `Linkify.swift`, list-level `openURL` env → in-app Safari, photo tap → fullscreen
viewer), 5-line truncated text shows a blue "more" (hidden measuring copy), photo thumbs render
in fixed aspect boxes (`Color.clear.aspectRatio` + overlay + clip — fixes album grid overflow;
tall single photos clamp to 3:4), and `MessageListView.refresh` flushes the ReadReporter queue
first so pull-to-refresh in unread mode actually drops just-read items. Settings has a 4-step
**font-size slider** (小/正常/略大/大 + live mock-card preview): Kit's `FontScale` enum
(ordered presets, stored-value fallback, slider-index clamp) maps to a fixed `DynamicTypeSize`
(small/large/xLarge/xxLarge — overrides system Dynamic Type on reading surfaces only) via
`.readingFontScale()` in `ReadingFontScale.swift`, persisted through
`@AppStorage("condenser.fontScale")` and applied on `MessageListView` / `SavedScreen` /
`MessageDetailSheet`. 2026-07-19: **pull-up-to-fetch-older** — in channel timelines, once
local history is exhausted (`hasMore == false`) a bottom footer appears and continuing to
pull up (overscroll ≥ 70pt while dragging, Kit's `PullToLoadOlderModel` + geometry helper)
triggers `POST /api/tg/fetch-older/{id}` then resumes paging via the new `end_cursor`
field (`TimelineStore.fetchOlderFromServer`; `fetched == 0` → `olderExhausted` sticky until
refresh). Aggregate All/Unread views don't get the gesture (no per-channel semantics).
**Forward-source-as-subject** — forwarded cards/detail render the origin (channel avatar via
`/api/channels/{id}/avatar` — works for unsubscribed public channels, 404 → letter fallback;
name from Kit's `DisplayMessage.forwardSource`: channel → user → post_author cascade) as the
header subject, with "Forwarded by <subscribed channel> · time" as the caption line; hidden
sources (no name) degrade to the old plain "转发" tag. `ChannelAvatarView.channelID` is now
optional (nil → letter avatar, no request). **Multi-source Phase 4 (2026-07-21)**: Kit
models are envelope-based (`TimelineItem` + `HnStory`/`LinkPreview`; `DisplayMessage` lost
its read/saved flags), `CondenserAPI` speaks item keys (`markRead(keys:)`,
`saveRecord(key:)`, `DELETE /api/records/{key}`) + `sources()` (`SourceGroup`/`SourceSub`
with int-or-string `SubChannelID`; `/api/subscriptions` dropped), `TimelineStore`/
`NewContentPoller` take a `source` param, `ReadReporter` queues keys, `SnapshotCache`
dir carries a contract version (`condenser-snapshots-v2`, old snapshots = miss),
`hnPlainText` converts HN self-post HTML in Kit. App: source-switcher Menu top-left of
Timeline (All + added sources from `/api/sources`), tab 2 频道→订阅 (source→subs two-level
list; TG row → channel timeline, HN row → `HnFeedTimelineScreen` = source-scoped store),
`HnCard`/`HnDetailSheet` (title → Safari original / comments for self-posts, meta line,
day-rank, prefetched preview box), Saved/detail dispatch by source, debug routes gained
`hn` + `tab/subs`. Fixtures regenerated as envelopes
(`tmp/make_ios_fixtures.py`: mixed/tg/hn pages, hn_shapes, sources, records incl. a
temp-saved HN record). **Message stats + forward (2026-07-22)**: Kit gains
`ReactionCount` (unknown kind → `.other` forward-compat) / `MessageStats` /
`ForwardResult` / `AppMeta` models and off-protocol `APIClient` methods
(`messageStats`, `forwardMessage` — trims the comment, empty → body without
`comment` = native forward, `appMeta`, `setForwardChannel`); app: stats row in
`MessageDetailSheet` (views/forwards/reaction chips, fetched in the sheet's
`.task` — a `Group { if … }.task` never fires when empty, hence the
presentational `MessageStatsRow`), `ForwardDialog` sheet (preflights
`appMeta` → not-configured guidance / composer / success-with-link states,
error mapping per routers/messages.py), Settings 转发 section
(read/save `forward_channel`), debug route `forward/<cid>/<mid>[/<comment>]`
(auto-submit, real network — walkthrough `tmp/2026-07-22-ios-stats-forward/`).
**Silent refresh + gray toast, no polling (2026-07-22; superseded 2026-09-07 — see
「阅读现场恢复 + 蓝色胶囊」at the end)**: the timeline refreshes by
exactly two paths — the user's pull-to-refresh, and a silent auto-update on cold start /
return-to-foreground after ≥5 min background, which reports itself afterwards via a
**non-interactive gray "N 条新消息" toast** (auto-dismiss 4s, tap = dismiss). The 30s
`/timeline/new` poll loop and its blue tappable capsule were **removed** (user feedback:
interrupting mid-read is annoying) — nothing pops while you read. Kit:
`TimelineStore.loadInitial` returns the new-item count vs the rendered snapshot
(`@discardableResult`) for the cold-start toast; `ForegroundRefreshPolicy` (first-leave
timestamp, threshold check clears state) gates the foreground path; `NewContentPoller`
→ **`NewContentChecker`** (one-shot `check() async -> Int`, no count/reset/start/stop —
failures and missing cursor are 0). App: `MessageListView` owns the whole flow
(`checker:` param, nil for channel/feed views); `TimelineScreen` only flushes reads on
background. Foreground return calls `check()` **first** and only disturbs scroll when
count > 0 (scroll-to-top before refresh, else the new first screen lands above the
viewport and scroll-to-read false-marks it); 0 = reading position untouched. Walkthrough
`tmp/2026-07-22-ios-foreground-toast/`.
**X source (Phase 5, 2026-07-25)**: Kit gains the `XTweet` payload family
(`XMediaItem`/`XMetrics`/`XArticle`/`XQuote`/`XVerdict`+`XVerdictMeta`) plus the
source-generic `ItemFeedback` on the envelope, a `feed` scope on `TimelineStore` /
`NewContentChecker` / the timeline endpoints (X is the first source with *many* feeds),
`setFeedback`/`clearFeedback` on `CondenserAPI` with an optimistic toggle in both stores
(tapping the lit side = undo), and `xAvatarURL`/`proxiedImageURL`. `XTweet` owns the
card's pure logic (`bodyText` strips bird's `RT @orig:` prefix and drops a long-form
post's title-as-text, `displayName`, `tweetURL`/`profileURL`, `photos`). App: `XCard`
(+`XQuoteCard`/`XMediaView`/`XMediaThumb`/`XAvatarView`/`XGlyph`/`XVerdictBadge`/
`XFeedbackButtons`) and `XDetailSheet` (verdict evidence — score + labeled neighbours
with handles + `model@dims` — in Chinese; the card badge keeps web's English),
`XFeedTimelineScreen` reached from the subs tab's X group (**For You's only entry — it is
not in the aggregate timeline**), `ImageViewerItem` generalized to `ViewerPhoto`
(`.telegram(cid,mid)` / `.proxied(url)`), and `TruncatableText` shared with `MessageCard`.
Every image routes through the backend, so reading a tweet never contacts X.
`XVerdict`/`ItemFeedback` decode unknown values to `.other` rather than failing the page.
Debug routes gained `x[/<feed>]`, `detail/x/<feed>[/<id>]` and `tab/subs/<source>`.
161 Kit tests; walkthrough `tmp/2026-07-25-x-phase5-ios/`.
v1 spec complete; remaining polish: end-to-end
`ASWebAuthenticationSession` verify on device, video playback (non-goal).

**RSS source (Phase 6, 2026-08-21)**: the fourth source, and the smallest addition of the
four — no verdict, no feedback, no media, so the envelope only gains `rss` (`RssEntry`)
and nothing else in the Kit's plumbing had to move (`feed` scope, item keys, read/save,
records all came free from the X phase). Kit: `RssEntry` (+`RssBody`, `RssFeed.label`),
`rssPlainText`, `SourceID.rss`. App: `RssCard`/`RssGlyph`, `RssDetailSheet`,
`RssFeedTimelineScreen` + the subs-tab row, `makeRssStore(feed:)`, debug routes
`rss[/<index>]` and `detail/rss[/<id>]`. 223 Kit tests (+24); walkthrough
`tmp/2026-08-21-rss-phase4/`.

Three decisions worth keeping:

- **The body is a two-case enum, not a string.** (Superseded 2026-08-23: `RssBody` is
  gone, see「RSS：摘要、摘录、正文图、边缘右滑」below.) `RssBody.summary` vs `.excerpt` —
  a summary is a machine's paraphrase, and a card that renders it like the author's own
  prose is lying quietly, so the source travels with the text and the card marks it
  (「AI 摘要」). The detail sheet shows both, summary first: you tap in to read the
  article, not its paraphrase.
- **`rssPlainText` is not a generalization of `hnPlainText`.** HN's `text` is a subset
  small enough to enumerate; RSS is the open web's HTML. Three rules invert: anchor text
  is kept (HN swaps in the href because it truncates its own link text), `<script>` /
  `<style>` are dropped *with* their contents, and source newlines are whitespace — only
  block tags break lines, or a formatted feed hard-wraps mid-sentence. `<pre>` is the one
  exception, lifted out and put back after, so code keeps its indentation.
- **The glyph is amber, not `.orange`.** `HnGlyph` is already pure orange and the two
  squares sit adjacent in one timeline; identical colors mean no source mark at all. Only
  the walkthrough could catch this — an RSS card on its own looks fine.

⚠️ This landed **after** 1.0.0 went to review, so it rides the next build. Until a build
with `RssCard` is on the phone, `CONDENSER_RSS_ENABLED` stays false in production: a
shipped client that meets an unknown `source` renders a blank row (the X Phase 2 lesson).

> 下面六节（理由 chip 到标注）2026-11-15 从 `ios/AGENTS.md` 整段搬来，那边只留约束。

## 理由 chip（2026-07-26，schema v9）

踩之后追问一次「为什么不喜欢？」——`ItemFeedbackReason`（topic / promo / aiSlop /
engagementFarming / author，同样有 `other` 兜底；`engagementFarming`「博眼球」是
2026-07-27 加的，只动常量不动 schema），envelope 上是与 `feedback` **平级**的
`feedback_reason`（老版本 App 把 `feedback` 当字符串解，改成对象会整页解码失败，而 App
是单独升的）。两条规则：`TimelineStore` / `RecordsStore` 的 `setFeedback`（拇指，不带
理由）与 `setReason`（选理由，verdict 保持 down）都通过 `RecordSync` 写入，
一次请求写完整条标签，所以改正会丢掉过期理由、撤销连理由一起删；理由**可跳过**，跳过
零损失。UI 用原生 `confirmationDialog` 而不是内联 chip 行（手机上一行摆不下这些中文
标签），只在「这一下确实标成了踩」时弹；已选理由只在 `XDetailSheet` 的「反馈」行回显，
卡片上不画。理由集合的事实来源与跨端测试见 `kb/docs/x-feedback.md`。

## 转发源通用化（2026-07-27）

转发不再是 Telegram 专属。Kit 的 `forwardMessage(channelID:messageID:)` 换成
`forwardItem(key:comment:)`（打 `POST /api/forward`，服务端按 key 分派：TG 原生 forward /
引用发布，HN 渲染成「粗体标题超链接原文 + 来源行超链接讨论」，X 只发一条把域名换成
fixupx.com 的链接——x.com 不给 Telegram 供 embed，fixupx 给，作者/正文/图/引用推全在
预览卡里）。当时三个 detail sheet 的**收藏星标从 header 挪到底部动作行**，和新加的
「转发」并排——两件事都是「对这条做点什么」，摆在一起才好按；共用组件是
`ItemActionBar`，今天的布局见本文「从列表到详情」。
`ForwardDialog` 收 `itemKey` + `isTelegram`，后者只影响留空时的文案（「原样转发」vs
「只发标题和链接」）。旧的 `/api/messages/{cid}/{mid}/forward` 服务端保留为薄壳，所以
升级服务端不会打断手机上还没重装的旧版本。

## 判定通道 A 的证据（2026-07-29）

通道字母是开放字典（`[String: XVerdictChannel]`），所以后端加通道 A（作者先验）只需补
一行中文名与它的证据渲染：A 的证据不是权重对而是一句话（`XVerdictChannel.record`，
「@ibkr · 你踩过 6 次，赞过 0 次」），因为这个通道根本不读推文，只读账号。

## 外链统一出口（2026-07-29）

所有外链都过 `ExternalLink.swift` 的 `openExternalURL(_:purify:fallback:)`——X 的推文 /
主页链接先试 `twitter://` 深链进 X app（scheme 是改名前注册的，X 一直认；打不开再试一次
x.com 的 universal link），两条都不成才回落 in-app Safari，其余链接直接 Safari。「在 X 上
打开」要的是能点赞、能回复、已经登录好的原生界面，SFSafariViewController 里的 x.com 只是
个逼你登录的壳。网页链接 → 深链的映射在 Kit 的 `xAppURL(for:)`（纯逻辑，有测试）：只认
单条推文与作者主页两种确定形态，认不出就返回 nil 走网页——把人送进 app 的错误界面比留在
Safari 更糟。列表/详情用 `.externalLinks(safari:)` 接管子树链接；sheet 自己的按钮直接调
`openExternalURL`，因为 `@Environment(\.openURL)` 在 sheet 的 body 里读到的是**外层列表**
那份，Safari 会从这张 sheet 背后弹出来。深链有没有真的落进 X app 只能在装了 X 的真机上
验（`make device`），模拟器没有 X app，走的永远是回落分支。Purifier 开着时的分支顺序
（改写成功就不走深链、`purify: false`）见本文「Purifier 阅读代理」末条。

## RSS：摘要、摘录、正文图、边缘右滑（2026-08-23 ~ 09-19）

上面 Phase 6 的 `RssBody` 枚举在 2026-08-23 退役，定型后的五条：

- **feed key 是整个 feed URL**（读者输入什么就用什么作键，`RssFeed.label` 在学到标题前
  回落成去掉 scheme 的 URL）。所以 debug 路由 `rss[/<下标>]` 用下标而不是 key——URL
  塞不进路径段；`detail/rss[/<id>]` 则要翻页找，归档按时间倒序而想看的往往是老条目。
- **摘要不替代正文**：摘要是机器的转述，必须标出来，但也不该顶掉原文开头——只看转述
  没法快速判断文章本身。卡片先画正文开头 3 行（空白折叠成单空格、纯省略号截断，不给
  more），`AiSummaryBlock` 摘要块跟在下面：浅靛蓝底 + 左侧深一档同色竖条的引用块，
  「AI 摘要」标注在块内顶部（先撞上标注再读内容；靛蓝是因为琥珀/橙/天蓝都已有含义），
  卡片与详情 sheet 共用。Kit 面是两个属性：`displaySummary`（trim 后非空才算有）+
  `contentText`；详情 sheet 两样都给——摘要块在上、全文接在下面，因为点进来是要读文章的。
- **左边缘右滑关闭**（`EdgeSwipeDismiss.swift`）起于 RSS 详情：长文滚到底后下拉手势只会
  回滚内容，从左边缘右滑是给单手补的退路；手势用普通 `gesture` 不用
  `highPriorityGesture`，否则会抢走从边缘起手的纵向滚动。2026-09-19 起它不再挂在某个
  抽屉上，而是由 `detailSheetPresentation()` 的 iPhone 分支替**四个源**统一挂（之前只有
  RSS 有，X / HN / Telegram 三个关不掉）——新加的详情抽屉只要走这个修饰就自带；判定
  门槛在 Kit 的 `EdgeSwipe`（有测试）。
- **列表只有摘录，全文按需取**：envelope 的 `content_excerpt` 是服务端剥好的约 500 字
  纯文本，`content` 只有 `GET /api/rss/entries/{id}` 与改版前存下的收藏快照才带（feed
  正文平均 13.9KB、最长一条 7.1MB，一页 30 条全带就是一次几 MB 的下载）。Kit 面因此是
  两个属性：`contentText` 走摘录（卡片用；旧快照里没有摘录时才回落去解析 `content`），
  全文只在详情 sheet 解析。`RssDetailSheet` 打开时 `reader.api.rssEntry(id:)` 取一次，
  到手前先显示摘录，失败保留摘录并可重试。**解析结果（块序列，见
  下条）算一次存 state**，那是一整篇的正则，放在 body 里每次重渲染都会重跑（正是这次
  排查 RSS 卡顿找到的另一半）。后端计划
  `kb/plans/2026-08-23-rss-list-excerpt-detail-endpoint.md`。
- **正文里的图渲染成块**（起因是 rss:677 在 iOS 上看不到图）：Kit 的 `ArticleBlocks.swift`
  把全文 HTML 切成文本块 + 图片块（`articleBlocks(fromHTML:baseURL:)`；2026-09-16 从
  `RssBlocks` 改名，X 长文共用，渲染在 `UI/ArticleBlocksView.swift`）。**不是另一套 HTML
  处理**：先把 `<img>` 换成私用区占位符（U+E001，`<pre>` 用的 U+E000 的下一个码位）、
  跑完 `rssPlainText` 既有管线、再按占位符切块，两条路径共享同一份规则——副产物是
  `<script>` 里的 `<img>` 连占位符一起消失。src 相对路径按文章 link 解析、只留
  http/https，data: 占位图回落 `data-src`/`data-original`（WordPress lazy-load 插件的
  发法）；width/height 属性给 UI 预留纵横比（缺省 4:3，加载完换图片天然比例淡入）。图走
  `/api/preview/image` 代理，点图进 `ImageViewerScreen`（收全文所有图、从点中那张起）。
  **卡片仍不放图**——列表的账刚瘦下来，每条一张图的请求要单独算一轮。快照契约随之
  v2→v3（旧快照没摘录，decode 得出来但画成空白卡片，按 miss）。计划
  `kb/plans/2026-08-23-ios-rss-article-images.md`。

RSS 源的总计划：`kb/plans/2026-08-20-rss-source-opml-llm-summary.md`。

## 标注（2026-08-24，四个源）

条目 note + 正文高亮，数据全在服务端（schema v18，envelope 与 `feedback` 平级多了
`note` / `annotations`）。计划 `kb/plans/2026-08-24-annotations.md`。

- **Kit**：`ItemAnnotation` 模型、`locateAnnotation` 重定位纯函数（锚点是
  `{quote, prefix, suffix}` 引文三元组，锚在**屏幕显示的派生文本**上——精确搜 → 空白
  折叠兜底 → 上下文打分，`block` 只做 tie-break；nil = 孤儿）、`APIClient` 四调用（不进
  `CondenserAPI` 协议，`rssEntry` 先例）、`TimelineItem.hasNotes`、`RecordsStore.unsave`
  对带标注的行只翻旗标不移除（服务端不变式：行存在 ⟺ 收藏 ∨ note ∨ 标注）。
- **App**：`SelectableTextView` 长出 `highlights`（浅黄底 + 深黄下划线）+ 系统编辑菜单
  （选中插「高亮」；tap 命中**范围最短**的高亮后 `presentEditMenu`「评论/删除」，不自绘
  popover）；`ItemAnnotationsModel` + `AnnotatedTextView`（`UI/ItemAnnotations.swift`）
  四个详情 sheet 共用，孤儿高亮列在抽屉尾部（引文 + 评论 + 删除），`AnnotationBadge` 是
  卡片上的靛蓝角标——收藏列表因 v18 会列出「只标注未收藏」的行，靠它和空心星区分。
  「我的笔记」打开 `ItemNoteSheet`。保存失败保留草稿，放弃修改、删除已有笔记需要确认。
  「保存并转发」先保存，再在编辑流程内进入确认页，预填附言。改附言不改笔记。
  「更多 → 转发到频道」可直接进入确认页。两条路径都显式传入 ReaderSession。
  成功但 `recorded: false` 提示「已发送，转发记录未保存」。超时或结果不明不自动重发。
- **三条边界**：X 的定位底本是 t.co 替换后的 `xDisplayedText`（与 `linkifiedNS` 共享替换
  规则，改一处必须连改另一处）；RSS 摘录回落态高亮入口禁用（摘录不是定位底本），标注的
  block 下标数**文本块序列**（图块不占号）；引用推卡与 AI 摘要块刻意不接标注（别人的
  条目 / 生成物）。

## 分享图片（2026-08-23，四个源）

四个详情的 `ItemActionBar` 在更多菜单提供「分享图片」，把内容渲成一张长图交给系统
分享面板。截屏只截得到一屏，长文分享出去总是半截；而这个 app 连的是自托管实例，链接对外
没有意义——图是唯一能把一条完整内容原样递给别人的形态。计划与 grilling 结论：
`kb/plans/2026-08-23-ios-share-image.md`。

- **不截抽屉，另画卡片。** `ImageRenderer` 不渲染 UIKit 桥接视图，而抽屉正文恰好是
  `SelectableTextView`（`UITextView`）——直接渲染那块是空白。所以卡片是纯 SwiftUI，
  正文 `Text`，图片一律注入预载好的 `UIImage`：`ImageRenderer` 是同步一帧，视图里出现
  任何 async 加载都渲不进去。
- **内容取舍在 Kit（`ShareCard.swift`），不在视图里。** 源无关的模型（头像/标记 + 名称 +
  副标题 + 标题 + 块序列 + 落款），`ShareCard.build(item:channelTitle:articleBlocks:)`
  一个入口分派四个源。这么做是为了让「哪些东西会跟着图发给别人」有测试盯着：X 的判定与
  反馈不进图（断言方式是「同一条推文带不带 verdict，卡片一模一样」——`ShareCard` 是
  `Equatable`）、TG 的实时统计不进图（那是「此刻」的数字，印进一张会传播的图里只会过期）、
  RSS 用详情取回的**全文**而不是列表摘录（全文没到手时按钮按不动）。元信息行是**块**
  不是字段，因为它在四个源里的位置不一样（HN 紧跟标题、X 在正文与引用推之后）。
- **外观定死。** 固定浅色 + 固定字号（`readingFontScale` 刻意不生效：图是给收图的人看的，
  不该继承分享者的主题与字号），颜色全部写常量——`ImageRenderer` 解析 UIKit 动态色走的是
  进程当前的 trait collection，只靠 `\.colorScheme` 环境挡不住深色（深色模拟器上实测）。
  同理信源标记在这里重画了一份，没复用 `HnGlyph`/`XGlyph`/`RssGlyph`（那三个里有
  `Color.primary` 与 `Color(.systemBackground)`）。
- ⚠️ **位图高度超过 8192px 时，渲染不报错，给你一张全黑图。** 逐级实测：800×6526px
  正常，1200×9789px 全黑（`uiImage` 照样返回 UIImage、`pngData()` 返回 nil、JPEG 给出
  一张黑的）。所以是**先量后画**：`render` 只量尺寸不给绘制回调，量到的高度决定 scale
  （≤2730pt 走 scale 3 ≈ 1200px 宽，再长按 8192px 反推，下限 1x），装不下就报「这条内容
  太长了（约 N 屏）」。一篇阮一峰周刊 17555pt ≈ 21 屏正是被挡住的那类——**拒绝而不是切成
  多张**是拍过板的决定。
- **PNG 还是 JPEG 按高度分。** ≤4096px 走 PNG（文字边缘干净），更长走 JPEG q0.9——PNG 对
  照片几乎不压缩，一篇图多的长文能到十几 MB，而这些图是要发出去的。实测 TG 1200×1428
  PNG 532KB、X 1200×3134 PNG 1.6MB、云风博客全文 1005×8191 JPEG 3.1MB。
- **预载每张图 5 秒上限、并发跑**，到点没到的画灰色占位块（沿用后端给的纵横比，版面不塌），
  上限 24 张。一张挂掉的图不该让整次分享失败。
- 分享面板直接从最上层 VC present（`ActivityShare.swift`）：`ShareLink` 要求初始化时就
  持有成品数据，与「点了才生成」相性差；包成 SwiftUI sheet 的根视图则会先弹一张空白 sheet。
  产物落 `FileManager.temporaryDirectory`，面板关闭后删。文件名是 `condenser-<item key>`，
  接收端看到的不是 IMG_0001。
- Info.plist 多了 `NSPhotoLibraryAddUsageDescription`——分享面板里的「存储图像」缺了它会
  直接崩。**下个 build 提审会看到这条新权限声明**，只写入不读取。
- `ShareImagePresentation` 挂在动作栏，菜单关闭不打断生成。生成失败时按内容提供复制链接或正文，退出详情取消任务。DEBUG 走查用 `CONDENSER_DEBUG_SHARE=1`，等 `plan.canShareImage` 成立才触发。

## HN 摘要（2026-09-02，plan Phase C）

服务端给 HN story 写的摘要（schema v19，`hn_summary.py`）在 iOS 上的落点，照 RSS 的样子：
Kit `HnStory.summary: String?`（缺字段解 nil，所以 v19 之前的载荷与旧 build 都不受影响）+
`displaySummary`（`RssEntry` 同款：trim 后非空才算有）。`HnCard` 标题下、元信息行上放
`AiSummaryBlock`（与 RSS 卡同一个视图——机器转述在每张卡上得长一个样）；`HnDetailSheet`
元信息行下、正文 / 预览卡前，`SelectableTextView`，**不可标注**（机器的话，RSS 定的规则）；
分享图 `ShareCard.hn` 元信息块后接 `.summary` 块，与 sheet 同序。与 RSS 卡不同的是 HN
卡本来就没有正文可作参照（外链 story 什么都没有），所以摘要块直接跟在标题下，不存在
「摘要顶掉原文开头」的问题。随下一个 build 走，与 `RssCard` 同一批。验收图
`tmp/2026-09-02-hn-summary-display/`（本地后端 + 手工写入两条摘要，看完已还原）。

**签名与 App Store 就绪（2026-08-12）**: 发布素材已全部就位 —— AppIcon 资产目录
（`Condenser/Assets.xcassets`，1024 单尺寸/不透明/满幅，由 `tmp/make_ios_appicon.py`
按 PWA 同款漏斗+水滴设计生成）、`MARKETING_VERSION`/`CURRENT_PROJECT_VERSION`、
`ITSAppUsesNonExemptEncryption=false`、`PrivacyInfo.xcprivacy`（不追踪不采集，唯一
required-reason API 是 UserDefaults/CA92.1 —— 新增文件时间戳、磁盘容量一类调用要同步补
声明），外加 `make archive`（Release 归档 + `exportArchive`，method `app-store-connect`）。
**Apple 凭据不再硬编码在项目里（2026-08-13）**：唯一权威来源是 `~/Sync/apple-developer/`
（见其 AGENTS.md；secrets.env 用 envops 读）——`ios/Makefile` / `scripts/device.sh` 从
`APPLE_TEAM_ID` 取 Team ID，导出配置由 `scripts/ExportOptions.template.plist` 渲染 teamID
生成；asc CLI 认证已持久化到系统钥匙串（默认 profile `reorx-admin`，Admin 角色，裸跑即可）。
**ASC app record 已创建（2026-08-13）**：`com.reorx.condenser` / SKU `condenser-ios`，
经 `asc web apps create` 无头创建——app id、设备与 API key 等标识不入公开库，见私密 KB
`~/Code/kb.private/condenser/kb/docs/ios-app-store-release.md`。隐私标签、截图、文案、定价与
审核 demo 以私密 KB 为准，工程命令和提审限制见 [App Store 发布](../../ios/AGENTS.md#app-store-发布)。
~~⚠️ 阻塞点：付费 Team 下一台设备都没注册过~~ —— **已解除（2026-08-13）**：USB 连机跑
`make device`，`-allowProvisioningDeviceRegistration` 把这台 iPhone 自动
注册进了 Team（ASC API 实测可见），签名链路首次真正跑通。当时的安装一步被预告过的一次性
迁移挡住（旧 app 是旧免费 Personal Team 签的，`application-identifier` 前缀不匹配，
iOS 拒绝覆盖）——删旧 app 重装即可，装好后重走 `/authorize` 配对。历史教训与 Wi-Fi 构建
限制见 [真机部署](../../ios/AGENTS.md#真机部署)。**`make archive` 已实跑验证（2026-08-13）**：
ipa 落地 `.build/DerivedData/export/Condenser.ipa`，签名 Apple Distribution（云签名
自动补发分发证书），App Store 型 profile 有效期 1 年——发布链路本地部分全通。
**首版素材全部上架（2026-08-15）**：文案 / 分类（NEWS+PRODUCTIVITY）/ 年龄分级（4+）/
版权 / 定价（免费）/ 全 175 地区 / 内容版权声明 / 隐私标签（Data Not Collected，已
publish）/ 3 张 `IPHONE_65` 截图，全部经 asc CLI 无头完成。截图的造法（临时后端 +
只开 HN + debug 路由逐屏截）记在 `kb/docs/ios-walkthrough.md`「商店截图的造法」，
asc 的几个坑与 ASC 侧资源 id 在私密 KB。⚠️ 新建的 `PRIVACY.md` 是商店隐私政策 URL 的落点，
**提审前必须已 push 到 master**，否则 404（2026-08-15 已 push）。
**1.0.0 已提交审核，`WAITING_FOR_REVIEW`（2026-08-16 02:40 UTC）**：审核 demo server
（`kb.private/condenser/kb/docs/demo-server.md`，`condenser-demo.reorx.com`，只开 HN 源）
上线并验收，最后一个
`asc validate` 阻塞项由此消除；**build 1.0.0 (2)** 已 archive → upload → VALID → 挂到版本
（build 1 作废——它的 `LoginView` 预填的是作者的生产域名，审核员点下去必然认证失败，
读起来正是 2.1 的形状）；审核详情的 demo 账号与三步英文备注已填，密码是从
`hh-hk-01:/opt/apps/condenser-demo/.env` 现读现填的，所以不可能与服务器漂移；截图 4 张
（设置页那张 2026-08-16 补拍，模拟器直连 demo server，所以地址栏印的就是审核员会输入的域名）；
validate 0 error / 0 warning。提审前先过了一轮 **TestFlight 内部测试**（不需要 beta 审核，
而且这是唯一能在真机上跑提审二进制的途径——App Store 型 profile 没有设备清单），真机验过
demo 登录全流程后由用户拍板提交。⚠️ **审核期内 demo server 必须一直在线**，掉线就是 2.1。
查进度 `asc review status --app <app id>`；`asc review submit` 会报一个无害的自检错误，
处理方式记在私密 KB（别按报错重跑）。提交后又改了两处（价格与发布方式都不属于审核内容，
改了不影响在审的版本）：**定价 免费 → USD 2.00**，**发布方式改为手动**——过审后停在
`PENDING_DEVELOPER_RELEASE` 等人点发布。⚠️ 收费的前置是 ASC → Business 里的
**付费应用协议**（银行 + 税务）生效，这个状态公开 API 查不到，只能人去网页确认；没生效
则过审也上不了架。细节与两个 asc 定价坑见私密 KB。

## Mac Catalyst（2026-09-04）

Mac 阅读列表在重新获得窗口焦点时检查远端新内容：与上一次 focus 相隔超过十分钟才
发起一次请求，每次实际 focus 都重新计时。首次打开由正常加载或快照恢复负责，持续
阅读不轮询，短时间切换应用不重复检查。主时间线和 Telegram / HN / X / RSS 单 feed
列表各自按当前过滤范围计数；隐藏的列表不参与焦点检查。

有新内容时顶部显示蓝色「N 条新内容」胶囊，列表和阅读位置保持原样。点击主体才回顶
刷新，点击关闭只隐藏提醒；数量未变化时沿用关闭记忆。当前页面标题靠内容区左侧排列，
收起侧栏后紧接窗口控制按钮，保留系统必要的间距。iPhone 的前后台检查规则与标题布局
沿用原有行为；登录页在两端均使用 Condenser 主图标的漏斗图片。

iOS app 编成 Mac app 的三条路线里选了 Catalyst（plan `kb/plans/2026-09-04-mac-catalyst.md`
§1 有比较：Designed for iPhone 零代码但固定手机窗口，原生 macOS target 要重写 5 个 UIKit
文件）。实验先行：不改一行 Swift 就编过了，之后的适配全是「Mac 上该长什么样」而不是
「Mac 上能不能跑」——侧栏代替底部 tab 栏、阅读列限宽、详情抽屉 `.page` 尺寸 + 关闭钮 +
Esc、外链开系统浏览器、设备名取主机名。四个源的卡片 / 抽屉 / 登录（ASWebAuthenticationSession
→ 默认浏览器 → `condenser://auth` 回调）/ 分享面板在 Mac 上全部实测通过，截图
`tmp/2026-09-04-mac-catalyst/`。

两个真正的发现：**① `.sidebarAdaptable` 的 TabView 在 Mac 上切 tab 丢 Observable 环境**
（Fatal error，修法是每个 tab 内容各挂一次 `.environment(reader)`）；**② Catalyst 走
data-protection keychain**，ad-hoc 签名的构建 `SecItemAdd` 静默 -34018，token 存不住——
`make build-mac` 因此缺省团队签名 + entitlements 里显式写 `keychain-access-groups`
（不写 Xcode 不嵌 profile），`KeychainStore.write` 也从此把失败写进 OSLog。工程细节
见本节末「工程细节」，走查的坑见 `kb/docs/ios-walkthrough.md`「Mac Catalyst 走查」。

**同日下午的两处 Mac 修正**（用户实机反馈）：字号滑块在 Mac 上无效且字偏小——Catalyst 的
Mac idiom 根本没有 Dynamic Type（任何 category 都是 body 13 / subheadline 11），卡片正文的
`.subheadline` 只有 11pt。阅读界面的 `.font(.xxx)` 全部换成 `.readingFont(.xxx)`（111 处，
脚本迁移），iPhone 上行为不变，Mac 上按档位取显式点值，表在 Kit `ReadingTextStyle`（基准 iOS
默认表，「正常」两端一样大；5 个测试）。侧栏不能收起——底层 `UITabBarController.sidebar.isHidden`
接到 AppStorage 开关，工具栏按钮 + View 菜单 ⌥⌘S（⌃⌘S 被 UIKit 一个不管用的内置命令占着，
重复注册直接崩）。截图 `tmp/2026-09-04-mac-sidebar-fontscale/`。

**同日晚：详情改成右侧栏**（用户反馈：`.page` sheet 比窗口宽时 macOS 会把整个窗口挪开给它
腾位置，窗口贴着屏幕左边一开详情就被顶着往右跑）。`DetailPresentation`（`UI/Platform.swift`）
iPhone 仍弹 sheet、Mac 在列表右侧展开一栏，宽度规则在 Kit 的 `DetailColumnLayout`（45%，夹在
360–520pt，放不下两栏就盖满），选中卡片铺 accent 底色，关闭钮 + Esc；三个源的详情 sheet 零改动，
因为它们只认 `detailSheetPresentation()`，那一层按环境里有没有 `detailColumnDismiss` 切形态。
走查踩了一个值得记的坑：容器宽度量在 HStack 自身上会和栏宽互相追、布局死循环吃满 CPU，
细节与修法在下面「工程细节」。截图 `tmp/2026-09-04-mac-detail-column/`。

### 工程细节

2026-11-15 从 `ios/AGENTS.md`「Mac Catalyst」整段搬来，那边只留约束。

适配集中在 `UI/Platform.swift`：`Platform.isMac`（编译期判断，不用
`userInterfaceIdiom`——Catalyst 的 iPad idiom 会答 pad）、`readingColumn()`（列表限宽
720pt 居中）、`detailSheetPresentation()`（iPhone 两档 detent + grabber；Mac `.page` 尺寸
+ 右上关闭钮 + Esc）、`Platform.deviceName`（Catalyst 的 `UIDevice.name` 是字面的
「iPad」，Mac 上取主机名）。`MainView` 的 TabView 加 `.sidebarAdaptable`（Mac 变侧栏，
iPhone 不变），`AutoHideBars` Mac 上直通，外链 Mac 上直接开系统浏览器（没有 X app 可深链，
Catalyst 的 SFSafariViewController 本来就是转手给 Safari）。当前 View 标题统一走
`readerNavigationTitle()`，Mac 使用 editor 工具栏角色靠左排列；登录页两端共用主图标的
`ShareMark` 图片。Mac 各列表的 focus 检查只更新蓝色胶囊，通知按窗口与当前可见列表投递，
避免隐藏 tab 重复请求。

- **project.yml**：`SUPPORTS_MACCATALYST` + `TARGETED_DEVICE_FAMILY[sdk=macosx*]: "2,6"`
  （6 = Optimize for Mac，AppKit 尺寸的控件；iOS SDK 下仍是 `"1"` iPhone only，别把 2 加进
  base——商店那边就要交 iPad 截图了）+ `SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD: NO` +
  `DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER: NO`（同 bundle ID = 同一个 app record 的
  macOS 平台，universal purchase）。`Condenser-macCatalyst.entitlements` 只挂在
  macOS SDK 下：App Sandbox + 网络客户端 + 相册写入 + **keychain-access-groups**。
- **每个 tab 内容各挂一次 `.environment(reader)`**（`MainView.tabs`），DEBUG 的三个 sheet
  同样：`.sidebarAdaptable` 在 Mac 上切到非首个 tab 时，新 tab 的视图树拿不到外层注入的
  Observable，直接 Fatal error。iPhone 不受影响。
- ⚠️ **`make build-mac` 缺省团队签名**（Apple Development + 自动 profile，
  `-destination 'platform=macOS,variant=Mac Catalyst'` 指向这台 Mac，首次会把它注册进团队），
  不是 ad-hoc：Catalyst 走 data-protection keychain，ad-hoc 签名没有 keychain-access-groups
  entitlement，`SecItemAdd` 静默返回 -34018，token 存不住——症状是每次重启回登录页而
  服务器地址还在（UserDefaults）。`KeychainStore.write` 现在会把非零状态写进 OSLog
  （subsystem `com.reorx.condenser`）。`MAC_SIGN=adhoc` 本是「只想编译」的入口，
  2026-09-16 起过不了 provisioning 检查（`kb/known-issues.md`）。
- 换签名后首次启动 macOS 会问「differs from previously opened versions」（沙盒容器归属），
  点 Open Anyway 一次即可。
- **字号档位在 Mac 上不走 Dynamic Type**（2026-09-04 用户反馈滑块无效、字偏小）：Catalyst 的
  Mac idiom 没有 Dynamic Type，实测 `UIFont.preferredFont(forTextStyle:compatibleWith:)` 对任何
  content size category 都答同一尺寸（body 13 / subheadline 11），`.dynamicTypeSize` 随之成了
  空操作；而卡片正文用的 `.subheadline` 在 Mac 表里只有 11pt（iPhone 15pt），这就是偏小的原因。
  修法：阅读界面的文字样式一律用 `.readingFont(.subheadline[, weight:])` 而不是 `.font(.xxx)`
  （`UI/ReadingFontScale.swift`）——iPhone 上仍是 Dynamic Type 样式，Mac 上按环境里的档位换成
  显式点值，表在 Kit 的 `ReadingTextStyle`（基准 = iOS 默认表，四档倍率对着 body 15/17/19/21，
  所以「正常」在两端一样大）。`readingFontScale()` Mac 上写的是这个环境值；`SelectableTextView`
  的 UIFont 同表；分享图没挂档位、拿到缺省「正常」= iOS 尺寸，两端出图从此一致（之前 Mac 上
  分享图是 13pt 的）。⚠️ 阅读界面新加文字别写 `.font(.caption)`——iPhone 看不出问题，Mac 上
  那一处不随滑块变。
- **侧栏可收起**（同日）：`.sidebarAdaptable` 的 TabView 在 Catalyst 上底层是 tabSidebar 模式的
  `UITabBarController`，SwiftUI 没暴露收起入口、也不像 `NavigationSplitView` 自带按钮。
  `UI/MacSidebar.swift`：AppStorage 开关 `condenser.mac.sidebarHidden` → `MacSidebarApplier`
  （挂在 TabView `.background` 的 UIView，进 window / 开关变时写 `tab.sidebar.isHidden`，公开
  API）；四个 tab 根界面 `.macSidebarToggleToolbar()` 放工具栏按钮，View 菜单「显示/隐藏侧栏」
  **⌥⌘S**（Finder 同款）。两条弯路：UIKit 已在响应链注册了 ⌃⌘S → `toggleSidebar:`，自己再挂
  ⌃⌘S 建菜单时因重复**直接崩**；而那个 `toggleSidebar:` 用 `sendAction` 发上去什么也不发生，
  所以不借它。Catalyst 的 NavigationStack 工具栏不分左右，按钮落在标题右侧那组里。
- **详情在 Mac 上是右侧栏，不是 sheet**：`Platform.swift` 的 `DetailPresentation`，iPhone 仍是
  `.sheet(item:)`，Mac 上 `HStack` 在列表右侧展开详情栏；`MessageListView` / `SavedScreen` 都走
  `.detailPresentation(item:)`，列表里被选中的卡片 `.detailSelectionHighlight` 铺一层 accent
  10% 底色。宽度规则在 Kit 的 `DetailColumnLayout`（有测试）：窗口宽的 45%，夹在 360–520pt，
  列表放不下 320pt 时栏盖满整个内容区（仍在窗口内）。三条要记的：① 详情视图必须
  `.id(item.id)`——sheet 每次都是新视图树，栏里换条目只是换参数，不加 id 上一条的 `@State`
  （标注模型、已取的全文）会留给下一条；② 栏不是 presentation，`@Environment(\.dismiss)` 在
  里面是空操作，关闭走 `\.detailColumnDismiss` 环境值，`DetailSheetPresentation` 见到它就换成
  「顶部一行关闭钮 + Esc」形态（DEBUG 直接弹的 sheet 仍走 `.page` 分支）；③ ⚠️ 容器宽度要量
  **`.frame(maxWidth: .infinity)` 之后**的尺寸——直接量 HStack 会把子视图总宽量进去，栏宽取自
  上一轮测量值再加 1pt 分隔线就比容器宽，测量值每轮 +1，布局死循环：实测三个实例各吃满一个
  核，AppleScript quit / ⌘Q 全无响应，只能 `kill -9`。DEBUG 路由 `detail/…` 在 Mac 上也走
  这个栏（`ReaderSession.debugDetailRequest` → `MessageListView` 认领）。
- **商店侧还没做**（待 iOS 审核解掉后）：Mac App Distribution + Mac Installer Distribution
  证书、`make archive` 的 Catalyst 变体、ASC 加 macOS 平台版本 + Mac 截图、单独过审。

## 阅读现场恢复 + 蓝色胶囊（2026-09-07）

Plan `kb/plans/2026-09-07-ios-state-restore-new-content-pill.md`。把 2026-07-22 的「冷启动
快照→网络整页替换 + 回前台自动回顶刷新 + 灰 toast」整个换掉：**打开 app 看到的就是上次
离开时的样子**——同一个 tab、同一个信源过滤 / 未读开关、订阅 tab 里推进去的那个 feed、
列表滚到同一张卡片、上次开着的详情抽屉也还开着；有没有新内容另问一句，用列表上方一枚
**蓝色可关闭的胶囊「↑ N 条新内容 | ✕」**告知：点主体才回顶 + 刷新，点 ✕ 只收掉，列表
分毫不动。蓝色是刻意与旧灰 toast 区分——灰 = 只是告知，蓝 = 点了有动作。

- **服务端**：`GET /api/timeline/new/count`（`timeline.query_new_count` → 各源
  `count_new`，与 `fetch_new` 同一份 WHERE 换 `COUNT` 投影；Telegram 数显示单元，相册算一条）。
  以前胶囊的数字来自 `/timeline/new?limit=100`——拉 100 条 envelope 只为读一个 `count`。
  `/timeline/new` 原样保留（web 仍用它取 items）。
- **Kit**：`ReadingState` + `ReadingStateStore`（UserDefaults；tab / source / unreadOnly /
  `pushed: PushedDestination` / `lists[scopeKey] = {topItemKey, openItemKey}`，容量 32）；
  `TimelineStore.scopeKey`、`loadInitial(preferSnapshot:) -> Bool`（启动路径：快照非空就停在
  快照上不打网络，快照即现场）、`persistSnapshot()`（退后台 + 每次 `loadMore` 后写回当前已加载
  的全部页，含本地已读标记；超 300 条截到页边界并带上那一页的 `next_cursor`，恢复后翻页不漏段）；
  `NewContentChecker` 改打 count 接口；`ForegroundRefreshPolicy` 阈值 300s → 60s（原来
  5 分钟是怕刷新打断阅读位置，现在只是个胶囊，唯一成本是一次 COUNT）。
- **App**：`MessageListView` 改用 `scrollPosition(id:)` + `scrollTargetLayout()`（顶部哨兵进
  LazyVStack；读绑定 = 记现场，写绑定 = 回顶 / 恢复），`scrolledID` / `selectedItem` 变化即写
  `ReadingState`；首个 store 走 `preferSnapshot`，停在快照上就 `check()` 弹胶囊，回前台按
  policy 再 check；切信源 / 未读重建的 store 仍走旧路径（快照→网络替换，无提示）。
  `ReaderSession` 从 `ReadingState` 恢复 source / unreadOnly；`MainView` 恢复 tab 与
  `subscriptionsPath`（NavigationPath → `[SubDestination]`，栈顶写进 `pushed`）。
- **边界**：推入的单 feed 视图不落快照（沿用「临时态」决定），恢复它 = 进到那个 feed + 首页里
  找得到锚点就滚过去；胶囊不自动消失；✕ 掉的那个数在同一进程内不再弹，刷新后清零。
- **走查**（模拟器 iPhone 17 Pro，`tmp/2026-09-07-ios-state-restore/`）：滚到深处 → 开抽屉 →
  切到设置 app 退后台 → 往 dev DB 插 3 条消息 → 杀掉重开：列表停在同一张卡片、抽屉重开、
  胶囊「3 条新内容」；点 ✕ 只收胶囊、无网络请求；再开一次点主体 → 回顶 + 刷新，新消息在顶部。
  两个走查的坑：Simulator 窗口有标题栏 + 机身边框，cliclick 坐标要按 `screencapture -R` 的
  窗口截图换算而不是按 simctl 截图等比缩放（差了约 60pt，会点到导航栏上）；另一个 Claude
  session 的 Chrome 会抢前台，点之前先 `activate` 并确认 frontmost 是 Simulator。
  Kit 298 / 后端 817 测试全绿；Mac Catalyst 构建通过（未走查）。

## Purifier 阅读代理（2026-09-07）

设置页「阅读」分组一个开关（`UserDefaults` key `condenser.purifier`）。开着时，app 内所有
外链先改写成服务端阅读代理地址 `<server>/p/<host>/<path>?<query>` 再交给
SFSafariViewController（Mac 上是系统浏览器）；plan `kb/plans/2026-09-07-purifier.md`。

- **改写塞在 `openExternalURL` 内部**（`Purifier.shared.rewrittenURL(for:)`），5 处
  `.externalLinks()` 子树 + 3 个详情页直调零改动；X 深链仍按**原始** URL 判断，改写只影响
  最终落到浏览器里的那条。不改写的只有三类：X（x.com / twitter.com 及 www. / mobile. / m.
  变体）、t.me、非 http(s)；指向 condenser 自身的也不包。
- **Kit 纯逻辑**：`purifiedURL(_:base:ticket:)` 用 `percentEncodedPath` / `percentEncodedQuery`
  原样透传（`.path` 已解码会把 `%2F` 变成分隔符，`URLQueryItem` 重建会二次编码），票据是
  字符串拼接 `&_pt=`；`PurifierTickets` 是票据缓存状态机，`cached` 与 `shouldRefresh` 分开
  ——进 60s margin 该换票，但手里这张到硬过期前仍可用。19 + 5 例测试。
- **鉴权**：Bearer 换一张 5 分钟票（`GET /api/purifier/ticket`）拼进 URL，服务端验票后种
  30 天 `condenser_reader` cookie 并 302 到干净 URL；SFSafariViewController 与 Safari 共享
  cookie，所以票只需换一次。票据是"锦上添花"：点击永远同步、用当下缓存的票（可能 nil）。
  预热三处：登录成功（`ReaderSession.init` → `configure`）、开关打开、回到前台；登出
  `reset()` 清票不清开关。**2026-09-08 review fix #6**：票据与 cookie 都签进 device id，
  ticket 端点只认 Bearer（web 会话本来就用自己的 cookie 开 `/p`），服务端每次请求查设备
  仍存在——web 设备页吊销一台手机，它手里的 reader cookie 立刻失效；`/api/auth/logout`
  也删 reader cookie。客户端契约不变（票据仍是不透明串 + `ttl`），Kit 无需改。
- **走查记录**（`tmp/2026-09-07-purifier/ios-*.png`、`mac-*.png`）：开关开 → HN 详情
  「打开原文」→ 地址栏 condenser 域名、后端 `ticket → /p?_pt 302 → /p 200`；开关关 →
  原站；X 推文 → x.com。Mac Catalyst 是沙盒 app，`defaults write` 要写进
  `~/Library/Containers/com.reorx.condenser/Data/Library/Preferences/`，写到外面开关不生效。
- **X 推文进代理（2026-09-17，plan `kb/plans/2026-09-17-purifier-x-fxembed.md`）**：服务端用
  FxEmbed API 把一条推文渲染成讨论页，所以 Kit 的排除判定从「按 host」改成
  `isPurifierExcluded(host:path:)`——x.com / twitter.com 的**推文路径**改写，主页 / Spaces /
  搜索 / 长文仍是原链接（与后端 `rewrite_url` 同一个正则形状）。`openExternalURL` 的分支顺序
  跟着改：**改写成功就不再走 X 深链**（开关的语义是「在 condenser 里读」；不这样推文在手机上
  几乎进不了代理）。代价：代理页里想去 X app 要靠「原网页」，SFSafariViewController 里通常跳不
  进去。X 详情页的 X 图标和更多里的「作者主页」传 `purify: false`——读者正在读这条推文，
  点这里要的是 app。Kit 337 例；没做模拟器走查（模拟器没有 X app，深链分支本来就走不到）。

## X 长文全文（2026-09-16）

Plan `kb/plans/2026-09-16-x-article-full-content.md` §5.2。长文推的列表载荷多了
`article.has_content`，正文（服务端渲染好的 HTML）只在 `GET /api/x/tweets/{id}` 与收藏快照里
（`XArticle.contentHTML`）。三处：

- `XCard` 依据 `hasContent` 给出查看全文或「暂未获取全文」提示。旧载荷缺字段时不推断状态。
- `XDetailSheet` 和 `RssDetailSheet` 共用 `DetailArticle`。快照有正文时直接使用，否则按需取详情。加载中保留预览，失败可重试，没有全文时明确提示。
- `ArticleDocument` 在原有 `articleBlocks` 文本和图片之上附加标题、段落、代码和图注样式。样式对不齐就显示普通文本，保持高亮底本和文本块编号。HN 预览实体只解一次，X 短链只替换原输入中的匹配。

## 界面文字与语言（2026-12-30）

所有界面文字在三份 String Catalog 里，源语言中文：`Condenser/Localizable.xcstrings`（界面）、
`CondenserKit/Sources/CondenserKit/Localizable.xcstrings`（错误、状态、分享图）、
`Condenser/InfoPlist.xcstrings`（权限说明）。Xcode 按键名生成符号，`login.server` 写作
`.loginServer`，写错键名编译失败。新增文字的写法见 `ios/AGENTS.md`。

- **Kit 返回资源，界面负责显示**：错误和提示是 `LocalizedStringResource`，切换语言后重新解析。
  分享图的副标题和文件标记可能是数据也可能是文案，用 `DisplayText` 区分。
- **服务端错误按 code 显示**（`APIError.message`）。没有 code 或不认识的 code 只显示状态码，
  不把服务端的英文 `detail` 直接给读者。
- 打开阅读代理的票据带上当前界面语言（`interfaceLanguage()`），代理页面跟着显示。
- 日期与相对时间跟随界面语言。此前 app 只声明英文，中文系统上也显示
  `Jul 24, 2026`、`5 minutes ago`，现在是 `2026年7月24日`、`5分钟前`。

### 跟随哪种语言

跟随系统的首选语言，两种都没有时用英文（法语系统得到英文界面）。由三处决定，要一起改：
`project.yml` 的 `developmentLanguage: en`、`CondenserKit/Package.swift` 的
`defaultLocalization: "en"`、资源文件里真的有对应语言。声明了英文而没有英文资源，界面会直接显示键名。
源语言仍是中文，写在 `.xcstrings` 的 `sourceLanguage`。

### 从设置页跳去改语言

app 内不做切换，语言由系统的单 app 语言设置决定。

- **Mac**：`UIApplication.openSettingsURLString` 的 `open` 返回 `true`，但什么都不打开
  （实测，`canOpenURL` 为 `false`）。所以 Mac 显示路径文字。
  `x-apple.systempreferences:com.apple.Localization-Settings.extension` 能打开「语言与地区」，
  但不是公开文档里的地址，没有采用。
- **iPhone**：模拟器（iOS 26.5）上同一接口只到「设置」首页，没有进 app 自己那页。真机未验证。
  手动进「设置 → App → Condenser → 语言」可以选「简体中文」或 English，选完重开 app 生效（模拟器实测）。
- **相册权限弹窗跟的是系统语言**，不跟单 app 语言设置：英文系统里单独给 Condenser 选中文，
  界面是中文，弹窗连同里面的说明仍是英文（iOS 26.5 模拟器实测）。这是系统行为，app 改不了。
