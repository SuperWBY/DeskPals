# DeskPals — macOS 原生 AI 桌宠任务助手

> **零摩擦随手记 · 懂眼色的桌面像素与萌宠陪伴 · OpenCode Go AI 任务副驾**

DeskPals 是一款专为 macOS（14+）打造的原生 Swift（AppKit + SwiftUI + SQLite3）桌面宠物任务助手。它既保留了桌面宠物的生命感与细腻互动，又把「每日/每周/临时任务管理」「AI 副驾拆解复盘」和「场景感知防打扰提醒」丝滑融进日常工作流。

![DeskPals 4 Pets Preview](docs/pet-preview.png)

---

## 内置 4 只专属宠物（每只都有独立动作）

| 宠物 | ID | 风格质感 | 专属签名动作一览 |
| :--- | :--- | :--- | :--- |
| **噜噜** | `lulu-capybara` | 3D 软萌潮玩绒面水豚 | 顶橘子待机、挥手比心、戴圆框眼镜敲电脑、拎起悬空保橘子、抛接橘子庆祝、举橙旗提醒、橘子伴睡、吓一跳弹橘子 |
| **肉包** | `roubao` | 写实厚涂翠绿大眼圆猫饼 | 软弹猫饼待机、温柔踩奶、伸爪敲电脑、**拎起变搞笑长条猫**、开心冒星、举金铃铛提醒、白雪团子睡、麻薯 Q 弹 `>ω<` |
| **ZhiZhi** | `zhizhi` | 精致插画琥珀金眼奶牛猫 | **招牌萌系歪头**、招财挥手、戴青色耳机敲代码、拎后颈变飞机耳、跃起扑金星、敲桌铃提醒、黑白牛角包睡、炸毛小跳 |
| **Cache Capy** | `cache-capy` | 复古像素风斜挎包水豚 | 站姿待机、翻邮差包拿卷轴、坐姿绿码终端、拎起紧抱小包、包里蹦金包裹庆祝、**抽火漆红蜡急件提醒**、枕包安睡、护包惊慌 |

---

## 核心特性

- **原生兼容 Hermes / Codex / Petdex 逐帧精灵图集（V1 8×9 & V2 8×11）**
  - **16 方向真实转头追视（V2）**：鼠标在桌面滑动时，宠物按顺时针 22.5° 精确切换 Row 9 / Row 10 朝向帧，如 3D 般真转头看你；静止 2.5 秒后自动回到自然眨眼待机循环。
  - **真实跑跳漫步引擎**：不再只是贴纸平移，切换活跃窗口或在窗口顶栏/Dock 漫步时，真实播放 `running-left` / `running-right` 奔跑帧与 `jumping` 抛物线跳跃动作。
  - **零门槛接入 5,340+ 社区宠物**：自动发现本机 `~/.hermes/pets/`、`~/.codex/pets/`、`~/.petdex/pets/` 已安装宠物，并在应用内「宠物库与性格 → Petdex 在线库」支持搜索与一键下载上桌（含 `噜噜 / lulu-capybara-2`、`肉包 / roubao`、`ZhiZhi / pet-package-zhizhi3-0`、`Cache Capy / cache-capy`、`Nukey / nukey` 等）。
- **类 Spotlight 全局快记栏（默认 `⌥ + K`，设置中可实时切换）**
  - **直接输入回车秒存**：本地 `<50ms` 即时入库 + 停顿 `0.5s` 本地标签预览 + OpenCode Go 后台异步增强（解析时间、每日/每周循环、优先级、标签）。
  - **`? ` AI 副驾问答**：如 `? 今天任务太满了帮我重排`、`? 这周还有什么没完成`。
  - **`/` 轻指令补全**：`/dnd 1h`（勿扰）、`/focus 25m`（专注陪跑）、`/week`（本周工作台）、`/pin`（切换跟随/钉住）、`/size s|m|l`、`/pet`（宠物库）。
- **空间位置 + 前台 App 场景感知（无需录屏权限）**
  - 通过 `NSWorkspace` 与 `AXUIElement` 感知当前前台 App（开发/浏览/写作/聊天/影音/会议/桌面）及切换 Space，自动切换陪跑动作。
  - **智能伴随 + 可手动钉住**：默认停靠活跃窗口顶栏右上安全区（自动避让左上角红黄绿交通灯）、屏幕侧边探头或 Dock 上沿；手动拖到任意角落即进入「钉住模式」。
- **人性化「择机轻推」提醒**
  - 区分普通提醒与硬截止任务：普通提醒会监测键盘输入停顿（3 秒）或切换窗口的间隙才弹出非抢焦漫画气泡（绝不抢编辑器焦点），全屏看视频/开会时自动静默。
  - 气泡内置 `[这就做]` `[再给15m]` `[搞定了]` 一键闭环按钮，点完宠物立刻有对应情绪动画反馈。
- **丰富情感交互与轻度本地记忆（零负罪感）**
  - 支持全局视线微跟随、悬停 `0.8s` 摘要、单击展开今日卡片、双击摸头、来回揉搓撒娇、连戳 4 次彩蛋、拖拽物理摇摆、`⌘ + 滚轮` 缩放（50%–200%）。
  - 绝不设“不打卡就扣分/生病”的惩罚机制；本地习惯记忆全部明文展示，支持用户随时新增、修改或删除。
- **OpenCode Go 副驾与离线兜底**
  - 支持 OpenCode Go 的 OpenAI-compatible（`/v1/chat/completions`）与 Anthropic-compatible（`/v1/messages`）接口，`OPENCODE_API_KEY` 仅存 **macOS Keychain**。
  - 断网或未配 Key 时自动无缝降级为本地中文时间/周期正则解析与性格句库。

---

## 本地构建与运行

### 环境要求
- macOS 14.0+（Apple Silicon 或 Intel）
- Swift 6.0+ / Command Line Tools（无需完整 Xcode）

### 1. 运行核心单元测试
```bash
swift run DeskPalsSelfTest
# 如在完整 Xcode 环境下也可直接运行：
swift test
```

### 2. 打包为 macOS `.app` 并运行
```bash
./scripts/build-app.sh
open build/DeskPals.app
```
启动后，宠物会出现在屏幕右上/活跃窗口顶栏，顶部菜单栏也会出现 🐾 图标。

### 稳定代码签名（避免每次重建都弹钥匙串密码）

`scripts/build-app.sh` **不再使用 ad-hoc 签名**（`codesign -s -` 每次身份都变，钥匙串 ACL 对不上就会反复弹窗）。签名优先级：

1. 环境变量 `DESKPALS_CODESIGN_IDENTITY`（若已设置）
2. 本机已有的 `Apple Development` / `Developer ID Application` / `Apple Distribution` 证书
3. 自动创建并复用本地自签证书 **`DeskPals Local Signing`**（写入登录钥匙串，供后续构建复用）

**一键构建（推荐）：**
```bash
./scripts/build-app.sh
```
首次若需创建本地证书，脚本会优先用 **`/usr/bin/openssl`（LibreSSL）** 导出 macOS 可导入的 PKCS12（非空临时密码）；若 PATH 上是 Homebrew OpenSSL 3+/4，会自动加 `-legacy`（或 SHA1/3DES PBE）以免 `security import` 报 `MAC verification failed`。导入登录钥匙串时系统可能要你输入一次钥匙串密码。之后重建应保持同一签名身份。

说明：本地自签证书在「钥匙串访问」里可能显示未信任，`security find-identity -v` 也可能列不出它；这是正常的。脚本用 **不带 `-v`** 的 `find-identity -p codesigning` 检测，`codesign` 仍可正常签名（Authority=`DeskPals Local Signing`）。

**指定自己的 Apple 证书：**
```bash
export DESKPALS_CODESIGN_IDENTITY="Apple Development: Your Name (TEAMID)"
./scripts/build-app.sh
```

**手动创建本地签名证书（脚本失败时）：** 打开「钥匙串访问」→ 证书助理 → 创建证书，名称填 `DeskPals Local Signing`，证书类型选「代码签名」，勾选「覆盖默认到期」后创建并信任；再跑 `./scripts/build-app.sh`。

Bundle ID 固定为 `com.superwby.deskpals`。API Key 启动后只会读钥匙串一次并缓存在内存；若你取消授权，当次启动不会再弹窗，设置页可点「重试读取钥匙串」。

---

## 自定义 `.petpack` 宠物包规范

你可以在「宠物库与性格 → 导入 `.petpack`」中导入自己的宠物包文件夹。标准结构如下：

```text
my-pet.petpack/
├── manifest.json
├── preview.png
└── sprites/
    ├── idle.png       # 必选
    ├── drag.png       # 必选
    ├── happy.png      # 必选
    ├── remind.png     # 必选
    ├── hover.png      # 可选（缺失自动走 Fallback 回退表）
    ├── coding.png     # 可选
    ├── sleep.png      # 可选
    └── poke.png       # 可选
```

- `manifest.json` 中支持 `"renderMode": "smooth"`（高清插画/3D 顺滑渲染）或 `"renderMode": "pixelated"`（最近邻锐利像素渲染）。
- 详细产品与技术架构设计请参阅 [docs/DESIGN.md](docs/DESIGN.md)。

---

## License

MIT License
