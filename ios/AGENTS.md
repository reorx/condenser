# Condenser iOS

SwiftUI 阅读端（iOS 18+ 和 Mac Catalyst），Telegram / HN / X / RSS 各有卡片和详情。
订阅、过滤、摘要配置在服务端。改功能前查 [已知问题](../kb/known-issues.md) 的 iOS / Catalyst 条目，
读 [iOS 设计与历史](../kb/docs/ios.md) 对应小节。

## 技术栈与分层

- Swift 5 语言模式，不开 Swift 6 strict concurrency。`Condenser/` 放 UI 和系统胶水（`App/`、`UI/`、`Services/`）。
  本地 SPM 包 `CondenserKit/` 放 APIClient、Models、Store、状态机及全部单测，支持宿主 macOS，
  **禁止依赖 UIKit**。
- 在 `CondenserKit/Tests/CondenserKitTests/` 用 Swift Testing。新功能按 BDD 先写行为，
  修 bug 按 TDD 先复现。网络用 `MockURLProtocol`，时序用可控延时和事件（见
  [ReadReporterTests](CondenserKit/Tests/CondenserKitTests/ReadReporterTests.swift)），不用真实 sleep。

## 工程约定

用 [Makefile](Makefile) 和 CLI（Xcode、xcodegen、xcbeautify）构建、测试、运行，禁用 Xcode GUI。
工程定义以 [project.yml](project.yml) 为准，禁止手改生成的 `Condenser.xcodeproj`（gitignore）和
`Condenser/Info.plist`。新源文件放 `Condenser/`。改源文件清单、target、plist、URL scheme、
工程包依赖或版本号（`MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`）后 `make gen`，
`make build` 已包含。第三方依赖声明在 `CondenserKit/Package.swift`。

- `TARGETED_DEVICE_FAMILY` 基础值保持 `"1"`（iPhone only，加 2 要交 iPad 截图），
  `"2,6"` 仅限 `[sdk=macosx*]`。
- 新增权限在 project.yml 补 usage description，下次提审可见。新增文件时间戳、磁盘容量、
  系统启动时间等 required-reason API 时同步补 `Condenser/PrivacyInfo.xcprivacy`（现仅 UserDefaults）。
- 界面文字先在 `Localizable.xcstrings`（app 或 Kit 各一份）加键，代码用生成的符号
  （`login.server` → `Text(.loginServer)`），中英文都写，一句话整句入库，不拼接。`TextField`、`LabeledContent`、`Tab`
  用 `label` 闭包传文字。有意不翻译的用 `Text(verbatim:)`。还没定稿的文案 state 填 `needs_review`。
  改完在仓库根目录跑 `uv run scripts/i18n_check.py --surface ios --langs zh,en`。
  界面跟随哪种语言、怎样换，见 [界面文字与语言](../kb/docs/ios.md#界面文字与语言2026-12-30)。
- App Icon 与 PWA 同设计。从主检出的 `ios/` 看，改图先改 `../tmp/make_pwa_icons.py`，
  再同步 `../tmp/make_ios_appicon.py`。

## 命令

从 `ios/` 执行。**选测**用 `cd CondenserKit && swift test --filter <测试名>`。

```bash
make gen         # xcodegen 重新生成工程
make build       # Debug，generic 模拟器，无需签名
make run         # boot、安装、启动已有构建，SIM 默认 iPhone 17（本机只保留此台）
make dev         # build + run
make test FILTER='MediaTargetTests|PlaybackTests'  # Kit 宿主机定向测试，无 FILTER 会跑全包
make build-mac   # Mac Catalyst Debug，团队签名
make run-mac     # 优雅退出旧实例，启动已构建的 Mac app
make dev-mac     # build-mac + run-mac
make device      # 真机构建安装，见下
make archive     # 仅 iOS Release 归档和导出 ipa，Mac 无商店发布链路
make clean-app   # 仅清 App 中间文件和产品，保留 Kit、包缓存和生成工程
make clean       # 清 DerivedData、Kit .build 和生成工程
```

- 产物在 `.build/DerivedData/Build/Products/Debug-{iphonesimulator,iphoneos,maccatalyst}/`。
  真机和 Mac 只用 xcodebuild 参数覆盖签名。唯一凭据源为 `~/Sync/apple-developer/secrets.env`
  的 `APPLE_TEAM_ID`（读同目录 AGENTS.md，文件只用 envops）。钥匙串残留旧免费 Team 证书，不能取首个匹配。
- **改动 `some View` 底层类型后走查前先 `make clean-app && make build`**（如套 `ViewThatFits`）。
  增量构建可能漏编调用方，按旧类型取值会在调用处单帧 `EXC_BAD_ACCESS`。
- 构建异常依次查环境再查代码。先 `make clean && make build`，看 `xcrun simctl list runtimes`
  是否为空，清理 `CondenserKit/.build` 和 DerivedData 的 SourcePackages，
  再用 `pgrep -l xcodebuild` 查僵尸进程。

## 走查

### CLI 驱动的界面走查

优先用独立 bundle 和 `scripts/debug_samples.py` 的回环样本，启动与清理见[走查手册](../kb/docs/ios-walkthrough.md)。
仅 DEBUG 支持环境变量直跳。测试写操作要从列表点入，直跳详情有空回调。
点按、输入、滚动和断言用 `agent-device`，先读 `~/.claude/docs/IOS_SIMULATOR_TESTING.md`，
样本版的接法见走查手册「用 agent-device 操作」。**不要再写临时的 XCUITest 工程**。
要被点到的新控件加 `accessibilityIdentifier`（现有 `feed.save`），否则只能按文字找，容易重名。

路由含 `tab/…`、`settings`、`channel/<id>`、`hn`、`x[/<feed>]`、`rss[/<下标>]`、
`detail/…`、`viewer/…`、`forward/…`。**`forward/<key>/<comment>` 在目标就绪后自动提交，接真实后端会向频道发布**。
Mac 用 AppleScript quit 或 `make run-mac` 退出，禁止 pkill，否则下次启动被异常退出弹框挡住。

## 数据契约

- Models 逐字段对照 [Web types](../frontend/src/lib/types.ts)，snake_case → `CodingKeys`。
  UTC 日期兼容带时区和无时区。服务端先升级，已发 build 仍按旧形状解码，**只加可选字段，保留旧字段形状**。
  `XVerdict`、`ItemFeedback`、`ItemFeedbackReason` 等枚举用 `other` 兜底，判定通道用开放字典，
  遇到新值降级渲染，避免整页解码失败。
- `TimelineItem` 包含 `source`、`key`、`datetime`、`is_read`、`is_saved`、信源载荷
  （`telegram?` / `hn?` / `x?` / `rss?`）和平级 `feedback`、`feedback_reason`、`note`、`annotations`。
  已读、收藏、转发、标注均传 item key（`tg:{cid}:{mid}` / `hn:{sid}` / `x:{id}` / `rss:{id}`）。
  订阅取 `GET /api/sources`。
- `SnapshotCache` 载荷变化会让旧快照画错时升 `contractVersion`（当前目录
  `condenser-snapshots-v3`），旧版按 miss。改踩的理由前读 [X 反馈](../kb/docs/x-feedback.md)，
  测试与 db.py、lib/sources.ts 对齐。同一登录下各列表共用 `ReaderSession.recordSync`，按 key 同步详情。
  反馈和理由通过 `RecordSync` 一次写整条标签。退出及本站 401 后不可复用原会话请求或缓存。

## 阅读界面

- 用 `.readingFont(.subheadline[, weight:])`。Mac 无 Dynamic Type，`.font(.caption)`
  在 iPhone 看似正常，Mac 偏小且不随字号滑块变化。
- 外链统一走 `UI/ExternalLink.swift` 的 `openExternalURL`。列表和详情挂 `.externalLinks(safari:)`，
  sheet 按钮直接调用函数，避免 `@Environment(\.openURL)` 读到外层值使 Safari 弹在背后。
  Purifier 改写成功就跳过 X 深链，明确进 X app 的按钮传 `purify: false`。同步改 Kit
  `isPurifierExcluded(host:path:)`、后端 `purifier.rewrite_url` 和 `purifier_x.parse_status_url`。
  禁止直连 X，推文图片走 `/api/preview/image`，头像走 `/api/x/avatar/{handle}`。附件走 `MediaTarget`，
  点播才向 `/api/playback` 发鉴权请求。主帖和引用分别保留原始序号。
- 列表用 `.detailPresentation(item:)`，详情复用 `ReadingDetail` 的固定栏和
  `detailSheetPresentation(blocked:)`，选字和子层展示时阻止边缘退出
  （iPhone detent、左缘右滑关闭、Mac 分栏）。首个 store 命中快照就不再拉列表（`preferSnapshot`），
  只经 `NewContentChecker` 问条数，点列表上方的蓝色胶囊才回顶刷新，禁止加轮询或自动刷新。
- RSS 用完整 feed URL 作 key。列表只给 `content_excerpt`，卡片无图，详情按需 `rssEntry(id:)`，
  全文块只算一次存 `@State`，别在 `body` 重算。`rssPlainText` 与 `hnPlainText` 三条规则相反。
  RSS 和 X 长文共用 `articleBlocks`，复用 RSS 管线及私用占位 U+E000 / U+E001。
- X 标注以 `xDisplayedText` 为准，t.co 替换与 `linkifiedNS` 一起改。标注 `block` 只数文本块，
  图不占号。RSS 摘录回落禁高亮，引用推卡和 AI 摘要不接标注。
- 分享图内容由 Kit `ShareCard` 和测试决定。另画纯 SwiftUI 卡片，别截抽屉（`ImageRenderer`
  无法渲染 UIKit 桥接视图）。先量后画，位图高度超过 8192px 会静默全黑。

## Mac Catalyst

- 用 `UI/Platform.swift` 编译期 `Platform.isMac`，不用 `userInterfaceIdiom`。
  每个 tab 内容及 DEBUG sheet 单独挂 `.environment(reader)`，否则 `.sidebarAdaptable`
  切 tab 丢失外层 Observable 直接崩溃。
- 右侧详情栏用 `.id(item.id)` 隔离上一条 `@State`，用 `\.detailColumnDismiss` 关闭
  （`@Environment(\.dismiss)` 无效）。量容器加 `.frame(maxWidth: .infinity)` 后的宽度，
  量 HStack 自身会布局死循环、占满 CPU 且无法退出。
- 保持默认团队签名。ad-hoc 缺 keychain-access-groups，token 写 Keychain 静默失败（-34018），
  重启回登录页。`MAC_SIGN=adhoc` 目前也过不了 provisioning 检查，见已知问题。
- 侧栏开关用 ⌥⌘S，UIKit 占用 ⌃⌘S，重复注册会崩。

## 真机部署

先用付费 Apple ID 登录 Xcode，USB 连接并信任 Mac，开启开发者模式，首装后在手机上信任证书。
`make device` 先生成工程，再由 [device.sh](scripts/device.sh) 选已配对真机（多台优先唯一已连接
tunnel，否则传 `DEVICE="<名称或UDID>"`，签名可用 `TEAM_ID` 覆盖），构建后由 devicectl 安装并尝试启动。

- USB 连机跑一次可通过 `-allowProvisioningDeviceRegistration` 注册设备并以
  `-allowProvisioningUpdates` 自动生成 profile。Team 无设备时 `make archive` 也可能报
  “Your team has no devices”。构建报 “Unable to find a destination” 时插 USB，或解锁手机并接入同一局域网。
- application-identifier mismatch 表示旧 app 属别的 Team。删旧重装会丢 Keychain device token，
  需重走 `/authorize` 配对。

## App Store 发布

尚未上架，走 TestFlight。**任何发布操作前先读**私密 `~/Code/kb.private/condenser/kb/docs/ios-app-store-release.md`
（审核、build 状态、ASC 资源 id 和 asc 注意事项），待办在私密 KB 的 `next-up.md`。
提审前另读私密 KB 的 `docs/demo-server.md` 并重跑 checklist。**不可逆的 `asc review submit --confirm` 只由人执行。**

- `make archive` 经 `exportArchive` 导出 `.build/DerivedData/export/Condenser.ipa`，
  Xcode 云签名按需补发分发证书与 profile。asc CLI 用钥匙串默认 Admin profile（`asc auth status`）。
  上传用 `asc builds upload --app <app id> --ipa <ipa> --wait`。
- 内部测试只限 ASC 用户，processing 到 VALID 即可安装，无需审核，90 天过期。
  要在真机验收提交的同一份二进制只能用 TestFlight，商店 ipa 无设备清单，`make device` 装不上。

### TestFlight

在仓库根目录读取本次的测试说明并分发。

```bash
asc publish testflight --app <app id> --build <build id> --group <group id> \
  --locale en-US --notify --test-notes "$(cat tmp/<date>-…/test_notes.txt)"
```

用 `asc testflight distribution view --build-id <id>` 确认 Internal State 为 `IN_BETA_TESTING`，
`asc builds test-notes list --build-id <id>` 读回笔记。组开 Auto Notify 时 Apple 发信，
`Notified: false` 正常。What to Test 用文字描述控件，白名单外的 ✕、↑ 等会报
`Text for whatsNew contains invalid characters`。
