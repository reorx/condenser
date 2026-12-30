---
created: 2026-12-30
tags:
  - i18n
  - glossary
---

# Condenser 核心术语中英对照表

改 Web、iOS、Mac 和服务端阅读代理页的文案前，按此表核对用词。检查脚本会拦下无需上下文就能判断的禁用词，其余用法需结合场景核对。

> **排序说明**：影响面大、涉及产品口径取舍的条目排在第一部分，附理由和落选方案；其余冲突项、补齐英文项与保留专有名词依次列在后方。同一中文对应多个英文（如收藏的动作与列表、转发的不同方向）已拆行单列。

---

## 一、核心术语（影响大或有取舍）

### 1. 设置页三个语言项（C1–C3）

三项会并排出现在 Web 设置页中，命名首要目标是**不看说明就能一眼分清**。

| 编号与概念 | 中文 | 英文 | 不再使用的说法 | 用在哪 |
|---|---|---|---|---|
| **C1** 界面用哪种语言（仅本设备） | 界面语言 | Display language | — | Web 设置（选项：跟随系统 / 中文 / English）、iOS 设置行 |
| **C2** 服务端生成内容用哪种语言（全局，仅影响新内容） | 摘要与转发语言 | Summary & forward language | 内容语言（方案草稿暂称） | Web 设置（控制 AI 摘要与转发到频道的说明文字） |
| **C3** 只留某些语言的推文（过滤开关的语言集合） | 推文过滤语言 | Tweet language filter | 语言、全局语言偏好 | Web 设置原「语言」项、X 订阅页语言过滤说明 |

**取舍说明：**
- **C1 界面语言 / Display language**：比「应用语言」更适合 Web 与原生端共用，不让浏览器用户疑惑「应用」是否特指 App；落选：`App language`（偏移动端）、`Interface language`（略长）。
- **C2 摘要与转发语言 / Summary & forward language**：方案草稿暂称「内容语言 / Content language」，但与 C3 并排时极易被误解为「过滤或翻译信息流文章的语言」；直接点出实际控制的范围最不言自明。落选：内容语言 / `Content language`（易与 C3 混淆）、生成语言 / `Generated language`（太抽象）。
- **C3 推文过滤语言 / Tweet language filter**：当前仅作用于 X For You，带出「推文 / Tweet」能一眼与 C1、C2 划清边界。落选：阅读语言偏好 / `Feed languages`（若未来计划扩展到 RSS 等其他来源，可再改回此名）。

---

### 2. 三种用户写的文字（A1–A3）

把「评论 / Comments」留给 Hacker News 原生讨论区，用户自己写的三类文字按私密性与依附对象完全拆开。

| 编号与概念 | 中文 | 英文 | 不再使用的说法 | 用在哪 |
|---|---|---|---|---|
| **A1** 给整条内容写的私人文字（仅自己可见） | 笔记（弹窗标题可用「我的笔记」） | Note | 条目评论、评论（指私人文字时） | Web 详情按钮与弹窗、iOS 详情按钮与 Sheet、卡片标记「有笔记」 |
| **A2** 给一段高亮写的私人文字 | 批注（弹窗标题可用「高亮批注」） | Highlight note | 高亮评论、评论（指高亮文字时） | Web / iOS 选中高亮后的操作菜单与弹窗 |
| **A3** 转发到频道时附带的公开文字 | 附言 | Caption | 自己的看法、评论（指转发文字时） | Web / iOS 转发弹窗输入框与提示、转发记录空态 |

**取舍说明：**
- **A1 笔记 / Note**：iOS 现已用「笔记」，天然传达私人记录含义，彻底解决 Web 原「评论」与 HN 评论撞车的问题。落选：条目评论（暗示公开且重名）、备忘（偏待办）。
- **A2 批注 / Highlight note**：中文「批注」简短且精准对应阅读划线加注；英文用 `Highlight note` 一眼看出它附属于高亮，且删除提示「删除批注，保留高亮」不会像 `Annotation` 那样让人误以为高亮也会被删。落选：高亮笔记（稍长）、`Annotation`（常被理解为高亮加文字的统称）。
- **A3 附言 / Caption**：iOS 现已用「附言」，公开属性明确；英文 `Caption` 是 Telegram 转发/配文原生用词，简短且不与 `Note`、`Comments`、`Message` 冲突。落选：转发评论、`Comment`（与 HN 撞车）、`Forward note`（易与私人 `Note` 混）。

---

### 3. 收藏与表单保存（A4）

| 编号与概念 | 中文 | 英文 | 不再使用的说法 | 用在哪 |
|---|---|---|---|---|
| **A4a** 收藏一条内容（动作 / 卡片状态） | 收藏 / 已收藏 / 取消收藏 | Save / Saved / Unsave | 已保存的内容（指收藏时）、Remove from saved（按钮简签） | 三端卡片与详情页按钮、VoiceOver 与提示 |
| **A4b** 收藏列表（导航入口 / 页面标题） | 收藏 | Saved | saved messages（不仅含 TG 消息，全来源用 `Saved items`） | Web 侧栏、iOS 底部标签栏与收藏页 |

**取舍说明：**
- **中文严格分家**：「收藏」专指留存条目，「保存」专指表单提交（保存设置、保存笔记），不再在提示中写「已保存的内容」。
- **英文用 `Save / Saved` 而非 `Bookmark / Bookmarks`**：iOS 端图标是星标而非书签，且 iOS 底部标签栏实测 `Saved` 宽度合适；英文里表单按钮同用 `Save`，靠弹窗上下文区分已属常规习惯。落选：`Bookmark / Bookmarks`（与 iOS 星标不符且底栏偏长）、`Star / Starred`（与 Web 书签图标不符）。

---

### 4. 转发的四种场景与目标设置（A13–A16）

「转发 / Forward」在现状中同时承担了 X 转推、发到自己频道、转发历史、TG 来信来源和消息统计五种语义，全部拆清。

| 编号与概念 | 中文 | 英文 | 不再使用的说法 | 用在哪 |
|---|---|---|---|---|
| **A13** X 上的转发 | 转推（来源：转推自 @…） | Retweet（状态：Retweeted / Retweeted from @…） | 转帖 | Web / iOS X 卡片与详情、阅读代理 X 页、分享图 |
| **A14a** 发到自己的 Telegram 频道（动作） | 转发（完整入口：转发到频道） | Forward（完整入口：Forward to channel） | 转发到我的频道 | Web / iOS 详情动作按钮、转发弹窗标题、已发徽章 |
| **A14b** 我发出去的转发历史（侧栏列表） | 转发记录 | Forward log | 转发（作为侧栏列表名时）、Forwards（易与统计数混） | Web 侧栏导航、`/forwards` 页面标题 |
| **A15a** TG 消息本身是转来的（无具体来源时的标记） | 转发消息 | Forwarded | 转发（作为无来源状态标时） | Web / iOS 消息卡片、详情与分享图的降级标记 |
| **A15b** TG 消息本身是转来的（带来源说明） | 转发自 … / 由 … 转发 | Forwarded from … / Forwarded by … | — | Web 详情标原出处用「转发自 / Forwarded from」；iOS 卡片与分享图标订阅频道用「… 转发 / Forwarded by …」 |
| **A16** 发往哪个频道（设置项） | 转发频道 | Forward channel | 转发目标、目标频道、Target channel | Web / iOS 设置页、未配置提示、转发弹窗 |

> **附：Telegram 消息统计里的被转发次数**（`MessageStatsRow` 图标提示）：中文用 **被转发**（读作「被转发 N 次」），英文用 **Shares**，避免与 A14a 动作、A14b 转发记录撞词。

**取舍说明：**
- **A13 转推 / Retweet**：与 A12（推文 / Tweet）成套，在多来源混合界面里一眼辨认是 X 动作。落选：转帖、`Repost`（详见 A12 说明）。
- **A14b 转发记录 / Forward log**：与侧栏「收藏 / Saved」同为个人档案，加上「记录 / log」一看即知是我发出的历史，不与被动转来的消息或转发次数混淆。落选：`Forwards`（与 Telegram 消息被转次数重名）。
- **A16 转发频道 / Forward channel**：直接说清需要填的是一个 Telegram 频道，比「转发目标」更具体。落选：转发目标、目标频道、`Target channel`。

---

### 5. X 反馈表态与理由（A5、A6、B7）

Condenser 的 👍 / 👎 只用于训练本地推荐判定，**不会同步给 X 原推点赞**；同时把「喜欢 / Likes」留给 X 原生互动数，避免两套概念撞车。

| 编号与概念 | 中文 | 英文 | 不再使用的说法 | 用在哪 |
|---|---|---|---|---|
| **A5** 对推文表态：正向 | 多看这类 | More like this | 赞、喜欢、赞过（用于反馈时） | Web / iOS 卡片👍提示与朗读、详情「我的反馈」、作者记录 |
| **A6** 对推文表态：负向 | 少看这类 | Less like this | 踩、不喜欢、踩过（用于反馈时） | Web / iOS 卡片👎提示与朗读、详情「我的反馈」、作者记录 |
| **B7** 少看这类理由：`topic` | 不感兴趣 | Not this topic | — | 👎 后弹出的理由标签、详情回显 |
| **B7** 少看这类理由：`promo` | 广告营销 | Ad / promo | — | 同上 |
| **B7** 少看这类理由：`ai_slop` | AI Slop | AI slop | — | 同上 |
| **B7** 少看这类理由：`engagement_farming` | 博眼球 | Engagement bait | — | 同上 |
| **B7** 少看这类理由：`author` | 不喜欢作者 | Not this author | — | 同上 |
| **B7** 少看这类理由：`other`（兜底） | 其他 | Other | — | iOS 未知键兜底 |

> **附：X 原推自带的互动数**统一为 **喜欢 / Likes**、**转推 / Retweets**、**回复 / Replies**（Web 详情不再写「赞」）。

**取舍说明：**
- **A5 / A6 多看这类 / 少看这类（`More like this` / `Less like this`）**：直接对齐 Web 现有英文，用户一眼明白是在调整推荐口味而非去 X 点赞；👎 后追问「为什么少看这类？→ 不感兴趣 / 广告营销 / …」逻辑顺畅，不像「为什么不喜欢？→ 不喜欢作者」那么绕。作者记录写作「@作者 · 正向 N 分，负向 M 分」。落选：赞 / 踩（易与 X 点赞混）、喜欢 / 不喜欢（直接与 X 原生「喜欢」撞词）。
- **B7 英文理由**：`Not this topic` 与 `Not this author` 结构对称，准确表达针对「话题」还是「作者」；`Engagement bait` 比直译 `Engagement farming` 更地道。落选：`AI 灌水`（中文现状已统一用 `AI Slop`，如需纯中文可改为「AI 灌水」）、`Off-topic`（英文意为「跑题」，不准）。

---

### 6. X 推荐判定体系（A7–A11）

| 编号与概念 | 中文 | 英文 | 不再使用的说法 | 用在哪 |
|---|---|---|---|---|
| **A7** 系统替你判断推文（栏目标题 / 概念） | 判定（iOS 折叠栏标题：判定与来源） | Verdict（折叠栏：Verdict & source） | 推荐依据与来源 | Web / iOS 推文详情、X 订阅页状态栏、徽章朗读 |
| **A8a** 判定总体结果：正 | 推荐 | Recommended | — | 推文卡片徽章、详情页、X 订阅页统计 |
| **A8b** 各信号分项投票：正 | 正向 | Positive | 判正 | 详情页各信号投票行 |
| **A9a** 判定总体结果：负 | 可能不感兴趣 | Likely not for you | 可能不适合你 | 推文卡片徽章、详情页、X 订阅页统计 |
| **A9b** 各信号分项投票：负 | 负向 | Negative | 判负 | 详情页各信号投票行 |
| **A10** 判定结果：中（总体与分项通用） | 中性 | Neutral | 未表态 | 详情页、X 订阅页统计、各信号投票行 |
| **A11a** 判定用的几路信号（替代 code 中的 channel） | 信号（小标题：各信号投票） | Signals（小标题：Signal votes） | 通道、channel（用于判定时） | Web / iOS 详情页判定拆解 |
| **A11b** 四路具体信号 | 作者记录 / 话题相似 / 内容属性 / 词面特征 | Author history / Topic similarity / Content attributes / Word patterns | — | 同上 |
| **A11c** 仅试跑不计入总分的信号状态 | 观察中（不参与投票） | Observing (not voting) | 影子（不参与投票） | 同上 |
| **A11d** 「内容属性」信号下的 12 种属性（`attributes.py` 的 `FLAG_GUIDE`） | 推销引流 / 诱导互动 / 推文串引流 / AI 讲解腔 / 清单盘点 / 滥用表情 / 炫耀成就 / 煽动愤怒 / 诱导投票 / 互动抽奖 / 币圈推广 / 电商带货 | — | — | 同上。描述写法或行为，和 B7 的反馈理由分开 |

**取舍说明：**
- **A7 判定 / Verdict**：作为总标题放在「推荐 / 可能不感兴趣 / 中性」前，避免出现「推荐判断：推荐」的语义重复，同时贴合 Condenser 克制、透明的工具气质。落选：推荐判断 / `Recommendation`（与「推荐」重复）。
- **A8b / A9b 正向 / 负向（`Positive / Negative`）**：比「判正 / 判负」更自然易读，与「中性」正好组成三元对称。
- **A11 信号 / Signals & 观察中**：彻底避开 `Channel` 与 Telegram 频道撞车；「观察中（不参与投票）」比工程黑话「影子」更不言自明。落选：通道 / `Channel`（与 TG 频道撞词）、维度 / `Dimensions`（偏数据分析）、影子 / `Shadow (not voting)`（如更习惯保留技术原词「影子 / Shadow」，可改回）。

---

### 7. 来源、订阅源与五种内容单位（A12、A17–A19）

建立零重叠的内容分类体系：平台大类叫「来源」，RSS 地址叫「订阅源」，跨来源总称叫「条目」，四个来源各自有专属内容名。

| 编号与概念 | 中文 | 英文 | 不再使用的说法 | 用在哪 |
|---|---|---|---|---|
| **A17** 内容大类（TG / HN / X / RSS） | 来源（全部来源） | Source（All sources） | 信源、信息源 | 时间线筛选、搜索范围、详情页、订阅禁用提示 |
| **A18** 单个 RSS 订阅地址 | 订阅源（输入框可用「订阅源地址」） | Feed（`Feed URL`） | feed（中文里）、订阅站点 | Web RSS 订阅页、详情页、iOS 异常状态提示 |
| **A19a** 跨来源泛指的一条内容（总称） | 条目 | Item | 消息 / message（全来源列表误用时）、内容（作可数名词指单条对象时） | 详情标题「条目详情」、条目 ID、隐藏提示、搜索/收藏通用文案 |
| **A19b** Telegram 的一条内容 | 消息 | Message | post（Web 刷新 toast 曾误用） | TG 频道页、刷新/抓取更早提示、详情与过滤说明 |
| **A19c** Hacker News 的一条内容 | 帖子 | Story | story（中文里） | HN 订阅说明、详情页、空态提示 |
| **A12** X 上的一条内容 | 推文（原推、引用推文） | Tweet（Original tweet、Quoted tweet） | 帖子、原帖、帖、引用帖、post | X 卡片、详情、朗读、订阅说明、阅读代理 X 页 |
| **A19d** RSS 的一条内容 | 文章 | Article | entry（面向用户时） | RSS 卡片、详情、订阅说明、AI 摘要状态 |

> **注**：空态和计数短语中若强调不可数泛指（如「暂无内容 / Nothing here yet」「3 条新内容 / 3 new items」），中文用「内容」属自然口语，不算违规；指代可数对象（如「该条目」「条目详情」）统一用「条目」。X 长文（`tweet.article`）中文可称「长文」，英文称 `Article`（或 `X Article`）。

**取舍说明：**
- **A12 推文 / Tweet（及 A13 转推 / Retweet）**：选 `Tweet / Retweet` 而非 X 官方现行的 `Post / Repost`，是因为在混合多来源阅读器里，`Post` 过于宽泛（易与 HN/博客/TG 混），且 C3 叫 `Tweet language filter` 一眼就能看出只管 X；中文「推文」同样远比「帖子」精准，且把「帖子」腾出来专给 HN。落选：`Post / Repost`（如希望严格跟 X 品牌改名同步，可改用 `X post / Repost`）。
- **A18 订阅源 / Feed**：中文界面不再夹杂小写英文 `feed`，也不再用不准确的「订阅站点」（一个站点可有多个订阅源）；英文用 `Feed` 与 `Source`（大类）天然区分。落选：中文保留 `feed`、订阅站点。

---

### 8. 阅读代理与模式（B5）

| 编号与概念 | 中文 | 英文 | 不再使用的说法 | 用在哪 |
|---|---|---|---|---|
| **B5a** 服务器代取网页再显示（功能总称） | 阅读代理 | Reader proxy | Purifier（面向用户的界面文案中） | iOS 设置开关、阅读代理登录提示页 |
| **B5b** 正文抽取视图 | 阅读模式 | Reader view | — | 阅读代理页顶栏模式标签（含 `Reader view · pure.md`） |
| **B5c** 保留原排版的去脚本代理视图 | 整页模式（按钮可简作「整页 →」） | Full page（`Full page →`） | — | 阅读代理页顶栏切换、不完整提示与错误页 |

**取舍说明：**
- 英文用 `Reader proxy` 而非内部代号 `Purifier`：新用户看到 `Reader proxy` 能直接理解「经服务端代理的阅读器」（也解释了为何需要登录），`Reader view` 与 `Full page` 则符合 Safari / 主流阅读器直觉。落选：`Purifier`（内部代码名，不自明）、`Proxy mode`（太技术）。

---

## 二、其余冲突项统一（A20–A27 及补充项）

| 编号与概念 | 中文 | 英文 | 不再使用的说法 | 用在哪 |
|---|---|---|---|---|
| **A20a** 正文截断时打开详情看完整内容 | 查看全文 | Read more | 展开全文（实际进详情页而非就地展开） | Web RSS / X 卡片、iOS 消息 / X 卡片 |
| **A20b** 卡片内就地展开/折叠长文 | 展开 / 收起 | Show more / Show less | more / less（小写孤词） | Web HN 自文卡片 |
| **A21a** 手动刷新或表达列表更新状态 | 更新（立即更新、已是最新） | Refresh（Refresh now、Up to date） | 更新数据 | 刷新按钮、频道菜单、更新失败提示、RSS「更新异常」 |
| **A21b** 系统从来源取回内容（过程与时间） | 抓取（抓取时间、正在抓取历史…） | Fetch（Fetched、Fetching history…） | 采样、采集、轮询、获取（指拉取内容时）、sampling、backfill | 详情页时间戳、各来源订阅说明、X / RSS / HN 后台拉取提示 |
| **A22** 留底的历史内容 | 归档（已归档） | Archive（Archived） | 存档 | 退订说明、搜索提示、空态、RSS 首次订阅说明 |
| **A23** RSS 源连续失败并退避 | 更新异常 | Failing | 异常（孤立标签）、error（作持续退避状态时） | Web / iOS RSS 订阅行状态标、汇总提示 |
| **A24** 手动把单条内容永久移出时间线 | 隐藏（已隐藏） | Hide（Hidden） | — | Web 条目详情底部按钮与 toast |
| **补充 1** 按关键词自动筛掉匹配内容（`Filters`） | 关键词过滤（侧栏简作「过滤」） | Keyword filters（侧栏简作 `Filters`，动作用 `Filter out`） | Exclude keywords、在过滤说明里用 hide | Web 侧栏、过滤规则页、新建规则弹窗、订阅页说明 |
| **A25** 临时停用/重新开启单个订阅 | 暂停 / 恢复（状态：已暂停） | Pause / Resume（`Paused`） | 启用、停用、Enable、Disable（指订阅开关时；服务端全局配置禁用仍用「已禁用 / Disabled」） | Web TG / HN / X / RSS 订阅行开关与提示 |
| **A26a** HN 帖子达标进入时间线 | 入选（入选时间、当日 #N、每日入选上限） | Include（Included at、Daily #N、Daily limit） | Let in per day | Web HN 规则菜单、Web / iOS HN 卡片与详情 |
| **A26b** HN 帖子登上首页（区别于入选） | 上榜（上榜时间、首页最高 #N） | Front page（First on front page、Peak rank #N、Peak front-page rank） | 首页峰值 # | Web HN 规则菜单、Web / iOS HN 详情 |
| **A27** HN 的招聘帖 | 招聘 | Job | 职位 | Web / iOS HN 卡片与详情 |
| **补充 2** 浅色 / 深色显示模式设置 | 外观（浅色 / 深色 / 跟随系统） | Appearance（Light / Dark / System） | 主题（iOS `SettingsScreen.swift:24`） | Web 设置弹窗、iOS 设置页 |
| **补充 3** 与 Vibe Reader 浏览器扩展配合自动总结 | 联动（Vibe Reader 联动） | Link（Vibe Reader link；状态 `Linked / Link off`） | — | Web 设置页、侧栏状态点、首次检测提示 |

**简要理由与落选：**
- **A20**：实际点「查看全文」是进详情页而非原地展开，「查看全文 / Read more」比「展开全文」准确；HN 自文真正就地展开，改用「展开 / 收起（`Show more / Show less`）」。
- **A21**：将现状 7 个中文词和 5 个英文词收束为「更新 / Refresh」（用户触发与状态）和「抓取 / Fetch」（系统拉取与时间戳）两个词；仅客户端与服务端同步阅读进度时用「同步 / Sync」。落选：采样、采集、轮询、`backfill`（均为后台实现细节）。
- **A22**：阅读器标准词是「归档 / Archive」。落选：存档（偏游戏或文件备份）。
- **A23**：`Failing` 准确传达持续失败、已退避的状态，与单次失败的 `Error` 区分；中文统一为「更新异常」。落选：孤立的「异常」。
- **A24 与 补充 1**：出处 `Sidebar.tsx:62`、`FiltersView.tsx:58-60`、`CreateFilterDialog.tsx:78-80`、`SubscriptionsView.tsx:17`。「隐藏 / Hide」专指手动藏单条，「过滤 / Filters」专指关键词规则自动筛除，不再在过滤说明中混用 `hide` 或 `Exclude`。
- **A25**：「暂停 / 恢复（`Pause / Resume`）」比「启用 / 停用（`Enable / Disable`）」更贴近订阅流语义，且三源已用此组。
- **A26**：代码里明确区分「上榜（首登 HN 首页）」与「入选（达标进时间线）」。英文用 `Daily limit` 替代口语化的 `Let in per day`；中文用「首页最高 #」替代偏工程词的「首页峰值 #」（如偏好保留「首页峰值 #」也可）。
- **A27**：「招聘」比「职位」更准确描述 HN 的招聘帖类型。
- **补充 2 外观 / Appearance**：出处 Web `SettingsDialog.tsx:131` 与 iOS `SettingsScreen.swift:24` 不一致；仅切浅/深色而非换皮肤，「外观」与苹果系统习惯及 Web 现有 `Appearance` 一致。落选：主题 / `Theme`。
- **补充 3 联动 / Link**：出处 `SettingsDialog.tsx:46,207`、`VibeReaderDot.tsx:13`、`VibeReaderPrompt.tsx:37`；短小且与扩展协议 `linked` 一致，不与状态同步 `Sync` 撞词。落选：`Integration`（偏长）。

---

## 三、补齐英文的常规术语（B1–B4、B6、B8–B14）

> 注：**B5（阅读代理）**与 **B7（踩的理由）**因有取舍，已移至第一部分。

| 编号与概念 | 中文 | 英文 | 不再使用的说法 | 用在哪 |
|---|---|---|---|---|
| **B1** 主列表及汇总设置 | 时间线（总列表：主时间线；设置：并入主时间线） | Timeline（总列表：Main timeline；设置：Show in timeline） | — | iOS 底栏、Web / iOS 页面标题、X 订阅汇总菜单 |
| **B2** 已读筛选与主视图 | 未读 / 只看未读 / 全部 | Unread / Unread only / All | — | Web 侧栏、iOS 时间线筛选、搜索筛选 |
| **B3** 订阅与管理 | 订阅（动作）/ 退订 / 订阅（列表） | Subscribe / Unsubscribe / Subscriptions | 取消订阅（中文统一用「退订」） | Web 侧栏、iOS 底栏、各来源添加与退订确认 |
| **B4** AI 生成的概述 | AI 摘要 | AI summary | — | Web / iOS 摘要块标题、RSS 订阅页状态 |
| **B6** 划重点及失效态 | 高亮 / 失效的高亮 | Highlight / Unmatched highlights | 未能在正文中定位的高亮（iOS 改用简短主标题 + 副标题说明） | Web / iOS 正文选中菜单、详情页底部失效高亮区 |
| **B8** 本机 X 抓取程序 | 本地 probe（同句再提可简作 probe） | local probe（简作 probe） | — | Web X 订阅页说明与订阅/退订提示 |
| **B9** 清空频道缓存重新同步 | 重置数据 | Reset data | — | Web TG 订阅行操作菜单与确认弹窗 |
| **B10** 往前拉更早的 TG 消息 | 抓取更早消息 | Fetch older messages（空间紧时可简作 `Fetch older`） | 继续向更早获取、获取更早消息 | Web TG 订阅菜单、iOS 频道列表底部上拉提示 |
| **B11** 链接预览、附件、媒体 | 链接预览 / 附件（文件附件）/ 媒体 | Link preview / Attachment（File attachment；短签 `File`）/ Media | — | Web / iOS 详情页、媒体缩略图、播放失败提示、分享图 |
| **B12a** Web 端应用密码门禁 | 解锁 / 锁定应用（应用密码） | Unlock / Lock app（App password） | — | Web 登录页、Web 设置页底部按钮 |
| **B12b** iOS / Mac 设备会话与 Web 审批 | 登录 / 退出登录；设备授权（授权）/ 撤销授权 | Sign in / Sign out；Authorize device（Authorize）/ Revoke | — | iOS 登录与设置页、Web `/authorize` 与设备列表 |
| **B12c** 服务端 Telegram 账号连接 | 连接 Telegram / 断开 Telegram | Connect Telegram / Disconnect Telegram | — | Web 设置页、`/connect-telegram` 引导页 |
| **B13** Web 未读标记样式 | 未读标记：分隔线 / 圆点 | Unread marker: Divider / Dot | Unread（作设置项标题时易与「未读」视图混） | Web 设置页 |
| **B14** 登录页一句话介绍 | 在一条时间线阅读 Telegram、Hacker News、X 和 RSS | Read Telegram, Hacker News, X, and RSS in one timeline. | Your Telegram channels, one timeline.（已过时） | Web 解锁页、iOS 登录页 |

**补充说明：**
- **B6 `Unmatched highlights`**：比代码词 `Orphaned highlights` 直观得多，配合副标题「原文已变，引文保留 / Original text changed; quote kept」一眼即懂。
- **B12 三层会话区分**：Web 密码门禁（解锁 / 锁定应用）、客户端设备（登录 / 退出登录 / 设备授权）、服务端 TG 账号（连接 / 断开 Telegram）三者用词不重叠，用户不会混淆「断开 Telegram」和「退出 App」。

---

## 四、保留原文的专有名词（D 类）

以下专有名词在中英文界面均保留原文，不翻译：

| 专有名词 | 说明与使用场景 |
|---|---|
| **Condenser** | 产品名 |
| **Telegram** | 来源与平台名 |
| **Hacker News**（简称 **HN**） | 来源与平台名 |
| **X** | 来源与平台名 |
| **RSS**（及 **Atom**） | 来源与订阅协议名 |
| **OPML** | 订阅列表导入格式 |
| **For You**、**Following** | X 的两个原生时间线流名称 |
| **Vibe Reader** | 配套浏览器扩展名 |
| **FxEmbed**、**pure.md** | 阅读代理底层依赖的第三方服务名（仅出现在兜底/错误提示中） |

> 另：**AI Slop**（B7）与 **probe**（B8）目前在中文界面也保留英文原文，已在前文标注。
