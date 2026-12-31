# Known Issues

> 当前 app 已知、待后续处理的问题：缺陷、简化实现、未验收项、待建流程。只反映最新状态——解决了就删掉条目，经过记到 `kb/sessions/`。

## App：提示有新内容，刷新转圈结束后仍显示旧条目，原因待定位

- 记录：2026-10-10（用户报告；巡检记录见私密 KB `../kb.private/condenser/kb/sessions/2026-10-10-production-health.md`）
- 用户确认刷新后仍是旧条目。源站和公网时间线均能返回最新内容，当前 Kit 模型可以解码；后续日志出现时间线 200 与已读上报，但尚未得到用户确认是否恢复，也未确认发生问题的客户端平台。
- 处理方向：先核对客户端平台和版本，复现时关联实际请求、解码错误与刷新后的显示状态。URLSession 重复请求检查没有复现旧响应，不能据此认定缓存为根因。

## X 判定：分类器未经前瞻验证，负向判定全关，C / D / A 只在影子模式

- 记录：2026-07-28（`kb/plans/2026-07-27-x-verdict-style-channels.md` §9、§10.5；`kb/docs/x-verdict.md`）
- 生产只有通道 B 投票（`CONDENSER_VERDICT_CHANNELS=b`），`condenser_verdict_negative_enabled=false`；影子通道 `c,d,a` 只打分归档、不出徽标。2026-07-28 的前瞻样本里 B 的正向徽标 0/2。回测在 60–100 条标注上的数字有选择偏差，不能当证据。
- 通道 C 实际只是 `promo_cta` 检测器：其余 flag 只有 1–3 次观测，正向从没出过手，读者说的「AI 腔」和抽取器的 `ai_slop` 只对齐 1/3。
- 处理方向：标注攒够后跑前瞻回放，按 §9 逐个通道准入负向（见 `kb/next-up.md`）。

## 存储：HN 归档、`link_previews`、被隐藏的 X / RSS 条目只增不删

- 记录：2026-08-07（X 每日清理上线时；`kb/sessions/2026-08-07-x-archive-daily-cleanup.md`）
- `cleanup.py` 只有 X 和 RSS 两条保留规则。HN 约 130 条/天；`link_previews` 只在读的时候判 TTL，行本身从来不删；隐藏条目按用户决定豁免清理，所以一直累积。
- 处理方向：给 HN / `link_previews` 各加一个规则对象，清理循环不用动。

## Telegram：正文的格式标记原样显示（`**`、`__`、`[文字](链接)`）

- 记录：2026-10-21（给 demo 灌 Telegram 快照时在 web 上看到；`scripts/demo_tg_snapshot.py` 的 `message_text`）
- telememo 存的是 Telethon 的 `message.text`，也就是 markdown 形式；web 的 `lib/linkify.tsx` 和 iOS 的 `SelectableTextView`（`linkifiedNS`）只做纯文本加 URL 识别，不解析标记。生产库当天实测 4940 条里有 354 条含 `**`、519 条含 `](http`，这些帖子两端都显示星号和方括号，文字链接的目标也成了一串可见的 markdown。
- 处理方向：两端渲染 Telethon markdown 的子集（粗体、斜体、代码、文字链接），或入库改存纯文本加实体。后者改的是已发 iOS build 也在解码的字段，要按「旁边加字段」的规矩兼容。demo 的快照为此存纯文本，修好后可以改回。

## Telegram：退订时不能连带删除消息；回填批次之间不主动 sleep

- 记录：2026-06-09（`kb/sessions/2026-06-09-backend-remaining-work.md`）
- `DELETE /api/subscriptions/{id}` 只有「保留消息」一种行为，spec Q4 的 `?purge=1` 没做。
- 回填已经分批，也有 FloodWait 退避，但批次之间不 sleep，回填大频道更容易撞限流。

## Telegram：已退出的私有频道，重启后解析不了

- 记录：2026-06-24
- 没有用户名的频道靠 `TgManager._warm_entity_cache` 在启动时遍历 dialogs，重新登记 access_hash。已经不在 dialogs 里的 peer（退出了但本地还有消息的私有频道）重启后 `get_entity(int)` 会失败，媒体和头像代理也跟着失败。
- 处理方向：自己持久化 access_hash / `InputPeerChannel`。

## HN：同一轮放行的条目共用 `qualified_at`，一批里的名次显示乱序

- 记录：2026-08-14（`kb/plans/2026-08-14-hn-story-admission.md` §5.4i）
- 同一轮盖章的条目按 id 打破平局（`pack_pos` 的约定），所以一批里的名次数字不按顺序排。这是有意接受的外观代价，不是 bug。

## X 长文：渲染和覆盖还有五处缺口

- 记录：2026-09-16（`kb/plans/2026-09-16-x-article-full-content.md` §9）
- 表格被 xbird 拆成几行 `| a | b |`，中间隔着空行，GFM 解析不出来。这是 xbird 侧的问题，合并相邻的 MARKDOWN block 就能修。
- 有 article 时拿不到推文自己那句话，因为 xbird 的 `extract_tweet_text` 会短路。
- `inlineStyleRanges` 被忽略，粗体、斜体和行内代码都丢了。
- 引用一篇长文时，quote 卡片看不出它是长文：`sources/x.py` 的联表投影里没有 `q_article`。
- 内联抓取在 2026-09-20 上线，之前被 probe 见过的长文只有预览。服务端不能直连 X，只能靠 `condenser-probe run --no-cache` 补当时窗口里的那些。

## Mac Catalyst：从笔记转发曾崩溃，原路径仍待复验

- 2026-11-05 在 Timeline 打开 TG 或 X →「评论」输入保存 → 重开 → 转发，两次诊断均为缺少 ReaderSession，应用在确认页前退出。
- 2026-12-27 的隔离构建从收藏打开 X，保存、重开「我的笔记」后可进入确认页。Mac 自动输入未同步，用了手机写入的笔记。仍要在 Mac 从主时间线对 TG 和 X 分别手输保存、重开、点「保存并转发」，核对预填并停在确认页。

## iOS：X 和 Telegram 内播仍待真实片源和真机验收

- 2026-12-27（[阅读体验方案](plans/2026-12-27-ios-experience/index.md)）。服务端已用受控数据验证分段读取和重组，模拟器能打开受控视频、跳转和关闭。未用真实 X 主帖、引用及 Telegram 相册子消息验证拖动、弱网恢复和退出取消，未测真机系统静音、音频中断与后台恢复。两个来源分别验收，只能打开原帖的来源仍算内播未完成。
- 真机不可用。仍需同机 Release 对照阅读能耗、热状态、响应和滚动卡顿，测受控视频冷开首帧、拖动恢复及十轮开关后的内存回落。模拟器下采样和播放器归零不能证明真机达标。

## 未验收：阅读焦点、登录和系统交互

- 2026-12-27：真机 VoiceOver 顺序与返回原卡、触感、跳往 X、系统分享交付、授权与撤销后的重登、跨设备转发目标同步未实测。Mac 键鼠与焦点恢复仍待验。模拟器用隔离登录和样本服务，无法确认这些行为。

## iOS：阅读现场恢复只做了主时间线

- 记录：2026-09-07（`kb/plans/2026-09-07-ios-state-restore-new-content-pill.md`）
- 推入的单 feed 视图不存快照，只恢复「进到了哪个 feed」和首页内的锚点。蓝色新内容胶囊不会自己消失，只能点掉。两处都是简化实现。

## iOS：图片磁盘缓存清空后立即重开可能读到旧值

- 2026-12-27：同进程、同一目录立即重建 Foundation URLCache 时，独立对照 80 次有 1 次命中旧数据。未观察到跨账号读取。实际退出后重新登录换 UUID，测试替身验证清空和拒绝迟到写入，不能保证系统已同步删除磁盘内容。

## iOS 构建：`make build-mac MAC_SIGN=adhoc` 过不了 provisioning 检查

- 记录：2026-09-16
- Makefile 注释推荐的「只想编译」入口在编译开始前就失败。当时用 `CODE_SIGNING_ALLOWED=NO` 绕过去，只验证了能编译。

## Purifier：code review 截掉的两条 PLAUSIBLE 和清理项还没处理

- 记录：2026-09-08（`kb/reviews/2026-09-07-purifier-code-review.md`「截掉的 PLAUSIBLE」「清理类」）
- CSS 里的 `[src=…]` 选择器按样式表自己的 URL 改写，而不是页面的 URL。样式表和页面不在同一目录时会失配，HN 不受影响。
- iOS 票据的过期时间按收到时算，没有 cookie 的第一次打开有一个 RTT 宽的窗口。
- 清理类：`PuremdUnavailable` 没有用处，`mode_override` 重复，content-type 有一次到不了的复检，`_render_puremd` 的解析和渲染跑在事件循环上，charset / sign 辅助函数有重复。

## Purifier：生产的 pure.md 兜底可能没开

- 记录：2026-09-07（`kb/plans/2026-09-07-purifier.md`）
- 没配 `CONDENSER_PUREMD_API_KEY` 时，readable 抽取失败就没有兜底可走。落地时生产 `.env` 还没加这把 key，之后有没有加没核实过。
- 处理方向：用 envops 查生产 `.env`，再决定要不要配。改 `.env` 后要重建容器才生效。

## 未验收：iOS 标注的三段手势没在真机上走过

- 记录：2026-08-24（`kb/plans/2026-08-24-annotations.md`）
- 「选中 → 高亮」「点高亮弹菜单」「我的笔记」需在真机操作，另核对孤儿引文的评论与删除，文本差分只覆盖定位底本。

## 未验收：Purifier 没在真机上用过

- 记录：2026-09-07（`kb/plans/2026-09-07-purifier.md`）
- 模拟器和 Mac Catalyst 上走通了，真机和弱网是这个功能要服务的场景，但还没验证。

## 未验收：Vibe Reader Phase D 的状态角标没和真实扩展联调

- 记录：2026-09-05（`kb/plans/2026-09-02-vibe-reader-link-mode-and-hn-summary.md` §5）
- 前端按扩展走查时确认的消息序列（`extracting → generating{modes} → done`）写死在测试里，只在 `preview.html` 里用 postMessage 模拟过。

## 未验收：转发记录没用一次真实转发验证

- 记录：2026-08-23（`kb/plans/2026-08-23-forward-records.md`）
- 真转一条会往 `@reorx_share` 发消息，所以留给用户自己来。写入路径只有后端测试覆盖。验证方法：真转一条，看 `/forwards` 里有没有这条记录，包括评论和当时的目标频道。

## Web：登录页输错应用密码时没有任何提示

- 记录：2026-12-30（Vibench #2，中文化之前就有）
- 401 会触发登录状态重查，登录页重新加载，错误随之丢失。文案 `errors:invalid_password` 已备好，只差显示。

## Web：发版后更新提示可能晚到 4 小时，Cloudflare 缓存了 `sw.js`

- 记录：2026-12-30（中文版上线时实测，之前就有）
- 源站返回 `/sw.js` 时没有 `Cache-Control`，Cloudflare 按 `max-age=14400` 缓存。容器换新后，边缘节点仍返回旧的 `sw.js`，装过的网页查不到新版，一直显示旧界面，直到缓存过期。`/` 不被缓存（`cf-cache-status: DYNAMIC`）。
- 核对：`curl -sI https://condenser.reorx.com/sw.js` 看 `cf-cache-status` 和 `age`，再比对 `sw.js` 与首页引用的 `index-*.js` 是否一致。
- 处理方向：让 `app.py` 的 `SPAStaticFiles` 给 `sw.js` 加 `Cache-Control: no-cache`，上线后复查响应头。临时办法是在 Cloudflare 清除这一个 URL 的缓存。

## iOS：很长的文章分享成图片时可能整张全黑

- 记录：2026-12-30（Vibench #3，中文化之前就有）
- 样本里一篇 RSS 长文导出的图高 8193 像素，超过 8192 的上限。推测是按上限缩放后取整多出 1 像素，未证实，先看 `ShareCard.renderScale` 和 `ShareImageGenerator.makeFile`。

## iOS：「界面语言」在模拟器上只打开「设置」首页，真机未验证

- 记录：2026-12-31（`kb/docs/ios.md`「从设置页跳去改语言」）
- iOS 26.5 模拟器上点这一行，停在「设置」首页，要自己再进 App → Condenser → 语言。语言本身能改，也会生效。
- 处理方向：先在真机点一次。真机也这样的话，像 Mac 那样把路径写在这一行里。
