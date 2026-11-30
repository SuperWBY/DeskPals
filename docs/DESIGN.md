# macOS AI 桌宠任务助手 — 产品与技术设计文档

> **文档状态**：V1 定稿基准（产品规划 & 技术设计）  
> **目标平台**：macOS 14+（原生 Swift：AppKit + SwiftUI + SwiftData）  
> **核心定位**：零摩擦随手记 + 懂眼色的桌面像素陪伴 + OpenCode Go AI 任务副驾

---

## 1. 产品概览与核心定位

### 1.1 产品愿景
打造一款**常驻 macOS 桌面、低占用、有生命感**的像素风 AI 任务桌宠。它把「极速记录」「每日/每周任务追踪」「OpenCode Go AI 智能分析」与「场景感知 + 情感化微交互」融合在一起：平时像一只安静陪在窗口沿或屏幕角落的小生物，需要时按下快捷键瞬间呼出记录，关键节点趁你得空时轻推提醒。

### 1.2 解决的核心痛点
| 产品类型 | 常见痛点 | 本产品解法 |
| :--- | :--- | :--- |
| **传统 Todo / 日历工具**（Notion、滴答、Reminders） | 打开软件路径长、表单字段繁琐；容易被工作窗口埋没忘记看；到期通知冰冷生硬，打断心流。 | 全局快捷键 `⌥ + Space` 秒记秒走；宠物常驻桌面用状态与表情反映进度；提醒懂得等待输入停顿，不抢焦点。 |
| **传统桌面宠物** | 只有卖萌与固定循环动作，没有实际生产力价值；容易遮挡按钮误触；三天新鲜感过后被关闭。 | 透明像素区域精准穿透不误触；感知当前 App 与窗口位置切换陪伴态；任务进度直接驱动宠物情绪与动作。 |

### 1.3 四大核心设计原则
1. **零负罪感（Zero-Guilt）**：绝不设计“不打卡就饥饿/生病/扣好感”的惩罚机制；未完成任务在晚间结算时支持一键优雅顺延，始终保持正向鼓励与轻陪伴。
2. **绝不抢焦（Non-Intrusive）**：宠物本体与提醒气泡均使用非激活浮窗，绝不抢占用户当前打字窗口的键盘焦点；普通提醒遵循“择机轻推”，不在连续敲键盘或全屏演示时突兀打断。
3. **本地优先（Local-First）**：任务数据、习惯摘要、皮肤资产全部存储于用户本机；不依赖云端账号，断网或 AI 接口超时时，本地规则引擎依然能完整运行提醒与任务管理。
4. **皮肤与性格解耦（Modular Soul & Body）**：宠物外观（`.petpack` 像素精灵包）与说话性格（Persona Prompt + 界面主题）完全独立配置，既能换像素外观，也能自由调节陪伴语气与画面主题。

---

## 2. 三层信息架构与视觉规范

为避免把桌宠做成臃肿的大窗口，交互严格划分为 **L1 / L2 / L3** 三个空间层级，80% 的日常操作在 L1 与 L2 完成：

### 2.1 三层空间层级表
| 层级 | 载体与窗口类型 | 核心职责 | 触发与收起方式 | 窗口层级（`NSWindow.Level`） |
| :--- | :--- | :--- | :--- | :--- |
| **L1 常驻陪伴层** | ① 像素宠物窗口（透明无边框 `NSPanel`）<br>② 对话气泡窗口（非激活 `NSPanel`） | 场景陪伴动作、鼠标交互、进度状态反馈、分时段轻推气泡与快捷回应按钮 | 随应用启动常驻；气泡 8 秒无操作或点击按钮后自动淡出 | `.floating`（全屏视频/演示勿扰时自动降为隐身或 `.normal`） |
| **L2 轻交互浮窗层** | ① **类 Spotlight 全局快记栏**（激活态居中浮窗 `NSPanel`）<br>② **今日任务卡片**（紧贴宠物展开的 Popover 风格 `NSPanel`） | ① 一句话极速录入任务、`?` 问 AI、`/` 轻指令<br>② 勾选今日/临时任务、折叠看本周进度、快速顺延或启动专注陪跑 | ① 全局快捷键 `⌥ + Space` 呼出，`Esc` 或回车关闭<br>② 单击宠物弹出，点击窗口外部区域自动收起 | `.modalPanel` / `.popUpMenu`（快记栏获取键盘焦点；今日卡片支持点击内部交互） |
| **L3 完整管理与设置层** | 独立标准主窗口（`NSWindow`，SwiftUI 多标签页） | 今日与本周排期总览、AI 周复盘与习惯记忆面板、宠物库搜索与 `.petpack` 导入、OpenCode Go 与提醒设置 | 从宠物右键菜单、今日卡片右上角图标、快记栏 `/week` 或菜单栏图标进入 | `.normal`（标准应用窗口，关闭后退回纯菜单栏 + 桌宠常驻） |

### 2.2 视觉美学与主题体系（呼应参考图风格）
L2 浮窗与 L3 主窗口参考**暖白纸感极简美学（Warm Paper Minimalist）**，并支持在设置中切换主题：

| 视觉维度 | 暖白纸感（默认推荐） | 极简深色（Dark Mode） | 跟随系统 |
| :--- | :--- | :--- | :--- |
| **主背景 / 卡片底色** | 暖米白 `#F7F5F0` / 柔白 `#FFFFFF` | 深炭灰 `#1C1C1E` / 浮层 `#262629` | 随 `NSApp.effectiveAppearance` 自动切换 |
| **选中态 / 悬停底** | 浅暖灰褐 `#EAE6DF`（带细描边 `#D8D3C8`） | 柔灰 `#323236`（描边 `#44444A`） | 同上 |
| **主文字 / 次要文字** | 炭墨 `#2C2B28` / 暖灰 `#78756E` | 柔白 `#F2F0EB` / 灰 `#9E9C96` | 同上 |
| **强调色（点缀）** | 焦糖琥珀 `#D97736`（高优/提醒）+ 鼠尾草绿 `#5B8C6A`（完成） | 琥珀金 `#E68A47` + 柔绿 `#6FA37F` | 同上 |
| **排版与圆角** | SF Pro + 等宽数字（时间标签），1px 细边框，10–14px 柔和圆角，极低阴影噪点 | 同左 | 同左 |
| **宠物渲染** | 严格最近邻采样（`Nearest-Neighbor`），禁用双线性模糊，保持像素锐利边缘 | 同左（可选夜间微降亮度，避免深夜刺眼） | 同左 |

### 2.3 多屏与 Space 处理规则
- **宠物与气泡面板**：`collectionBehavior` 包含 `[.canJoinAllSpaces, .fullScreenAuxiliary]`（默认跟随当前活跃桌面 Space）；当检测到用户在某屏幕进入原生全屏视频/演示软件时，自动执行全屏勿扰策略（缩小至角落打盹或暂时隐藏）。
- **多显示器支持**：记录宠物当前所在 `NSScreen` 的唯一标识（Screen ID）与相对归一化坐标；插拔外接显示器时，自动将宠物重新夹紧（Clamp）到主屏幕可视安全区内，绝不丢失到屏幕外。

---

## 3. 核心功能模块详细设计

### 3.1 类 Spotlight 全局快记栏（最高频入口）

#### 定位与呼出方式
- 默认全局快捷键：**`⌥ + Space`**（主动避开 macOS 原生 Spotlight `⌘ + Space`，支持在设置中自定义任意组合键）。
- 支持**双模切换**，通过首字符极简区分心智：

| 输入前缀 | 模式 | 行为说明 |
| :--- | :--- | :--- |
| **直接输入文本** | **极速任务录入态** | 支持自然语言描述时间、周期、优先级或一次性批量输入多条。 |
| **`? ` 开头**（或按 `Tab`） | **AI 副驾对话态** | 直接向 OpenCode Go 提问或请求规划，例如：`? 今天排太满了帮我重排`、`? 这周还差什么没做`、`? 帮我拆解这个任务`。 |
| **`/ ` 开头** | **高频轻指令态** | 输入 `/` 下方弹出实时命令补全列表，支持键盘上下选择或直接回车执行。 |

#### 录入时序：本地秒存 + AI 异步解析
1. **即时本地响应（< 50ms）**：用户按 `Enter` 后，任务原文立即写入本地 SwiftData 数据库并关闭快记栏，宠物同步做出“点头/比 OK”收件动作。**绝不让用户干等网络请求**。
2. **预判标签预览（停顿 0.5s 触发）**：若用户在输入框内打字后停顿超过 `0.5s`，输入框下方可实时呈现本地规则提取的轻量徽章（如 `[明天 15:00]` `[每周三]` `[高优]`），用户敲 `Enter` 确认。
3. **AI 后台增强（Async Enrichment）**：入库后后台异步调用 OpenCode Go，补全更精准的时间、周期规则、预估耗时、分类标签及拆分的多条子任务；解析完成后若与原始录入有明显结构化补充，宠物旁闪现 3 秒极简提示「已识别：每周三 20:00 · 健身 [撤回/调整]」。

#### `/` 高频轻指令清单
| 指令 | 示例 | 效果 |
| :--- | :--- | :--- |
| `/dnd [时长]` | `/dnd` 或 `/dnd 1h` | 开启/关闭勿扰模式（可指定时长，宠物进入打盹闭麦态） |
| `/focus [时长]` | `/focus 25m` | 启动专注计时陪跑（未指定任务时默认陪当前最高优任务） |
| `/week` | `/week` | 直接打开 L3 主窗口的「本周视图」 |
| `/pin` | `/pin` | 切换「智能伴随 / 原地钉住」模式 |
| `/size <s\|m\|l>` | `/size m` | 快速切换宠物尺寸预设 |
| `/pet` | `/pet` | 弹出快速换宠选择列表 |

---

### 3.2 任务数据模型与视图

#### 任务三大分类（每日 / 每周 / 临时）
1. **临时任务（Inbox / 随手记）**：无具体截止时间或周期的零碎事项（如“买垃圾袋”、“查某个库文档”）。可在今日卡片中随时勾掉，或拖拽/AI 安排到某一天。
2. **日程/截止任务（Scheduled）**：带有明确执行时间或截止时间点（如“明天下午 3 点前发周报”），参与前置与到点提醒。
3. **每日 / 每周循环任务（Recurring）**：
   - **每日习惯**：如“每天中午吃维生素”、“每天下班前写 5 分钟日志”。
   - **每周固定/按次数追踪**：既支持“每周三 20:00 健身”，也支持“本周运动 3 次（不限星期几）”的进度型周任务。

#### 单击宠物展开：「今日卡片」（L2 Popover）
紧贴宠物左/右上方展开（自动计算屏幕边界不裁切），包含 4 个紧凑区块：
1. **AI 一句话今日概览 + 进度条**：例如「今天共 5 件 · 核心 2 件 · 下午较空（已完成 2/5）」。
2. **今日必做与定时列表**：按时间与优先级排序；每行支持悬停快捷操作：`[勾选完成]` `[+15m / 顺延明天]` `[开始专注]`。
3. **临时随手记区**：展示未排期的 Inbox 事项，支持快速勾选或一键归入今天。
4. **本周追踪折叠条**：默认显示紧凑摘要（如「本周目标：运动 1/3 · 周报 0/1」），点击展开本周各天概览；底部提供 `[+ 记一条]` `[AI 帮我排]` `[打开完整视图]` 按钮。

#### L3 主窗口（4 个核心页面）
1. **今日与本周视图**：左侧「Inbox 临时池」，右侧「本周七天时间轴 + 每日/每周循环任务管理」，支持拖拽排期与批量整理。
2. **AI 复盘与习惯记忆面板**：展示周报回顾、AI 排期建议记录（`CoPilotProposal`），以及**可查看、可编辑、可删除的本地习惯记忆卡片**（透明可控）。
3. **宠物库与性格风格页**：复刻参考图的**搜索框 + 双列暖白卡片网格**，支持搜索切换宠物、拖拽导入本地 `.petpack` 文件夹、独立配置宠物性格与皮肤尺寸。
4. **设置页**：OpenCode Go API Key（Keychain）与模型选择、Base URL 自定义、界面主题（暖白纸感/深色/跟随系统）、提醒时段节奏、快捷键与辅助功能权限诊断。

---

### 3.3 人性化提醒引擎

#### 四类分时段节奏锚点（均可在设置中开关与微调）
| 节奏节点 | 默认时间 | 触发内容 | 表现形式 |
| :--- | :--- | :--- | :--- |
| **晨间开场** | `09:30`（首次唤醒后） | 汇总今日 Top 3 核心任务 + 本周到期提醒 | 宠物端咖啡/伸懒腰动作 + 柔和简报气泡 |
| **任务节点提醒** | 提前 `15m` & 到点 `T-0` | 即将开始或硬截止任务提醒 | 普通任务走「择机轻推」；高优/硬截止准点触发强动作 + 可选轻提示音 |
| **午后 / 卡顿轻推** | `14:30` 或连续顺延 `≥2` 次 | 若长时间无完成记录，或某任务卡壳多次延期，主动询问是否拆成 10 分钟第一步 | 宠物探头摇晃提示 + AI 副驾拆解提议按钮 |
| **晚间结算 & 周复盘** | 每日 `21:00` / 周日 `20:00` | 晚间一键把未完成项「顺延明天 / 移回本周 / 放弃」；周日输出本周 AI 总结与下周建议 | 宠物坐姿小本本态 + 结算卡片入口 |

#### 择机轻推判定流程（不打断心流的核心逻辑）
普通非硬截止提醒触发后，不立刻强行弹出，而是进入状态判定队列：

```mermaid
flowchart TD
    A["提醒到期 (普通级别)"] --> B{"是否处于勿扰 / 全屏视频 / 会议中?"}
    B -- 是 --> C["保持静默: 仅更新宠物头顶小图标状态"]
    B -- 否 --> D{"过去 3 秒内有连续键盘/鼠标高频输入?"}
    D -- 是 --> E{"已延迟是否超过上限 (10 分钟)?"}
    E -- 否 --> F["等待 3~5 秒输入停顿或窗口切换事件"]
    F --> B
    E -- 是 --> G["降级为静态无字微动作提示 (摇尾巴/举小牌)"]
    D -- 否 --> H["弹出非抢焦漫画气泡 (带快捷按钮)"]
    H --> I{"8 秒内用户交互?"}
    I -- "点击 [这就做]/[推迟15m]/[搞定了]" --> J["更新任务状态 + 宠物即时情绪动画"]
    I -- 无操作 --> K["气泡平滑淡出 + 保留头顶微提示徽标"]
```

- **硬截止 / 标记为紧急的任务**：跳过键盘等待延迟，准点触发强动作提醒（跳跃 + 举红旗气泡），若 30 秒内未读且用户不在电脑旁，可选通过 macOS 原生 `UNUserNotificationCenter` 发送兜底通知。
- **气泡快捷闭环**：所有任务提醒气泡内置三个一键按钮——`[这就做]`（切入专注或标记进行中）、`[再给 15m]`（顺延并重新计时）、`[搞定了]`（直接标完成并触发撒花庆祝动作）。

---

### 3.4 情感互动与轻度本地记忆

#### 鼠标手势交互矩阵
所有鼠标检测均基于像素 Alpha 通道判定（仅非透明实体区域拦截事件，透明背景 100% 穿透至下层应用）：

| 交互手势 | 触发条件 | 宠物动画与情绪反馈 | 功能/系统效果 |
| :--- | :--- | :--- | :--- |
| **全局鼠标移动** | 光标在屏幕任意位置移动 | 15–20fps 低功耗计算方位，宠物头部/视线朝向微偏转，耳朵轻动 | 营造“它正陪着你看屏幕”的活物感 |
| **悬停靠近** | 光标停留在宠物身上 `0.8s` | 好奇歪头、挥手打招呼，头顶冒小气泡 | 显示 1 行轻量摘要（如 `下个任务 15:00 · 今日剩 2 件`），移开即散 |
| **左键单击** | 单击宠物实体（位移 < 4px） | 小幅度弹跳回弹（Spring Physics），面向用户 | 在宠物旁展开/收起「今日任务卡片」 |
| **左键双击** | 连续双击宠物实体 | 默认：开心眯眼、冒像素爱心 `❤️`、发出软萌微动效 | 默认摸头互动（可在设置中改为“打开全局快记栏”） |
| **来回抚摸 / 画圈** | 光标在宠物区域内往复移动 `> 1.5s` | 触发“被撸毛”撒娇/害羞脸红动作，持续冒小心心 | 提升今日互动愉悦度，偶尔吐出一句暖心短句 |
| **短时间连戳** | 2 秒内连续单击 `≥ 4` 次 | 趣味躲闪、小慌张或假装抱头蹲下（不真生气） | 彩蛋小对话（按性格风格触发） |
| **左键拖拽** | 按下并拖动位移 `≥ 4px` | 切换为“被拎起”晃脚动作，微倾物理摆动；松手有落地微弹 | 自由移动位置；靠近窗口顶栏/屏幕边/Dock 时显示吸附虚影；松手后若拖到桌面空白固定角则自动进入「钉住模式」 |
| **右键单击** | 右键点击宠物实体 | — | 弹出原生轻量菜单：快记任务 / 今日卡片 / 钉住或跟随 / 勿扰 / 尺寸调节 / 打开主窗口 / 退出 |

#### 轻度本地习惯记忆（透明、可控、零惩罚）
- **记什么**：仅在本地总结脱敏的节律特征，例如：
  - `偏好工作高峰时段：上午 10:00–12:00，晚上 21:00 后倾向清理收尾`
  - `拖延倾向：纯文字/大型文档类任务常顺延 2 次以上（拆成 10 分钟小步更容易启动）`
  - `常用专注时长：25 分钟`
- **怎么用**：每次调用 OpenCode Go 生成早报、周复盘或卡壳拆解时，注入最多 5–8 条活跃记忆摘要，让对话越来越贴合你的实际节奏。
- **用户控制权**：在 L3「习惯记忆面板」中全部明文展示，支持用户**手动新增、修改、禁用或清空任意记忆条目**。
- **正向彩蛋解锁**：累计完成 10 / 50 / 100 个任务或达成周目标时，解锁宠物限定小道具（如小墨镜、像素咖啡杯、小皇冠）或隐藏待机彩蛋，**无任何倒扣或惩罚**。

---

## 4. 场景感知与宠物状态机设计

### 4.1 空间锚点判定逻辑（智能伴随 + 可手动钉住）
宠物位置由 `AnchorCoordinator` 统一计算，遵循**「用户手动优先，自动避让遮挡」**原则：

1. **钉住模式（Pinned Mode）**：
   - 用户手动将宠物拖放到桌面任意角落（非窗口边）且处于钉住态时，宠物锁定在该屏幕相对坐标，**不随窗口切换位移**，但依然会根据前台 App 改变自身的动作与表情（如看视频时自己掏出像素爆米花）。
2. **智能伴随模式（Smart Follow Mode，默认）**：
   - 切换当前活跃窗口或切换 macOS Space 时，读取目标窗口的 `AXUIElement` 边界矩形 `CGRect`：
     - **窗口顶栏锚点**：默认停靠在活跃窗口顶栏右上角内偏左（严格避让窗口左上角红黄绿交通灯按钮、最大化全屏按钮及窗口标题文字区域）；若窗口顶栏高度不足或被遮挡，自动退避到窗口右侧边或屏幕右下/右上安全角。
     - **屏幕侧边探头**：靠到屏幕最左/最右边缘 `≤ 12px` 时，自动切换为「侧边探头」半身贴边姿态，最小化占用空间。
     - **Dock 上沿坐姿**：拖放到 Dock 区域上方边界时，自动吸附在 Dock 顶边沿坐下。
   - 当切换回纯桌面（Finder 无窗或全最小化）时，平滑滑回用户上次偏好的桌面停驻点。

### 4.2 前台 App 分类映射表
仅通过 `NSWorkspace.shared.frontmostApplication` 获取 Bundle ID 与应用名（**绝不录屏、绝不读取屏幕画面内容**），映射为 7 类场景态：

| 场景类别 | 典型 Bundle ID / App 示例 | 宠物默认陪伴动作 | 提醒与打扰策略 |
| :--- | :--- | :--- | :--- |
| **`coding`**（开发/终端） | Xcode, VS Code, Cursor, Antigravity, Terminal, iTerm2, Warp | 戴小眼镜/敲小键盘/像素屏闪绿字陪跑 | 严格执行输入停顿检测，不打断连续编码 |
| **`browser`**（浏览检索） | Safari, Chrome, Arc, Edge | 趴窗口顶栏左右张望、翻小书本 | 正常择机提醒 |
| **`writing`**（写作/笔记） | Obsidian, Notion, Pages, Notes, Word | 拿小铅笔记录/托腮思考 | 监测打字停顿 `≥ 4s` 才允许轻推气泡 |
| **`chat`**（即时通讯） | 飞书/Lark, 微信, Slack, Discord, Messages | 蹲坐摇尾巴、偶尔冒小气泡图标 | 正常择机提醒 |
| **`media`**（影音娱乐） | YouTube(网页全屏判断), QuickTime, IINA, Bilibili, Music, Spotify | 若在播音/看视频且全屏，缩到角落捧爆米花或听歌摇头 | 全屏播放时自动开启静音勿扰，仅保留静默徽标 |
| **`meeting`**（会议/演示） | Zoom, 腾讯会议, 飞书会议, Keynote 播放态 | 安静闭嘴戴耳机/举“请勿打扰”小牌 | 强制静默，暂存所有普通提醒待会议结束汇总 |
| **`idle`**（桌面/休眠前） | Finder 无前景窗 / 长时间无键鼠操作 `> 5min` | 打哈欠、伸懒腰、趴下睡觉呼吸 | 适合弹出午后轻推或晚间结算入口 |

### 4.3 宠物动画状态机与优先级仲裁

当多个事件同时触发时，严格按**从高到低 6 级优先级**仲裁当前播放的动画状态：

```mermaid
stateDiagram-v2
    [*] --> Idle
    state "优先级 1: 强提醒 / 突发系统反馈" as P1
    state "优先级 2: 用户物理拖拽 (Dragging)" as P2
    state "优先级 3: 即时鼠标与完成交互 (Hover/Poke/Pet/Celebrate)" as P3
    state "优先级 4: 专注计时陪跑 (FocusMode)" as P4
    state "优先级 5: 任务负载与勿扰状态 (Overload/DND/Sleep)" as P5
    state "优先级 6: 前台 App 场景陪伴 (AppContext)" as P6

    P1 --> P2: 拖拽接管
    P2 --> P6: 松手落地回弹后回归场景态
    P3 --> P6: 互动动画播完 (1.5s~3s) 自动恢复
    P4 --> P3: 互动打断后恢复陪跑
    P5 --> P6: 勿扰结束恢复
```

- **单次动作（One-Shot）与循环态（Loop）分离**：例如「勾选任务庆祝（`celebrate`）」「被摸头（`happy`）」「落地回弹（`land`）」属于 One-Shot 动作，播放固定时长后自动回落到当前最高优先级的 Loop 态（如 `focus` 或 `coding`）。

---

## 5. OpenCode Go AI 副驾集成规范

### 5.1 接口接入与安全存储
- **协议兼容**：OpenCode Go 提供标准 OpenAI-compatible（`/v1/chat/completions`）及 Anthropic-compatible（`/v1/messages`）接口。V1 默认采用 OpenAI-compatible REST 客户端封装，配置项包括：
  - `baseURL`：默认预设 OpenCode Go 官方端点，允许用户自定义兼容中转地址。
  - `apiKey`：**强制存储于 macOS Keychain**（`SecItemAdd` / `SecItemCopyMatching`），绝不明文写入 UserDefaults、plist 或数据库。
  - `modelId`：支持填写或切换 OpenCode Go 订阅包含的模型（如 DeepSeek、Qwen、GLM、Claude、GPT 系列等），并分设「快速解析模型（低延迟）」与「深度复盘模型（高质量）」。

### 5.2 Prompt 四层结构
所有请求统一由 `PromptBuilder` 组装为 4 个结构化片段，确保人设统一且 Token 极省：
1. **系统基础约束层**：规定严格输出 JSON（Structured Output）、禁止虚构任务 ID、保持中文自然口语且字数受控（气泡文案 ≤ 45 字）。
2. **性格风格层**：注入当前选定的 `PersonaConfig`（温柔陪伴 / 元气可爱 / 毒舌鞭策 / 冷静极简 / 用户自定义 Prompt）。
3. **轻度习惯记忆层**：注入本机精简后的 `HabitMemoryItem` Top N 摘要（仅在排期、拆解、复盘和暖心对话时携带，快记单条解析可省略以换取最低延迟）。
4. **实时上下文层**：当前时间（含星期几）、今日已完成/未完成任务精简列表、当前前台 App 类别、用户刚刚输入的内容。

### 5.3 核心 JSON 输出 Schema（4 类核心调用）

#### ① `TaskParseResult`（快记栏自然语言录入解析）
```json
{
  "action": "create_tasks",
  "tasks": [
    {
      "title": "健身（带水杯）",
      "category": "recurring",
      "dueAt": null,
      "scheduledStart": "2026-12-02T20:00:00+08:00",
      "recurrence": { "frequency": "weekly", "weekdays": [3], "targetCount": 1 },
      "priority": "medium",
      "estimatedMinutes": 60,
      "isHardDeadline": false,
      "tags": ["健康"]
    }
  ],
  "petAck": "记好啦，每周三晚上八点提醒你去健身，别忘带水杯！"
}
```

#### ② `CoPilotProposal`（AI 副驾主动提议：过载重排 / 卡壳拆解 / 晚间顺延）
> **铁律**：返回后仅渲染为“确认卡片”，必须用户点击确认才写入数据库变更。
```json
{
  "proposalType": "split_stalled_task",
  "targetTaskId": "uuid-1234",
  "reason": "“整理季度汇报大纲”已经顺延 2 天了，先做 10 分钟热身会轻松很多。",
  "suggestedSubtasks": [
    "新建文档并列出 3 个核心小标题（5分钟）",
    "从上周周报里复制 2 组数据贴进去（5分钟）"
  ],
  "petMood": "encourage"
}
```

#### ③ `ReminderCopyResult`（人性化提醒文案生成）
```json
{
  "message": "刚切出终端喘口气吧？3 点的周报还有 15 分钟截止咯。",
  "petMood": "remind_gentle",
  "suggestedAction": "start_now"
}
```

#### ④ `WeeklyReviewResult`（周日 AI 复盘与习惯记忆更新建议）
```json
{
  "summary": "本周完成了 18/22 件事，周二和周四效率最高。",
  "highlights": ["连续 3 次按时完成运动", "临时杂事当天清零率 90%"],
  "bottleneck": "超过 45 分钟的文档任务容易推迟到晚上。",
  "nextWeekAdvice": "建议把大块写作放在上午 10 点前，录入时顺手拆成 2 步。",
  "memoryCandidates": [
    { "content": "周二、周四上午产出最高，大型写作任务放在 10:00 前更容易启动", "confidence": 0.82 }
  ]
}
```

### 5.4 离线与异常降级策略
- **网络断开 / API Key 未配置 / 请求超时（> 5s）**：
  - **录入**：无缝降级为本地 `NSDataDetector` + 中文时间/周期正则解析器（支持识别“今天/明天/后天/下周X/每周X/每天/几点/紧急”）。
  - **提醒文案**：从本地按性格分类的离线句库模板中随机抽取（带任务标题与剩余时间插槽），确保桌宠永远不会“哑巴”或报错弹窗打扰用户。

---

## 6. 标准 `.petpack` 宠物包规范

为支撑后续像参考图那样的本地宠物库与自由换肤扩展，定义纯文件夹结构的 `.petpack` 资源规范：

### 6.1 目录结构
```text
nukey-tv.petpack/
├── manifest.json          # 宠物元数据、网格尺寸、锚点偏移与动作帧率配置
├── preview.png            # 宠物库列表缩略图（如 64x64 像素静态图）
├── sprites/
│   ├── idle.png           # 横向雪碧图（Sprite Sheet）或序列帧目录
│   ├── hover.png
│   ├── walk.png
│   ├── sit_edge.png       # 趴窗口沿 / Dock 坐姿
│   ├── peek_side.png      # 屏幕侧边探头
│   ├── coding.png         # 陪写代码态
│   ├── focus.png          # 专注陪跑态
│   ├── drag.png           # 被拎起晃脚
│   ├── happy.png          # 被摸头/庆祝
│   ├── remind.png         # 提醒举牌/挥手
│   └── sleep.png          # 休眠/勿扰打盹
└── badges/                # 可选自定义头顶像素小图标（不提供则用系统默认像素徽标）
```

### 6.2 `manifest.json` 示例 Schema
```json
{
  "schemaVersion": 1,
  "id": "nukey-tv",
  "name": "Nukey",
  "author": "Official",
  "version": "1.0.0",
  "description": "一只在桌面陪你写代码和管任务的复古像素小电视",
  "frameSize": { "width": 64, "height": 64 },
  "defaultScale": 1.0,
  "anchor": {
    "bottomOffset": 4,
    "headBadgeOffset": { "x": 0, "y": -8 },
    "bubbleOriginOffset": { "x": 0, "y": -12 }
  },
  "states": {
    "idle": { "sheet": "sprites/idle.png", "frames": 6, "fps": 6, "loop": true },
    "hover": { "sheet": "sprites/hover.png", "frames": 4, "fps": 8, "loop": true },
    "drag": { "sheet": "sprites/drag.png", "frames": 4, "fps": 10, "loop": true },
    "happy": { "sheet": "sprites/happy.png", "frames": 6, "fps": 10, "loop": false },
    "remind": { "sheet": "sprites/remind.png", "frames": 4, "fps": 8, "loop": true },
    "coding": { "sheet": "sprites/coding.png", "frames": 6, "fps": 6, "loop": true },
    "sleep": { "sheet": "sprites/sleep.png", "frames": 4, "fps": 3, "loop": true }
  }
}
```

### 6.3 状态回退表（Fallback Matrix）
第三方或自制 `.petpack` **只需提供 4 个核心必选状态**（`idle`、`drag`、`happy`、`remind`）即可正常导入运行，其余精细场景动作缺失时自动按以下映射优雅回退：

| 缺失状态 | 第一回退 | 最终兜底 |
| :--- | :--- | :--- |
| `coding` / `writing` / `focus` | `idle` + 头顶叠加像素键盘/闪电徽标 | `idle` |
| `sit_edge` / `peek_side` / `browser` | `idle`（微调裁剪或位置贴合） | `idle` |
| `sleep` / `media` | `idle`（降帧率 0.5x + 头顶 `💤` 像素图标） | `idle` |
| `celebrate` / `poke` | `happy` + 程序弹簧放大弹跳动画 | `idle` + 弹性动画 |
| `hover` | `idle` + 程序 1.05x 轻微上浮微光 | `idle` |

---

## 7. macOS 原生 Swift 技术架构

### 7.1 推荐工程目录结构
```text
PetTaskApp/
├── App/
│   ├── PetTaskApp.swift              # 入口、MenuBarExtra、生命周期协调
│   └── AppCoordinator.swift          # 全局依赖注入与各引擎唤醒协调
├── PetEngine/
│   ├── PetPanelController.swift      # 透明无边框 NSPanel + Alpha 像素命中测试
│   ├── BubblePanelController.swift   # 非抢焦漫画气泡面板
│   ├── PetAnimationEngine.swift      # Sprite Sheet 切片、Nearest-Neighbor 渲染、15fps 视线跟踪与弹簧物理
│   ├── PetStateMachine.swift         # 6 级优先级状态仲裁
│   └── PetPackLoader.swift           # .petpack 解析、校验与回退表处理
├── ContextObserver/
│   ├── FrontmostAppObserver.swift    # NSWorkspace 前台应用与 Space 切换监听
│   ├── WindowTracker.swift           # AXUIElement + CGWindowList 窗口矩形与全屏探测
│   ├── AnchorCoordinator.swift       # 窗口顶栏避让、边缘吸附与钉住态坐标管理
│   └── ActivityIdleDetector.swift    # CGEventSource 键盘/鼠标输入节奏停顿检测
├── ReminderEngine/
│   ├── ReminderScheduler.swift       # 定时队列与早/午/晚/周节奏锚点
│   ├── SmartNudgeGate.swift          # 择机轻推状态门控 + 系统通知兜底
│   └── FocusTimerService.swift       # 专注计时与陪跑状态广播
├── AIService/
│   ├── OpenCodeGoClient.swift        # OpenAI-compatible HTTP 客户端 + Keychain 读取
│   ├── PromptBuilder.swift           # 4 层 Prompt 组装
│   ├── LocalFallbackParser.swift     # 离线中文日期/周期正则 + NSDataDetector 兜底
│   └── CoPilotAnalyzer.swift         # 异步录入增强、过载检测、拆解与周复盘服务
├── Storage/
│   ├── Models.swift                  # SwiftData 实体模型定义
│   ├── KeychainHelper.swift          # Security.framework 密钥存取封装
│   └── ExportService.swift           # 本地 JSON / Markdown 一键导出备份
└── UI/
    ├── QuickCapturePanel/            # L2 类 Spotlight 全局快记栏（含 GlobalHotkeyManager）
    ├── TodayPopover/                 # L2 单击宠物今日任务卡片
    └── MainWindow/                   # L3 今日/本周视图、AI 复盘记忆、宠物库、设置页
```

### 7.2 关键原生 API 实现要点
1. **绝对不抢焦点面板（`NSPanel`）**：
   - 宠物与气泡窗口使用 `NSPanel` 子类，设置 `styleMask = [.borderless, .nonactivatingPanel]`，`isFloatingPanel = true`，`becomesKeyOnlyIfNeeded = false`，确保点击气泡按钮或宠物时**不把当前正在使用的编辑器/浏览器切走焦点**（仅快记栏和带文本编辑的卡片在用户主动输入时临时允许成为 Key Window）。
2. **精准透明点击穿透（Click-through）**：
   - 将宠物 `NSPanel.ignoresMouseEvents` 动态绑定到全局鼠标监听与本地像素命中检测：当光标移动到宠物窗口矩形内时，采样当前帧图像对应坐标的 Alpha 值；若 `alpha < 0.1` 则开启 `ignoresMouseEvents = true` 让点击直达下方桌面或按钮，命中实体像素时设为 `false`。
3. **全局快捷键（Global Hotkey）**：
   - 使用 `Carbon` `RegisterEventHotKey`（或成熟轻量封装如 `KeyboardShortcuts`），无需申请敏感的全局输入监听权限即可稳定拦截 `⌥ + Space`。
4. **窗口坐标与交通灯避让**：
   - 监听 `NSWorkspace.didActivateApplicationNotification` 与 `NSWorkspace.activeSpaceDidChangeNotification`，在获得辅助功能权限后通过 `AXUIElementCopyAttributeValue` 获取活跃窗口 `kAXPositionAttribute` / `kAXSizeAttribute` 及全屏标志；计算顶栏右半区停靠点，自动避开窗口左上角 `0...80px` 的交通灯区域。
5. **开机自启**：使用原生 `SMAppService.mainApp.register()`，无需额外 Helper Target。

### 7.3 本地存储实体模型（SwiftData）
全部持久化于 `~/Library/Application Support/<AppName>/`：

| 实体名 | 核心字段 | 说明 |
| :--- | :--- | :--- |
| **`TaskItem`** | `id`, `title`, `notes`, `bucket` (`inbox`/`today`/`scheduled`), `status` (`todo`/`inProgress`/`done`/`archived`), `priority` (`low`/`medium`/`high`), `dueAt`, `scheduledStart`, `estimatedMinutes`, `isHardDeadline`, `deferCount`, `parentTaskId`, `tags`, `createdAt`, `completedAt` | 核心任务实体，支持子任务拆解与延期计数（`deferCount` 用于触发 AI 卡壳拆解建议） |
| **`RecurrenceRule`** | `id`, `taskTemplateId`, `frequency` (`daily`/`weekly`), `weekdays` (`[Int]`), `targetCountPerWeek`, `preferredTimeOfDay`, `isActive` | 每日与每周循环规则（既支持固定星期几，也支持每周 N 次计数目标） |
| **`TaskCompletionLog`** | `id`, `taskId`, `completedAt`, `actualDurationMin`, `source` (`card`/`bubble`/`shortcut`) | 完成流水日志，用于周统计、里程碑彩蛋解锁与习惯分析 |
| **`ReminderEvent`** | `id`, `taskId`, `type` (`morning`/`preReminder`/`due`/`nudge`/`evening`/`weekly`), `scheduledAt`, `deliveredAt`, `userResponse` | 提醒调度与用户响应记录，防重复弹窗 |
| **`HabitMemoryItem`** | `id`, `category` (`peakHours`/`procrastination`/`preference`), `content`, `confidence`, `isEnabled`, `updatedAt` | 轻度本地习惯记忆，用户在 L3 面板完全可见、可改、可删 |
| **`CoPilotProposal`** | `id`, `proposalType`, `targetTaskIds`, `reason`, `payloadJSON`, `status` (`pending`/`accepted`/`dismissed`), `createdAt` | AI 副驾提议队列，确保所有非录入类修改先提议后确认 |
| **`PersonaConfig`** | `id`, `name`, `presetType`, `systemPrompt`, `nudgeFrequency`, `isSelected` | 宠物性格配置，与皮肤解耦 |
| **`AppSettings`** | `selectedPetId`, `petScale`, `isPinned`, `pinnedScreenId`, `pinnedNormalizedPoint`, `themeMode`, `quickCaptureShortcut`, `doubleClickAction`, `dndUntil`, `morningBriefTime`, `eveningReviewTime`, `openCodeBaseURL`, `openCodeModelId` | 全局偏好与外观设置 |

---

## 8. 权限、隐私与分发工程注意事项

### 8.1 macOS 权限清单与无压力降级
| 权限 | 用途 | 缺失时降级方案 |
| :--- | :--- | :--- |
| **辅助功能（Accessibility）** | 仅用于读取当前活跃窗口的 `AXUIElement` 位置与全屏状态，以实现“趴在窗口顶栏” | **优雅降级**：无需强制弹窗拦截；未授权时宠物仍可通过 `NSWorkspace` 感知前台 App 类型并做动作变化，位置退化为「屏幕边缘/桌面固定锚点模式」，在设置页提供一键跳转授权引导 |
| **通知权限（Notifications）** | 仅作为硬截止任务且用户离开未回应气泡时的系统兜底 | 主提醒走桌面宠物自有气泡，不依赖系统通知权限即可工作 |
| **屏幕录制（Screen Recording）** | **不需要！** | 本产品明确不截屏、不录屏、不读取网页/文档内部文本 |

### 8.2 分发与性能预算
- **分发方式建议**：由于 `AXUIElement` 跨应用窗口位置追踪与 Mac App Store 沙盒（App Sandbox）机制冲突，建议采用 **Apple Developer ID 独立签名 + 公证（Notarization）** 打包 `.dmg` 分发（配合 Sparkle 做静默增量更新）。
- **性能与电量红线**：
  - 静态待机时仅按当前动画实际帧率（如 `4–6 fps`）重绘，**禁止 60fps 空转刷新**；
  - 全局鼠标视线追踪限制在 `15–20 fps` 并仅在指针真实移动时计算；
  - 目标资源占用：**空闲 CPU < 1–2%，常驻内存 < 60MB**。

---

## 9. 分期研发路线图（V1 → V2 → V3）与验收标准

### V1：最小完整闭环（MVP）
**核心目标**：跑通「极速录入 → AI 解析 → 桌宠陪伴与交互 → 择机提醒 → 今日卡片闭环」。
- **交付范围**：
  - 透明点击穿透 `NSPanel` 桌宠 + 尺寸缩放（S/M/L + 滑块 + `⌘ + 滚轮`）+ 拖拽吸附与钉住态。
  - Built-in 1 只原创像素宠物（含核心状态 + 鼠标视线追踪/悬停/单击/双击摸头/拖拽/庆祝动作）。
  - 全局快捷键 `⌥ + Space` 快记栏（自然语言秒存 + `?` 问 AI + 基础 `/` 指令）。
  - 单击展开「今日任务卡片」（今日定时 + 临时收件箱 + 每周循环展示 + 勾选庆祝/推迟）。
  - OpenCode Go 接入（Keychain 配置 + 任务异步解析 + 副驾建议 + 离线正则兜底）。
  - 基础 `NSWorkspace` 前台 App 分类感知与择机轻推气泡。
- **V1 验收标准**：
  1. 在任意全屏或非全屏 App 中按 `⌥ + Space` 能在 `100ms` 内弹出快记框，输入中文任务按回车后 `50ms` 内入库关闭，随后后台自动补全时间/周期标签。
  2. 宠物透明区域点击 100% 穿透到底层应用按钮；单击宠物弹出今日卡片且点击外部自动收起；拖拽到角落进入钉住态不再乱跑。
  3. 连续快速打字时普通提醒自动延迟至停顿后弹出，弹出气泡绝不抢占当前编辑器键盘焦点。
  4. 断开网络时录入、提醒和鼠标互动仍能正常工作，不崩溃、不弹窗报错。

### V2：深化情感、周规划与全场景感知
- **交付范围**：
  - L3 完整「本周视图」与每日/每周循环任务深度管理（含本周次数目标进度）。
  - 完整 `AXUIElement` 窗口顶栏避让吸附 + Dock 吸附 + 屏幕侧边探头。
  - 晨间开场、午后卡壳拆解、晚间一键结算与周日 AI 复盘面板 + 可编辑本地习惯记忆。
  - 专注计时陪跑模式（`/focus`）与任务里程碑像素小道具解锁。
  - 补全第 2 只差异化风格内置宠物及丰富性格 Preset。

### V3：宠物库生态与可扩展性
- **交付范围**：
  - L3 搜索式双列宠物库 UI（参照参考图），支持本地导入社区或自制 `.petpack` 文件夹并实时预览校验。
  - 本地 JSON / Markdown 日报周报一键导出备份。
  - 更多情绪彩蛋、可拓展的苹果生态轻联动（如可选单向导入 Apple Calendar 日程作为只读冲突参考）。

---

## 10. 进入开发前的最后确认清单

在正式建立 Xcode 工程并写第一行 Swift 代码前，只需敲定以下 3 个轻量命名与素材细节：
1. **应用名称**：例如暂定 `DeskBuddy` / `PixyTask` / `NukeyTask`（决定工程名与默认存储目录名）。
2. **V1 首批内置宠物形象**：准备由哪 1–2 只像素角色打头阵（例如：复古像素小电脑 + 小水豚/小猫咪，或提供你手头已有的参考精灵图）。
3. **默认全局快捷键偏好**：是否采用推荐的 `⌥ + Space`（避开 Spotlight 冲突）？
