---
created: 2026-11-15
updated: 2026-12-30
tags:
  - ios
  - mac-catalyst
  - simulator
  - walkthrough
---

# iOS / Mac Catalyst 走查手册

怎么把 app 带到某个界面、在上面操作并截图，以及走查时踩过的坑。2026-11-15 从
`ios/AGENTS.md` 拆出，命令与工程约定仍在那边，功能设计在 `kb/docs/ios.md`。
模拟器使用最新运行时上已有的 iPhone 17。以下命令从仓库根目录运行。

## 隔离样本与定向验证

用独立 bundle 和构建目录，避免覆盖日常应用。先检查 `xcrun simctl list devices available`，将下方 `SIM_ID` 设为该设备 UDID，`WORK` 设为本次任务临时目录的绝对路径。

```bash
uv run --no-project python ios/scripts/test_debug_samples.py
uv run --no-project python ios/scripts/debug_samples.py
```

等服务打印 `READY http://127.0.0.1:18792`，在另一终端执行以下命令。已开机时跳过 boot。

```bash
make -C ios build XCODEBUILD="xcodebuild -project Condenser.xcodeproj -scheme Condenser -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' -derivedDataPath '$WORK/DerivedData' PRODUCT_BUNDLE_IDENTIFIER=com.reorx.condenser.samples"
xcrun simctl boot "$SIM_ID"
xcrun simctl install "$SIM_ID" "$WORK/DerivedData/Build/Products/Debug-iphonesimulator/Condenser.app"
SIMCTL_CHILD_CONDENSER_DEBUG_SERVER=http://127.0.0.1:18792 \
SIMCTL_CHILD_CONDENSER_DEBUG_TOKEN=samples \
SIMCTL_CHILD_CONDENSER_DEBUG_ROUTE=tab/saved \
  xcrun simctl launch --terminate-running-process --console "$SIM_ID" com.reorx.condenser.samples
```

- 样本只监听回环，300 条内容，写入只留在进程内，拒绝转发。可用 `--offline` 配合全新隔离容器测首次离线。样本仅提供占位图片，没有可拖动的 MP4。不要把样本错误页当作播放成功。
- 从 `tab/timeline` 或 `tab/saved` 点进详情验证回写。直跳详情有空操作回调，只适合看布局。点空星再去星，核对有笔记的行仍在。直接转发和保存并转发都停在确认页。关闭详情后检查位置。
- 换语言看界面：在 launch 命令末尾加 `-AppleLanguages "(en-US)" -AppleLocale en_US`，中文用 `zh-Hans-CN` 和 `zh_CN`，只影响这一次启动。界面上出现 `settings.title` 这样的键名，说明当前语言没有资源。
- 停止服务用 Ctrl+C。卸载本次安装的 `xcrun simctl uninstall "$SIM_ID" com.reorx.condenser.samples`，确认无其他会话占用后执行 `mac-dev-cleanup --only sim`。截图放本任务临时目录的 screenshots 子目录。
- 按修改选一组串行运行。播放服务端用 `uv run pytest tests/test_playback.py tests/test_playback_telegram.py`，客户端用 `make -C ios test FILTER='MediaTargetTests|PlaybackTests'`，阅读更新用 `make -C ios test FILTER='ReadingListTests|RecordSyncTests'`，图片与隔离用 `make -C ios test FILTER='ImageLoadingTests|SessionIsolationTests'`。

### 用 agent-device 操作

点按、输入、滚动和断言都用它，先读 `~/.claude/docs/IOS_SIMULATOR_TESTING.md`。它的 `open` 传不了环境变量，所以先照上面用 `simctl launch` 启动（去掉会占住终端的 `--console`），再接上去：

```bash
agent-device open com.reorx.condenser.samples --platform ios --device "iPhone 17"   # 不加 --relaunch，环境变量才留得住
agent-device press 'id="feed.save"' --settle
agent-device is exists 'id="feed.save" value="已收藏"'
agent-device close
```

- 换路由要重新 `simctl launch`，然后再 `open` 一次。`close` 会退出样本 app，之后也要从 `simctl launch` 开始。
- 底栏的「收藏」和卡片上的星同名。点星用 `id="feed.save"`，切标签用 `role=tab label="收藏"`。
- 笔记编辑页叠在详情抽屉上，`get text` 会读到下面那层的正文而不报错。读笔记用 `agent-device get attrs 'role=text-view'` 看 `value`。
- 「退出登录？」这类弹窗用 `press 'role=button label="取消"'` 关，`alert dismiss` 不认中文按钮。
- 订阅页搜索时键盘挡住底栏，先点搜索框旁的「取消」再切标签。

## 直连本地后端（跳过授权）

验证真实数据的界面时不必走交互式授权：

1. 起本地后端。dev DB 在 `tmp/condenser.db`，有真实消息数据：
   `CONDENSER_DB_PATH=tmp/condenser.db uv run uvicorn condenser.app:create_app --factory --port 8792`
2. 使用该本地实例的专用调试设备凭据，勿将真实 token 写入文档、日志或截图。
3. 沿用上面启动命令，替换服务器与调试凭据。DEBUG 注入不写 Keychain，每次启动独立会话，不适合验证正常登录的跨启动恢复。

Info.plist 已配 `NSAllowsLocalNetworking`，`http://localhost` 放行。
截图：`xcrun simctl io booted screenshot <path>.png`。

Mac 上直接跑二进制（`open` 不传环境变量），变量名不带 `SIMCTL_CHILD_` 前缀：

```bash
CONDENSER_DEBUG_SERVER=… CONDENSER_DEBUG_TOKEN=… CONDENSER_DEBUG_ROUTE=… \
  .build/DerivedData/Build/Products/Debug-maccatalyst/Condenser.app/Contents/MacOS/Condenser
```

## Debug 环境变量

全部仅 DEBUG 构建生效。模拟器上加 `SIMCTL_CHILD_` 前缀。

| 变量 | 作用 |
|---|---|
| `CONDENSER_DEBUG_SERVER` + `CONDENSER_DEBUG_TOKEN` | 直连指定后端，跳过授权 |
| `CONDENSER_DEBUG_ROUTE=<route>` | 启动后导航到指定界面，路由表见下 |
| `CONDENSER_DEBUG_SHARE=1` | 配合 `detail/…` 路由，抽屉一出现就自动按「分享图片」。产物在 app 容器的 `tmp/`（`xcrun simctl get_app_container booted com.reorx.condenser data`） |
| `CONDENSER_DEBUG_FOCUS_GAP=<秒>` | 缩短 Mac 窗口 focus 检查新内容的间隔（缺省 10 分钟） |
| `CONDENSER_DEBUG_LOGIN=1` | 只在内存里展示登录页，不清 Keychain |

## Debug 路由表

实现在 `MainView.handleDebugURL`。想直接到某个界面、省去前几步点按时，用启动环境变量导航：

```bash
SIMCTL_CHILD_CONDENSER_DEBUG_ROUTE=<route> xcrun simctl launch "iPhone 17" com.reorx.condenser
```

切换启动参数需重新启动。路由只等待自己需要的数据，不轮询聚合流。标准输出 `DEBUG detail ready` 表示找到条目，`DEBUG detail unavailable` 表示未找到，`DEBUG route finished` 表示路由处理完毕，`DEBUG route cancelled` 表示已取消。截图还需确认目标控件和正文已出现。

| route | 效果 |
|---|---|
| `tab/{timeline\|subs\|saved}` | 切 tab。`channels` 是订阅 tab 的旧别名 |
| `tab/subs/<source>` | 进订阅 tab 并滚到该信源分组。订阅列表已经长到一屏放不下 |
| `settings` | 切设置 tab |
| `channel/<id>` | push 单频道 timeline |
| `hn` | push HN feed timeline |
| `x[/<feed>]` | push 某个 X feed，缺省第一条 X 订阅 |
| `rss[/<第几个订阅>]` | push 某个 RSS feed。**用下标不是 key**：这个源的 feed key 是整个 URL，塞不进路径段 |
| `detail/<cid>/<mid>` | Telegram 详情，先找当前列表，再查该频道前 30 条 |
| `viewer/<cid>/<mid>` | 按同一规则找 Telegram 消息并打开图片 |
| `detail/x/<feed>[/<tweet id>]` | 弹推文详情，单独走一次网络查，条目不必在聚合流里。省略 id 时挑该 feed 第一条有判定的，判定证据是这个界面最值得看的部分 |
| `detail/hn[/<story id>]` | 弹 story 详情。省略 id 时挑第一条 self-post，自文正文和预览卡是这个界面最值得看的部分 |
| `detail/rss[/<条目 id>]` | 弹条目详情，单独查并且**翻页**（最多 8 页）：归档按时间倒序，值得看的怪例（中文长文、缺字段的）都排在两百多位。省略 id 时挑第一条有正文的 |
| `forward/<item key>[/<comment>]` | 直接弹转发 dialog，只用 key，条目不必在首页内。例：`forward/tg:-1001:123`、`forward/hn:44123`、`forward/x:2080…` |

- Mac 上 `detail/…` 一律进右侧详情栏，不弹 sheet。
- ⚠️ `forward/…` 带第 3 段时，目标加载就绪便会自动提交，连 `-` 也会发。真实后端会向频道发布，走查勿用该形式。
- 也支持 `xcrun simctl openurl booted "condenser://debug/<route>"`，但系统会弹
  "Open in Condenser?" 确认框，而且这个框跨 app 重启存活，误触发后用
  `agent-device alert dismiss` 关掉。无人值守走查一律用环境变量形式。

## 模拟器走查的坑

- 不要用 cliclick 点模拟器窗口：要抢前台，坐标还会偏约 60pt。用 `agent-device`，见上面「用 agent-device 操作」。
- X 深链（`twitter://`）有没有真的落进 X app 只能在装了 X 的真机上验（`make device`）。
  模拟器没有 X app，走的永远是回落分支。
- 改变 `some View` 底层类型后先在 ios 目录执行 `make clean-app` 再重新构建，隔离构建须传同一个 `DERIVED_DATA="$WORK/DerivedData"`。清理范围见 `ios/AGENTS.md`。

## Mac Catalyst 走查

先读 `~/.claude/docs/DESKTOP_APP_TESTING.md`。这个 app 自己踩过的：

1. 退出用 `osascript -e 'tell application id "com.reorx.condenser" to quit'`，**不要 pkill**。
   SIGTERM 被记成异常退出，下次启动先弹模态的「quit unexpectedly」把窗口挡住。
   `make run-mac` 已经这样做。
2. 别留第二份 DerivedData 里的 Condenser.app。`tell application id … to activate` 会被
   LaunchServices 解析到旧那份并把它启动起来，跑的是老代码。
3. 截图前先把窗口拉到前台。`screencapture -R` 截的是屏幕区域，被终端盖住截到的就是终端。
4. `tell app to activate` 不一定抢得到前台（Sequoia 起限制），要
   `tell application "System Events" to set frontmost of process "Condenser" to true`。
5. 自己 post 的 CGEvent 点击点不动 SwiftUI 工具栏按钮（列表行、普通按钮都能点），
   `tell application "System Events" to click at {x, y}` 才行。
6. 开着详情抽屉的实例 AppleScript quit 会报「User canceled」，而且**同 bundle 的第二个实例
   起不来**，看起来像新构建没生效。先 `key code 53`（Esc）关抽屉再 quit。
7. quit 和 ⌘Q 都没反应时先看 `%cpu`。吃满一个核多半是布局死循环（详情栏宽度的坑，见
   `kb/docs/ios.md`「Mac Catalyst」的「工程细节」），只能 `kill -9`。
8. Mac 版是沙盒 app，`defaults write` 要写进
   `~/Library/Containers/com.reorx.condenser/Data/Library/Preferences/` 里的 plist，写到
   外面开关不生效（Purifier 开关 `condenser.purifier`、侧栏 `condenser.mac.sidebarHidden`）。
9. 换签名后首次启动 macOS 会问「differs from previously opened versions」，点 Open Anyway 一次。
10. 不抢前台截图：在后台直接跑样本二进制，进程在跑但迟迟没有窗口，再启动一个实例，前一个的窗口才出来。
    按窗口编号截（`screencapture -l<id>`，编号从 `CGWindowListCopyWindowInfo` 按 pid 查），被盖住也能截全。
    `settings` 路由不稳定，多数时候不出窗口。截完用 `kill -9 <pid>` 结束自己启动的样本（2026-12-31）。
11. 给样本包重新签名后要用 `ditto` 复制到新路径再启动，在原处改签会因 Launch Constraint Violation 崩溃。

截图脚本的旧例子在 `tmp/2026-09-04-mac-catalyst/`（`tmp/` 不入库，可能已归档）。

## 商店截图的造法

不碰生产数据、不需要任何账号，因为临时后端**只开 HN 源**就能填满界面（公开数据，
一分钟内 200+ 条，含 hckrnews 历史回填）：

1. 临时后端指向全新 DB：`CONDENSER_DB_PATH=tmp/<date>-appstore-shots/condenser.db uv run
   uvicorn condenser.app:create_app --factory --port 8793`。
2. 往 `devices` 表插调试 token 的 sha256，再
   `POST /api/sources/hn/subscriptions {"channel_id":"front"}`。订阅即 kick 一轮采样。
3. 6.9" 模拟器（iPhone 17 Pro Max）。本机默认没有，先
   `xcrun simctl create "iPhone 17 Pro Max" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max`，
   闲置 7 天后 `mac-dev-cleanup` 会自动删掉。装 Debug 构建，盖状态栏，用
   `SIMCTL_CHILD_CONDENSER_DEBUG_ROUTE` 逐屏截图，`simctl ui <udid> appearance dark` 出深色版。
4. `asc screenshots sizes` 说 iPhone 只有 **`APP_IPHONE_65`**（1284×2778）必填。6.9" 出图是
   1320×2868，`sips -z 2789 1284` 等比放大后 `sips -c 2778 1284` 居中裁。上传用
   `--version-localization <版本本地化资源 id>`（**不是** `en-US`，id 在私密 KB）。

状态栏要把信号一起盖掉，只给时间和电量的话信号是「....」，几张图对不上：

```bash
xcrun simctl status_bar <udid> override --time 9:41 --batteryState charged --batteryLevel 100 \
  --cellularMode active --cellularBars 4 --dataNetwork wifi --wifiMode active --wifiBars 3
```

⚠️ **设置页要单独拍**，别用上面这条临时后端的流水线：它第一行就是服务器地址，截出来印着
`http://localhost:8793`。让模拟器直连 **demo server**，截出来的地址就是审核员会看到的那个
域名。token 不必碰数据库，用公开 API 现铸现销：`POST /api/auth/login`（密码走 envops，
别落盘）拿 cookie → `POST /api/auth/device` 拿 token → 用 `CONDENSER_DEBUG_SERVER` /
`_TOKEN` / `_ROUTE=settings` 启动 → 截图 → `DELETE /api/auth/devices/{id}`。

2026-08-16 的定稿是四张：浅色时间线、深色时间线、收藏页、设置页。设置页截图里有一处
已知但没修的东西，重拍前先看一眼是不是已经解决：半透明 tab 栏下面会透出「设备」区的红色删除按钮残影（iOS 原生
半透明栏的正常表现，不是渲染 bug，但静态图里看着像）。
