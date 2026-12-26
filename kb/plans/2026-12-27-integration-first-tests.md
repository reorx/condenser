---
created: 2026-12-27
tags:
  - testing
  - timeline
  - probe
  - search
  - ios
---

# Condenser 测试精简与跨层验证

## PRD

### 背景与目标

现有测试已经大量使用真实服务、数据库和网页。维护成本主要在于同一个操作分开布置几遍、客户端与服务端各自对着样本通过，以及用等一会儿来推断请求进度。用更少的独立场景，直接核对读者会看到的结果。没有删减比例目标。

### 验收

1. 读者停留在未读时间线时，已读消息不增加新内容数。新相册只算一条。能同时发现数量错、内容错、频道范围错。
2. X 探针能用设备身份取得订阅、同步关注列表、推送内容。服务端不接受推送时，探针会报告失败。验证无需连接真实 X 账号。
3. 网站搜索可从分享链接恢复范围。筛选、清空、输入没有可搜索文字、服务器暂时出错，各有对应结果。浏览搜索结果依旧不会把条目标为已读。
4. iOS 已读状态能按请求的实际先后顺序检查。失败后继续显示待同步，重试确认后才消失，前一批成功不能清掉后一批。
5. 保留存量数据兼容、净化阅读安全、登录授权、重复转发与付费服务边界。运行结果能解释每项删减保住了什么，未复现的风险与已证实的回归分开报告。

不改变现有产品、服务接口、部署或数据。不操作线上实例，不做真机验收，不更换测试框架。测试中发现的业务错误单独记录，避免在测试精简中悄悄改掉行为。

## Tech Design

### 方案

按一次用户操作穿过哪些真实边界来判断重复。后端同一临时库请求两个接口并保留独立的期望值。探针保留独立 uv 包，仅把不依赖 xbird 的 HTTP 客户端接到进程内服务。网页从路由走到 fetch 和 DOM。Kit 用可控等待和请求确认事件覆盖状态机。先在改动模块旁说明各场景守的结果，再换覆盖，后删重复。三份 AGENTS.md 均由独立的指令维护工作负责。

### 数据变动

无迁移、线上读写或配置变更。仅用测试设备、虚构订阅、临时 SQLite 和现有样本。沿用 tests/conftest.py 的密钥隔离和每线程连接清理。固定旧时间的 X 样本按模块关闭 X 清理，显式固定影响场景的开关，保持禁用外网及计费。

### 接口变动

不改公开调用、依赖清单或锁文件。仅在确有必要时给 Kit 的 ReadReporter 增加内部可注入延时，保持 public init(api:debounce:) 和默认 2 秒行为，包括原有取消检查。ReaderSession、MessageListView、TimelineScreen、SettingsScreen、ReadStateDot 均不改。沿用 Kit 的 Swift 5 语言模式和现有测试框架。

### 风险与待定

- 两个频道可以各有编号相同的独立消息。condenser/sources/telegram.py:164,184 的聚合新内容数和按日数量仅按 COALESCE(grouped_id, id) 去重，普通消息不含频道维度。列表的 _group_into_units 会分别保留普通消息，unread_counts 按频道分组。先用不同时间、同一日、两个频道、同一普通消息编号验证这三个入口，避免混入游标同秒问题。
- ReadReporter.swift:40–74 中，第一批仍在发送时，第二批定时任务触发 flush 会因 isFlushing 提前返回。若第一批随后成功，未见重新安排第二批。另有 scheduleFlush 取消旧任务的路径，现有 StubAPI 的 try? sleep 会吞取消。先用主动 flushNow 开始第一批隔离取消因素，再单独检查定时触发的批次。不把这一推断当作已确认的线上故障，也不归因为历史上的刷新问题。
- 两项先在同一工作树的临时目录保存最小复现与实际结果。发现业务错误则保留原测试意图，记录到 kb/known-issues.md，反馈独立修复范围。不得用 skip、调大等待、断言错误值或者人为补一次刷新让失败变绿。受阻的替换保留原覆盖，其余继续。
- 探针的 xbird 是独立锁定的 Git 依赖。若远端没有已授权缓存，先做后端与其余验证，探针移到获分配时段的可用环境。不得把 xbird 引入根包或借用运行中的探针。

> 以上是用户确认过的决定，实现时要偏离先问用户；用户不在场就选最保守的做法继续，交付时第一条汇报。以下是实现细节，可以按实际调整，改的地方写一句原因。

### 现状与取舍

基线 14acd67。按 Git 跟踪的测试文件与源码声明静态盘点，未收集、未执行。参数展开、耗时、是否偶发须由实施时定向验证得出。

| 区域 | 文件 / 声明 | 实际经过的层与保留理由 |
|---|---:|---|
| tests/test_*.py | 41 / 981 | 30 份匹配 TestClient 或 _client 调用，抽查时间线确实走 FastAPI 生命周期和 SQLite。test_db_locking.py 刻意制造读写交错，test_purifier.py 守净化边界，test_forward_records.py 守已发送但写日志失败，这些独立失效模式保留。 |
| probe/tests | 3 / 67 | test_probe.py 跑真实 run_round、缓存、熔断和假客户端，test_xsource.py 守 xbird 序列化，test_scheduler.py 守错峰和单 worker。客户端真正发出的 HTTP 请求仍缺服务端对照。 |
| frontend/src | 45 / 333 | 31 份匹配 render 或 renderHook。App.test.tsx 的登录墙及等待态、SearchResults.test.tsx 的滚动不报已读、useScrollToRead.test.tsx 的观察器与退避分属不同效果。 |
| ios/CondenserKit | 32 / 350 | 按 @Test 统计。APIClientTests.markReadBody 检查请求编码，ReadReporterTests 检查入队与确认，两者互补。旧快照和设备协议不动。 |

根 pytest 只收 tests/，probe 有自己的 pytest，Web 由 frontend/vitest.config.ts 发现，Kit 由 SwiftPM 发现。仓库的 deploy.yml 只有镜像冒烟检查，不能依赖它补跑这些场景。不要引入需手动启动的第五套命令。历史升级、老快照、跨端词表及纯规则边界没有足够的替代证据，不凭年份、文件长度或相同名字删减。

### 逻辑变动与覆盖交接

#### 时间线

- tests/test_timeline_new_count.py 保留真实登录、取 head_cursor、入库、重算过滤、GET 请求。给小数据集增加本地断言助手，接受相同 after 和过滤条件，分别核对 /api/timeline/new 与 /api/timeline/new/count 的状态、后者仅有 count、二者数量和独立期望的条目 key。不要让两条路径同错也通过。
- tests/test_backend.py 的 test_timeline_head_cursor_polls_only_newer 交给 test_count_is_zero_at_head_and_grows_with_new_messages。在原有初始 0 与增长至 2 之间保留只新增 12 的阶段和精确结果，再加入 13，核对顺序 13、12 和旧项不回流。test_timeline_new_respects_unread_only 交给 test_count_respects_unread_only，保留未读锚点 11、已读 12 仅在全量出现、新到 13 是唯一新未读。两处均先验收后删除。
- 相册、按频道和信源过滤、无锚点跳过、401、422 各保留。test_multi_source.py 中已订阅但首屏空与新订阅没有锚点行为相反，两者都要守。不要把同数当作无限制性质，fetch_new 每源只多抓约 20 行，query_new_count 不限量。保留小 limit 的 HN 测试、RSS/X 各自的差分场景。另做上文同编号复现。

#### 探针与服务端

- 在 tests/test_x_following.py 现有同步场景内使用 probe.condenser_probe.client.ProbeClient，直接引用仓库内仅依赖 httpx 的模块。沿用 _client、_login、_subscribe、_users、_entry。登录后签发临时设备并清空 cookie。只在构建探针客户端时用测试 transport 转交原始请求给 TestClient，保留 base URL、方法、路径、请求头及 JSON，禁止重造正确的请求或模拟响应。关闭客户端，防止任何请求外连。若命名空间冲突仅在本例局部调整导入，避免全局修改收集配置。
- 合并 test_probe_config_asks_for_a_sync_when_the_list_has_never_been_synced 与 test_probe_config_stops_asking_once_the_list_is_fresh。保留 For You 单独订阅也会触发初次同步、推送 alice 后不再请求、时间戳老化 25 小时重新请求。用固定时间或直接改测试元数据，保留默认 24 小时判断。追加 Following 订阅，使用服务端实际返回的 channel_id 推送已关注与未关注作者各一条，查列表或库确认只收应收项。暂停后再次推送应从真实 404 转为 ServerError。保留禁用、空订阅、空列表保护和真实样本。
- probe/tests/test_probe.py 将 test_no_kind_filter_means_every_feed 并入 test_round_fetches_and_pushes_every_feed，覆盖 home、following、user 的顺序、各自 n、实际推送与成功结果。保留按 kind 子集及单 feed 失败隔离。test_the_round_asks_the_server_for_nothing_but_config_and_ingest 的 hasattr 只证明旧方法名消失。195940b 已移除服务端工作单，当前 run_round 只用 probe_config、按需 push_following 和 ingest。把无需同步时只问配置和提交正文的观察移到 test_a_new_article_is_pushed_with_its_body_merged_in，用仅支持此轮请求的边界替身记录操作，仍核对正文、普通推文、计数。去掉旧方法名断言并清理无用 import。
- 注意 FakeClient 的新条数总等于输入长度，真服务会去重和过滤。不要以它推断实际入库结果。真客户端覆盖传输与服务端效果，假客户端仅用于注入单轮失败等编排条件；仅比较两边都承诺的首次有效推送和失败可观察结果。不要复制服务端过滤算法。

#### Web 搜索

- frontend/src/pages/SearchView.test.tsx 保留 MemoryRouter、真实 SearchView、useSearch、api.search，替换 fetch 这个边界。setup 接受初始 URL。初始提示、中文连续输入只请求一次和清空回到提示合成一次操作。用可控时钟检查尾字提交前无请求、到 300ms 恰好一个请求，清空不发空查询。其余筛选从已提交的链接进入，避免反复真等 300ms。用例结束恢复时钟并清掉缓存。合并状态与排序切换和复位，检查 URL 与实际请求，默认排序在 URL 省略、请求仍可传 recent。
- frontend/src/hooks/useSearch.test.ts 的三组转换在接手后移除。保留菜单点选 Telegram 并校验 channel_id、无 feed，核对 X 的 foryou 与带查询串的 RSS 地址只传相应 feed，HN 整源及 front 子项都只传 source，All 与孤立 sub 均不附范围。以链接和请求的解码参数验证，不约束中间 null。若仍有独立数字转换调用方，先核实其需求再移除。
- 让真实请求返回 422 与 5xx，区分没有可搜文字、不显示 Retry 与可重试故障；点击 Retry 后通过成功空结果确认恢复。保留 SearchResults.test.tsx 的独立滚动场景及 fake IntersectionObserver。不要为本次改动引入浏览器 E2E、改生产文案或测试主题。

#### Kit 已读

- 在 ios/CondenserKit/Tests/CondenserKitTests/ReadReporterTests.swift 将 batchesWithinDebounce、optimisticAndIdempotent、unsyncedUntilConfirmed 合为一次跨源入队、重复入队、确认流程。保留发送前无请求、readKeys 和 unsyncedKeys 即时可见、每个 key 仅一次、确认后只清待同步。retryAfterFailure 与 unsyncedSurvivesFailure 合为一次，区分尝试和成功，推进到 5 倍退避前后核对次数、内容和待同步状态。flushNow 与 401 各保留独立路径。
- 在同目录 TimelineStoreTests.swift 的 StubAPI 中只替换 markReadDelay 一处用途，提供可控请求开始、成功、失败信号。其他使用者默认路径不变。必要时仅在 Sources/CondenserKit/ReadReporter.swift 增加前述内部注入点。通过事件确认任务已经登记再放行，等待可取消并能收尾，不用真实 sleep、碰运气的 yield 或无限循环。失败须有明确时限与诊断。laterEnqueueSurvivesBatchSuccess 要等首批实际发出才入队第二批，先验证第一批确认时第二批仍待同步、随后自动发出并确认。另做上文首批慢于第二批定时器的复现，不让测试偷偷替产品补发。

#### 其他等待

- Web 的 frontend/src/components/VibeReaderPrompt.test.tsx 三处 20ms 等待改用可控时间推进到真实 Toaster 渲染。保留重连、拒绝后重挂、已开启三种分支，并用首次提示作为阳性对照，不能推进到 15 秒自动消失。tests/test_cleanup.py 的轮询用于等待外部线程完成，与业务退避不同，留在原位。

### 实施步骤

- [x] 复用 test/integration-first 工作树。先核对本地配置、隔离、对应测试规范与上述旧用例引用。记录受影响用例基准、两项最小复现、每项旧断言的接手点。没有对应接手点就保留。
- [x] 逐区先使新场景能独立验出预期结果再删旧例。每一处替换都在本区验证，记录实际收集数、耗时和偏差。验证优先 yrel.ts 独立目录，按组串行。本机只用获分配的串行时段。
- [x] 核对差异只含计划、必要的问题记录、上列测试及确有必要的内部延时注入。将本文勾选和测试一起提交一次。保留外部状态，禁止 push、部署、启动探针或发消息。

### 测试与验证

以下命令限定范围。先选旧名做基线，删改后改用仍存在的选择器，证明新场景被实际发现。每次只跑一组，冷启动依赖耗时另记。按仓库相对路径保存临时证据至 tmp/2026-12-27-condenser-tests/。只在工作树改坏一处并立刻还原自己的改动，报告红灯对应的断言，再跑改回后的关联项。

| 对应验收 | 定向运行 | 证明能发现什么 |
|---|---|---|
| 1 | 根目录 `uv run --extra dev pytest tests/test_timeline_new_count.py tests/test_backend.py tests/test_multi_source.py -k 'test_count_ or timeline_new or head_cursor_polls or timeline_days'` | 临时忽略计数端 unread_only，或将相册按行计，应失败。不要误选已删除节点。 |
| 2 | 根目录 `uv run --extra dev pytest tests/test_x_following.py -k 'probe_config or probe_client or fresh_ad'`，另在 probe 下 `uv run --extra dev pytest tests/test_probe.py -k 'round_fetches or no_kind_filter or scoped_round or new_article_is_pushed or round_asks or ingest_failure'` | 临时错写客户端 ingest 字段，真实服务拒收应变红。删掉 following 分支也应被轮次测试发现。 |
| 3 | frontend 下 `pnpm exec vitest run --maxWorkers=1 src/pages/SearchView.test.tsx src/components/search/SearchResults.test.tsx src/components/VibeReaderPrompt.test.tsx`，基线另含 src/hooks/useSearch.test.ts | 临时漏传 RSS feed、让 422 出现 Retry 或忘记不再提示的选择，应失败。 |
| 4 | ios/CondenserKit 下 `swift test --jobs 2 --filter 'ReadReporterTests|TimelineStoreTests|APIClientTests.markReadBody'` | 临时把按批次清除改成全清，或跳过失败回队，应失败。保留重试和在途场景的事件顺序。 |
| 5 | 对每个删除项核对新场景、拒绝无接手证据的删除。检查工作树与暂存差异、未改动的高风险测试及文档引用 | 报告实际变化和两处疑点结果，不能用总行数代替证据。 |
