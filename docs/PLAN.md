# QuietTranslate 四阶段重塑开发计划（P0 – P3）

制定日期：2026-11-28。本文档记录 P0–P3 四个阶段的完整产品设计、技术方案、交互契约与验收清单。实施基线与历史背景见 [HANDOFF.md](HANDOFF.md)，协作约束见 [AGENTS.md](../AGENTS.md)。

## 1. 目标概述

在不违背 QuietTranslate「**原生 macOS · 轻量 · 本地优先 · 不打断工作流**」核心原则、且零新增第三方依赖的前提下，通过四个渐进阶段（P0–P3），将当前“网页双栏弹窗”形态的 QuietTranslate 全面进化为高度契合 macOS 原生气质的桌面精密工具：

- **P0（核心信任修复）**：修复划词浮层第二次后不跟随选区、钉住后无法连续划词、中英混合/日文语言误判、音标失败误触发整段重译 4 个高频硬伤。
- **P1（灵魂与视觉重塑）**：将「划词翻译」独立为贴近选区的**极简单栏阅读透镜**，为「输入翻译」瘦身去冗余 Chrome，落地 **Light / Dark Celadon（宣纸青瓷 / 松烟墨玉）双色语义体系 + 原生毛玻璃材质**与细腻微动效。
- **P2（键盘肌肉记忆与 LLM 智能）**：消除翻译后抢走输入焦点的痛点，补齐全键盘工作流（`⌘Return` 复制并关闭、`⌘1–9` / `⇧Tab` 瞬切引擎、一键回译），引入**单词/短语词典态 Prompt**、输入模式**静默语境**、译文英文音标及系统 `.premium`/`.enhanced` 高质量语音优选。
- **P3（零挫败设置与自由度）**：利用既有 `/models` 接口实现模型下拉自动发现与快捷服务模板（不预置任何已保存服务），实现可录制全局快捷键、辅助功能实时状态监测、在线音标隐私开关与设置窗口瘦身。

## 2. 已确认的关键设计决策

以下 3 项交互契约已于 2026-11-28 确认定稿，作为 P0–P3 实施基线：

1. **划词浮层已显示时，再按 `⌥D` 的行为（已选定方案 A）**
   - **已钉住**：按 `⌥D` 始终在当前位置原位刷新新选区译文，不移动窗口。
   - **未钉住**：按 `⌥D` 时先尝试读取前台新选区；若选区非空且与当前原文不同，直接刷新翻译并移动至新选区附近；若选区为空、与当前原文相同或取词失败，则收起浮层。
2. **输入模式焦点与快捷复制键位（已选定方案 A）**
   - 移除翻译完成后自动抢走输入焦点的机制，键盘焦点始终留在原文编辑器。
   - `Return` 提交翻译；`⇧Return` / `⌥Return` 换行；**`⌘Return` 复制当前译文并关闭窗口自动恢复原应用焦点**（尚无译文时退化为提交翻译）；`⌘⇧C` 复制当前译文并保持窗口打开。
3. **英文单词/短语“词典态”输出格式（已选定方案 A）**
   - 满足单词/短语条件且译为简体中文时，默认显示词性、最多 3 条核心释义及 1 句目标语言例句。
   - 设置页提供“单词/短语使用词典释义模式”独立开关，关闭后回退纯直译。

Claude Design 定稿保留透镜的单行灰色原文。钉住、复制、展开和关闭按钮在指针进入操作区时渐显，并支持通过键盘聚焦访问。工作台只在悬停提示中说明提交和换行键位，引擎快捷键角标仅在工作台显示。用户可在“通用与隐私”选择系统朗读语音。[设计稿](https://claude.ai/artifact/Rip73FkckaBRvmYYC1CLpg)

## 3. 整体架构演进

```mermaid
flowchart LR
    subgraph Entry["全局入口 (main.swift / HotKey.swift)"]
        HK1["划词快捷键 (默认 ⌥D，可录制)"]
        HK2["输入快捷键 (默认 ⌥T，可录制)"]
    end

    subgraph Modes["双形态窗口架构"]
        Lens["SelectionLensView<br/>紧凑单栏近选区透镜<br/>380pt 宽 · 高度自适应"]
        Work["InputWorkbenchView「砚」<br/>单栏 · 宽 600pt · 高 150–480pt 随内容<br/>译文为主 · 控件悬停渐显 · 键盘流优先"]
    end

    subgraph Core["智能与数据层"]
        Model["TranslationModel<br/>独立音标重试 · 回译 · 语境"]
        Dir["Direction.target<br/>NLLanguageRecognizer + 假名/占比"]
        Trans["Translator<br/>词典态/译文态 Prompt + /models 发现"]
        Speech["SpeechPlayer<br/>Premium/Enhanced 语音优选"]
        Theme["Theme.swift<br/>Light/Dark Celadon + NSVisualEffectView"]
    end

    HK1 --> Lens
    Lens -- "展开编辑 / 失败引导" --> Work
    HK2 --> Work
    Lens & Work --> Model
    Lens & Work --> Theme
    Model --> Dir & Trans & Speech
```

## 4. 分阶段实施详情

### 阶段 P0：核心信任修复

本阶段仅做精准逻辑修复，不改变主视觉结构，确保底座行为 100% 可信。

| 文件 | 变更类型 | 核心改动 |
| --- | --- | --- |
| `Sources/QuietTranslate/main.swift` | MODIFY | 修复划词跟手定位：未钉住时每次划词都依据选区 `rect ?? NSEvent.mouseLocation` 重新定位并 `clamp` 至屏幕可见区，不再被 `setFrameUsingName` 死锁旧坐标；已钉住时按 `⌥D` 直接 `runSelection(preservePin: true)` 原位刷新新选区译文；未钉住且浮层已显示时按 `⌥D` 执行智能刷新（新选区文本不同则刷新并移至新选区，相同/为空/失败则收起）。 |
| `Sources/QuietTranslate/Settings.swift` | MODIFY | `Direction.target(for:)` 引入 `NaturalLanguage`（`NLLanguageRecognizer`），先识别日文假名/韩文谚文直译中文，再以主导语言 + 短词汉字/拉丁字符占比判断，彻底解决英文夹汉字和日文误判。 |
| `Sources/QuietTranslate/Model.swift` | MODIFY | 新增独立的 `retryPhonetics()` 与 `cancelPhonetics()`；单引擎 `cancel(_:)` 不再连带取消音标任务；`reset(preservingPin:)` 支持钉住态无闪烁刷新。 |
| `Sources/QuietTranslate/Views.swift` | MODIFY | 音标区失败图标改为独立可点击重试按钮（带 `PointerCursor`）；移除译文区底部栏因音标失败触发整段 `m.retry(result.id)` 的逻辑。 |

### 阶段 P1：双形态分离 + 去冗余 Chrome + 深浅青瓷毛玻璃

本阶段拆分超长 `Views.swift`（当前 1097 行）为清晰模块，重塑划词与输入的视觉和交互质感。

| 文件 | 变更类型 | 核心改动 |
| --- | --- | --- |
| `Sources/QuietTranslate/Theme.swift` | NEW | 定义 Light Celadon（宣纸青瓷）与 Dark Celadon（松烟墨玉）动态 `NSColor` 语义色板（含暗色 `0.5pt` 内高光描边）；封装原生 `NSVisualEffectView`（`.popover` + `.behindWindow` + `.active`）毛玻璃背景；迁移共用 `PointerCursor`、`PanelControlFeedback`、`WindowDragArea`；修正 `WindowResizeHandle` 光标为标准对角缩放游标（按钮与菜单继续严格保留 `NSCursor.pointingHand`）。 |
| `Sources/QuietTranslate/SelectionLensView.swift` | NEW | 实现划词专属「极简阅读透镜」：默认单栏无原文大框、无标题栏，宽 `380pt`、高度在 `104pt–420pt` 自适应贴合内容；英文单词/短语态顶部紧凑展示“词头 + `/美式IPA/` + 美音朗读”；提供“展开编辑”按钮平滑切至双栏工作台。 |
| `Sources/QuietTranslate/Views.swift` | MODIFY | 移除 `.environment(\.colorScheme, .light)` 实现原生深浅色适配；砍掉 36px 品牌标题栏、“原文/译文”标签、左下角常驻换行提示和右下角常驻模型 ID（模型 ID 迁入引擎 Tab Tooltip）；输入窗口瘦身至 `680×300`（最小 `560×240`）；统一左右 `16pt` 字号与 `6pt` 行距实现第一行光学基线齐平；取消 4→5 词 `28pt↔17pt` 跳崖字号变化；移除强制隐藏滚动条的 `HiddenScrollers`，改用原生自动滚动条 + 上下轻度渐隐遮罩。 |
| `Sources/QuietTranslate/main.swift` | MODIFY | `selPanel` 挂载 `SelectionLensView` 并支持透镜态高度自适应与展开态尺寸切换；面板进出场增加 `150ms` 淡入微动效（遵循系统 `accessibilityReduceMotion`）。 |

### 阶段 P2：键盘肌肉记忆与 LLM 智能核心

| 文件 | 变更类型 | 核心改动 |
| --- | --- | --- |
| `Sources/QuietTranslate/Views.swift` & `main.swift` | MODIFY | 移除 `CopyFocusTracker` 自动抢占输入框焦点的逻辑，确保随时可继续改字/输入；统一实现全键盘工作流（均保护 `hasMarkedText()` 中文输入法组合态）：`Return` 翻译、`⇧Return`/`⌥Return` 换行、`⌘Return` 复制并关闭切回原应用、`⌘⇧C` 复制并保持打开、`⌘1–9`/`⇧Tab` 瞬切引擎、`⌘E` 透镜展开或工作台一键回译、`⌥S`/`⌥⇧S` 朗读原文与译文。 |
| `Sources/QuietTranslate/Translator.swift` | MODIFY | 保留 `stream(_:direction:engine:)` 签名兼容既有脚本，内部支持 `style: TranslationStyle`（默认/简洁/书面/技术）与 `dictionaryMode: Bool`；当输入为英文单词/短语且译为中文时自动启用精简词典 Prompt（词性 + 核心释义 + 可选短例句），句子/段落保持纯净直译。 |
| `Sources/QuietTranslate/Model.swift` | MODIFY | 新增 `style: TranslationStyle`、`swapTranslationToSource()`（一键回译）及译文英文音标 `outputPhonetics`（中译英结果为英文单词/短语时同样查显美式 IPA）。 |
| `Sources/QuietTranslate/Speech.swift` | MODIFY | 新增 `bestVoice(for:)`，遍历系统已安装语音并按 `.premium` > `.enhanced` > `.default` 优选自然神经语音。 |

### 阶段 P3：设置页重塑、模型自动发现、自定义快捷键与隐私控制

| 文件 | 变更类型 | 核心改动 |
| --- | --- | --- |
| `Sources/QuietTranslate/Translator.swift` | MODIFY | 新增 `fetchModels(_:keyOverride:)` 复用 `GET /models` 返回完整去重排序的模型 ID 列表，`check(_:)` 复用该方法。 |
| `Sources/QuietTranslate/HotKey.swift` | MODIFY | 新增 `unregister()` / `deinit` 支持运行时动态卸载与重绑全局快捷键，无需重启应用；新增 `HotKeyBinding: Codable, Equatable` 及可读键位显示。 |
| `Sources/QuietTranslate/Settings.swift` | MODIFY | 新增 `GeneralPreferences`（独立 `UserDefaults` 存储，零破坏旧引擎配置与 Keychain 凭据）：`onlinePhoneticsEnabled`（在线音标开关，默认开启）、`dictionaryModeEnabled`（单词词典态开关，默认开启）、`selectionHotKey`、`inputHotKey`。 |
| `Sources/QuietTranslate/SettingsView.swift` | NEW | 从 `Views.swift` 独立拆出并瘦身至 `660×540`（侧栏 `156pt`）；新增“添加引擎”空白草稿快捷模板（Ollama / LM Studio / OpenAI 兼容 / 自定义，严格不预置已保存服务）；模型输入框集成 `/models` 自动发现下拉选择器；实现原生快捷键录制器 `HotKeyRecorder`（含冲突提示与恢复默认）；实时展示辅助功能权限状态并在应用激活时自动刷新；新增通用隐私开关。 |
| `Sources/QuietTranslate/main.swift` | MODIFY | 监听设置变更通知，热重载全局快捷键并动态更新菜单栏快捷键提示文案。 |

## 5. 风险控制与兼容性保护

- **数据与密钥保护**：`EnginePreferences` 编解码格式与钥匙串账户名保持 100% 兼容，不触发用户重新配置或密钥丢失。
- **不预置任何服务**：快捷模板仅在用户点击“添加引擎”时填充未保存草稿，安装包与首次启动仍严格零预置。
- **既有检查脚本兼容**：保持 `scripts/check-{copy,engines,phonetics,selection,speech}.swift` 依赖的核心接口签名兼容。
- **焦点与剪贴板零退化**：划词透镜保持 `.nonactivatingPanel` 与 `becomesKeyOnlyIfNeeded = true`，不抢原应用焦点、不污染剪贴板；输入法组合态下拦截所有快捷键冲突。

## 6. 验证策略

### 常规编译与隔离检查（每阶段完成即可执行）
- `swift build && swift build -c release`
- 依次编译并执行 5 个既有隔离检查脚本：
  - `scripts/check-copy.swift`
  - `scripts/check-engines.swift`
  - `scripts/check-phonetics.swift`
  - `scripts/check-selection.swift`
  - `scripts/check-speech.swift`
- 针对性静态检查：确认无硬编码 `.colorScheme(.light)` 残留、可交互按钮与菜单手形光标完备且禁用态不显示手形、无密钥与翻译原文日志输出。

### 交互验收与 E2E（待验证；执行 E2E 前须先询问用户）
- **P0**：Safari / VS Code / TextEdit 连续划词均跟手定位；钉住后 `⌥D` 原位刷新；英文夹汉字及日文方向准确；离线音标重试不清空已译内容。
- **P1**：深浅色模式青瓷毛玻璃观感与对比度；划词迷你透镜自适应高度与一键展开双栏；输入工作台左右第一行光学基线对齐、无冗余 Chrome、长文本溢出可感知。
- **P2**：翻译完直接打字不丢键；中文输入法回车不误触；`⌘Return` 复制并关闭回原应用；`⌘1/2` 切引擎、`⌘E` 回译；单词词典释义与中译英音标；高质量系统语音生效。
- **P3**：`/models` 模型下拉发现；快捷键录制即时生效；辅助功能实时状态灯；关闭在线音标后零外网请求。
- **文档与产物收尾**：全部验收通过后同步更新 [README.md](../README.md) 与 [HANDOFF.md](HANDOFF.md)。
