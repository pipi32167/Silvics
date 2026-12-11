# Silvics · feat/issue-108-global-ui 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| 版本 | 0.17.11 |
| commit | 44f2e95（合并提交 dff8345） |
| 验收时间 | 2026-12-11 10:35 CST |
| 环境 | macOS 27 / Debug 构建 / DPR 2 / 默认苔绿浅色主题 |
| 数据 | SILVICS_SEED=1 演示库 28 篇（隔离 DB + vault，/tmp 下） |
| 缓存版本 | SPM SourcePackages 私有副本（cp -cR，未联网） |
| 验收人 | worker |
| 说明 | 报告原件 17 页；图已转 JPEG 并压到最长边 1280 px |

## 结论

通过 12 项，不通过 0 项，待确认 5 项，未覆盖 7 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 笔记宽窗 改前/改后 | 旧路径仍能打开同一篇笔记，新版外壳在两侧栏与标题块上可辨 | 通过 | `artifacts/01-notes-before-after.jpg` |
| 02 | 日记 宽窗 设计对实现 | 日期标题、星期与未完成项、融合/模板、254 pt 侧栏与列表行副信息位置一致 | 待确认 | `artifacts/02-journal-design-vs-impl.jpg` |
| 03 | 待办 宽窗 设计对实现 | 状态、到期日、引用入口紧邻标题；侧栏按状态分组；右栏连接页有反向链接与原文片段 | 待确认 | `artifacts/03-tasks-design-vs-impl.jpg` |
| 04 | 剪藏 宽窗 设计对实现 | 来源行在标题下、原文/编辑正文同排、首个页签为资料且含来源摘要标签 | 待确认 | `artifacts/04-clips-design-vs-impl.jpg` |
| 05 | 快速打开 设计对实现 | 标题、带放大镜的查询框、候选选中态、命中计数与 ↑↓/↩/Esc 键提示都在 | 通过 | `artifacts/05-quickopen-design-vs-impl.jpg` |
| 06 | AI 右栏 带引用 设计对实现 | 引用卡在输入框上方、动作行与输入框同框、框外一行写正文与联网状态与 ⌘↩ | 待确认 | `artifacts/06-ai-design-vs-impl.jpg` |
| 07 | 窄窗 待办 设计对实现 | 窄窗收起侧栏、正文保留标题与元数据、详情改浮层 | 待确认 | `artifacts/07-narrow-design-vs-impl.jpg` |
| 08 | 设置 外观 设计对实现 | 6 项共用导航外观、选中行有勾选与主题色竖线、预览为一张卡片、字段仍是原生控件 | 通过 | `artifacts/08-settings-design-vs-impl.jpg` |
| 09 | 代表表单 补记与新建 | 标题一句、字段标签在控件上方、说明紧随字段、主操作实心在最右 | 通过 | `artifacts/09-forms.jpg` |
| 10 | 窄窗状态矩阵 | 900×560 收起侧栏，标题与元数据、正文列宽仍成立；深色下正文与次要文字可读 | 通过 | `artifacts/10-narrow-states.jpg` |
| 11 | 窄窗详情浮层 | 浮层与宽窗右栏是同一份面板：页签条 54 pt、剪藏首个页签是资料、深色下滑层底色与纸面区分 | 通过 | `artifacts/11-narrow-popovers.jpg` |
| 12 | 细节 2× 标题块与元数据 | 大标题 33 pt 宋体、成熟度与标签在标题下同一左缘、引用入口靠右 | 通过 | `artifacts/12-detail-title-block.jpg` |
| 13 | 细节 2× 剪藏资料页签 | 页签条 54 pt、首个页签是资料且带信息图标、选中态有字重与 2 pt 下划线 | 通过 | `artifacts/13-detail-clip-panel.jpg` |
| 14 | 细节 2× 快速打开底栏 | 左侧写命中数、右侧三组键提示与概念稿一致 | 通过 | `artifacts/14-detail-quickopen-footer.jpg` |
| 15 | 细节 2× AI 输入区 | 引用卡、输入框与动作行同框、框外一行状态与 ⌘↩ | 通过 | `artifacts/15-detail-ai-composer.jpg` |
| 16 | 细节 2× 设置导航选中态 | 选中行同时有勾选、字重与 2 pt 主题色竖线 | 通过 | `artifacts/16-detail-settings-nav.jpg` |
| 17 | 日记日期标题修复 | 固定日期使用正文墨色，显示为静态标题 | 通过 | `artifacts/17-journal-title-before-after.jpg` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 日记大标题颜色 | 标题用正文墨色（#252C29，对纸面 12.8∶1） | 标题按钮 .disabled 后整段变系统灰，实测明显低于 4.5∶1 | 需修复 | `artifacts/02-journal-design-vs-impl.jpg` |
| 待办状态与到期日控件 | 彩色状态胶囊 +「到期 12 月 12 日」文字 | 系统菜单（待办 / 进行中）与分段日期「2026/12/ 6」 | 待确认 | `artifacts/03-tasks-design-vs-impl.jpg` |
| 剪藏资料页字段 | 站点、抓取时间、阅读状态三行 | 另列作者、发布时间、字数、整理模型（均为既有元数据） | 待确认 | `artifacts/13-detail-clip-panel.jpg` |
| 设置字段顺序 | 主题色与外观模式排在正文字段之前 | 实时预览在最上，主题色在正文与面板字段之后 | 待确认 | `artifacts/08-settings-design-vs-impl.jpg` |
| AI 输入区多一行服务商提示 | 引用卡与输入框之间没有其它行 | 多出「还没有可用的对话模型：未选择服务商」（隔离偏好域未配模型时的真实状态） | 待确认 | `artifacts/15-detail-ai-composer.jpg` |
| 补记日期控件 | 单行下拉字段「2026 年 12 月 4 日」 | 系统 DatePicker 分段字段，年份段高亮 | 待确认 | `artifacts/09-forms.jpg` |
| 窄窗配色 | 第 9 页给的是深色窄窗方案 | 默认苔绿浅色；深色另拍（10、11 号图） | 待确认 | `artifacts/07-narrow-design-vs-impl.jpg` |
| 非活跃窗口下的主按钮 | 主操作实心主题色 | 启动即拍时窗口不是 key，系统把 .borderedProminent 降饱和成灰；补记面板用 LaunchServices 启动后拍到实心绿 | 待确认 | `artifacts/09-forms.jpg` |
| 日记大标题颜色（复核） | 日期与可编辑标题使用同一墨色 | 固定日期改用静态标题，移除禁用按钮绘制 | 已修复 | `artifacts/17-journal-title-before-after.jpg` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 快速打开真实键盘 | ↑↓/↩/Esc 只有代码复核与既有单测；离屏通道不能合成键盘事件到 sheet，未录键盘级证据 |
| 侧栏列表 ↑↓ / 回车 | 需要真实焦点与点击；无 TCC 的离屏通道点不到列表，未验证 |
| 中文组字与撤销 | 集成树只跑既有 XCTest（含 IME 用例），未在取证进程里重放拼音与 ⌘Z |
| 同步冲突与同步错误表单 | 本轮禁网、禁同步，未布置冲突演练 |
| 外观之外的 5 个设置分类 | 面板层只改外观页视觉；模型服务、同步、AI、剪藏、关于沿用既有页面 |
| 4 套非苔绿主题 | 只有单测里的对比度断言，没有逐套截图 |
| 剪藏抓取中 / AI 发送失败 | 状态存在性与既有面板可用，但没有逐张对照概念稿第 9 页的状态卡 |

## 复现命令

```bash
git cherry-pick f020c4f baf7c39   # 集成 feat/issue-108-window 与 feat/issue-108-panels
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer && xcodegen generate && xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath .build -clonedSourcePackagesDirPath .build/SourcePackages SYMROOT=$PWD/.build/Build/Products OBJROOT=$PWD/.build/Build/Intermediates CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath .build -clonedSourcePackagesDirPath .build/SourcePackages SYMROOT=$PWD/.build/Build/Products OBJROOT=$PWD/.build/Build/Intermediates CODE_SIGNING_ALLOWED=NO test > /tmp/silvics-108g-test.log 2>&1; /Users/million/.local/bin/xctest-cache-clean.sh -y --kill-orphans
/tmp/silvics-108g/clone.sh && SANDBOX=/tmp/silvics-108g/sb-journal /tmp/silvics-108g/capture.sh journal-wide SILVICS_SEED=1 SILVICS_CAPTURE_FRAME=1 SILVICS_WINDOW_SIZE=1280x800 SILVICS_SHOW=journal
SILVICS_SELFTEST=refined-panel SILVICS_REFINED_PANEL=outline SILVICS_REFINED_OUTLINE_JUMP=背景（其余同 capture.sh，直接跑可执行文件读 stdout）
```

## 证据图

### 01 笔记宽窗 改前/改后

<img src="artifacts/01-notes-before-after.jpg" alt="01-笔记宽窗-改前-改后" width="720">

[原图](artifacts/01-notes-before-after.jpg) · 通过 · 差异 286309 px (27.960%) 区块 12 · 已对齐位移 -1,0 · 判据 旧路径仍能打开同一篇笔记，新版外壳在两侧栏与标题块上可辨

同一演示库、同一 1280×800、默认主题；左侧为显式关掉开关后的旧窗口

### 02 日记 宽窗 设计对实现

<img src="artifacts/02-journal-design-vs-impl.jpg" alt="02-日记-宽窗-设计对实现" width="720">

[原图](artifacts/02-journal-design-vs-impl.jpg) · 待确认 · 判据 日期标题、星期与未完成项、融合/模板、254 pt 侧栏与列表行副信息位置一致

数据与字号不同；概念稿右栏开着大纲，实现默认收起右栏

### 03 待办 宽窗 设计对实现

<img src="artifacts/03-tasks-design-vs-impl.jpg" alt="03-待办-宽窗-设计对实现" width="720">

[原图](artifacts/03-tasks-design-vs-impl.jpg) · 待确认 · 判据 状态、到期日、引用入口紧邻标题；侧栏按状态分组；右栏连接页有反向链接与原文片段

概念稿用彩色状态胶囊，实现沿用系统菜单控件

### 04 剪藏 宽窗 设计对实现

<img src="artifacts/04-clips-design-vs-impl.jpg" alt="04-剪藏-宽窗-设计对实现" width="720">

[原图](artifacts/04-clips-design-vs-impl.jpg) · 待确认 · 判据 来源行在标题下、原文/编辑正文同排、首个页签为资料且含来源摘要标签

实现多列了作者/字数/整理模型等既有字段

### 05 快速打开 设计对实现

<img src="artifacts/05-quickopen-design-vs-impl.jpg" alt="05-快速打开-设计对实现" width="720">

[原图](artifacts/05-quickopen-design-vs-impl.jpg) · 通过 · 判据 标题、带放大镜的查询框、候选选中态、命中计数与 ↑↓/↩/Esc 键提示都在

两侧同宽 567；实现里的候选只有 1 条（查询「稀疏」）

### 06 AI 右栏 带引用 设计对实现

<img src="artifacts/06-ai-design-vs-impl.jpg" alt="06-AI-右栏-带引用-设计对实现" width="720">

[原图](artifacts/06-ai-design-vs-impl.jpg) · 待确认 · 判据 引用卡在输入框上方、动作行与输入框同框、框外一行写正文与联网状态与 ⌘↩

实现多一行「未选择服务商」提示（隔离偏好域没有配置模型）

### 07 窄窗 待办 设计对实现

<img src="artifacts/07-narrow-design-vs-impl.jpg" alt="07-窄窗-待办-设计对实现" width="720">

[原图](artifacts/07-narrow-design-vs-impl.jpg) · 待确认 · 判据 窄窗收起侧栏、正文保留标题与元数据、详情改浮层

概念稿是深色且浮层展开；实现浅色，浮层单拍在 11 号图

### 08 设置 外观 设计对实现

<img src="artifacts/08-settings-design-vs-impl.jpg" alt="08-设置-外观-设计对实现" width="720">

[原图](artifacts/08-settings-design-vs-impl.jpg) · 通过 · 判据 6 项共用导航外观、选中行有勾选与主题色竖线、预览为一张卡片、字段仍是原生控件

概念稿窗口 960×748，实现窗口 680×600（只缩放到同宽）

### 09 代表表单 补记与新建

<img src="artifacts/09-forms.jpg" alt="09-代表表单-补记与新建" width="720">

[原图](artifacts/09-forms.jpg) · 通过 · 判据 标题一句、字段标签在控件上方、说明紧随字段、主操作实心在最右

概念稿把面板叠在窗口上；离屏通道只能分开拍，面板窗口单拍

### 10 窄窗状态矩阵

<img src="artifacts/10-narrow-states.jpg" alt="10-窄窗状态矩阵" width="640">

[原图](artifacts/10-narrow-states.jpg) · 通过 · 判据 900×560 收起侧栏，标题与元数据、正文列宽仍成立；深色下正文与次要文字可读

四张都是同一隔离库、同一窗口尺寸

### 11 窄窗详情浮层

<img src="artifacts/11-narrow-popovers.jpg" alt="11-窄窗详情浮层" width="720">

[原图](artifacts/11-narrow-popovers.jpg) · 通过 · 判据 浮层与宽窗右栏是同一份面板：页签条 54 pt、剪藏首个页签是资料、深色下滑层底色与纸面区分

浮层是独立 NSPopover 窗口，离屏通道单独成图

### 12 细节 2× 标题块与元数据

<img src="artifacts/12-detail-title-block.jpg" alt="12-细节-2-标题块与元数据" width="640">

[原图](artifacts/12-detail-title-block.jpg) · 通过 · 判据 大标题 33 pt 宋体、成熟度与标签在标题下同一左缘、引用入口靠右

细节放大 1 块 x2

### 13 细节 2× 剪藏资料页签

<img src="artifacts/13-detail-clip-panel.jpg" alt="13-细节-2-剪藏资料页签" width="446">

[原图](artifacts/13-detail-clip-panel.jpg) · 通过 · 判据 页签条 54 pt、首个页签是资料且带信息图标、选中态有字重与 2 pt 下划线

细节放大 1 块 x2

### 14 细节 2× 快速打开底栏

<img src="artifacts/14-detail-quickopen-footer.jpg" alt="14-细节-2-快速打开底栏" width="640">

[原图](artifacts/14-detail-quickopen-footer.jpg) · 通过 · 判据 左侧写命中数、右侧三组键提示与概念稿一致

细节放大 1 块 x2

### 15 细节 2× AI 输入区

<img src="artifacts/15-detail-ai-composer.jpg" alt="15-细节-2-AI-输入区" width="437">

[原图](artifacts/15-detail-ai-composer.jpg) · 通过 · 判据 引用卡、输入框与动作行同框、框外一行状态与 ⌘↩

细节放大 1 块 x2

### 16 细节 2× 设置导航选中态

<img src="artifacts/16-detail-settings-nav.jpg" alt="16-细节-2-设置导航选中态" width="640">

[原图](artifacts/16-detail-settings-nav.jpg) · 通过 · 判据 选中行同时有勾选、字重与 2 pt 主题色竖线

细节放大 1 块 x2

### 17 日记日期标题修复

<img src="artifacts/17-journal-title-before-after.jpg" alt="17-日记日期标题修复" width="720">

[原图](artifacts/17-journal-title-before-after.jpg) · 通过 · 差异 7776 px (0.190%) 区块 11 · 判据 固定日期使用正文墨色，显示为静态标题

同一隔离演示库和 1280 × 800 pt 窗口。修复提交 44f2e95。

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-notes-before-after.jpg` | 同一演示库、同一 1280×800、默认主题；左侧为显式关掉开关后的旧窗口 | 差异 286309 px (27.960%) 区块 12 · 已对齐位移 -1,0 |
| `artifacts/02-journal-design-vs-impl.jpg` | 数据与字号不同；概念稿右栏开着大纲，实现默认收起右栏 | — |
| `artifacts/03-tasks-design-vs-impl.jpg` | 概念稿用彩色状态胶囊，实现沿用系统菜单控件 | — |
| `artifacts/04-clips-design-vs-impl.jpg` | 实现多列了作者/字数/整理模型等既有字段 | — |
| `artifacts/05-quickopen-design-vs-impl.jpg` | 两侧同宽 567；实现里的候选只有 1 条（查询「稀疏」） | — |
| `artifacts/06-ai-design-vs-impl.jpg` | 实现多一行「未选择服务商」提示（隔离偏好域没有配置模型） | — |
| `artifacts/07-narrow-design-vs-impl.jpg` | 概念稿是深色且浮层展开；实现浅色，浮层单拍在 11 号图 | — |
| `artifacts/08-settings-design-vs-impl.jpg` | 概念稿窗口 960×748，实现窗口 680×600（只缩放到同宽） | — |
| `artifacts/09-forms.jpg` | 概念稿把面板叠在窗口上；离屏通道只能分开拍，面板窗口单拍 | — |
| `artifacts/10-narrow-states.jpg` | 四张都是同一隔离库、同一窗口尺寸 | — |
| `artifacts/11-narrow-popovers.jpg` | 浮层是独立 NSPopover 窗口，离屏通道单独成图 | — |
| `artifacts/12-detail-title-block.jpg` | 细节放大 1 块 x2 | — |
| `artifacts/13-detail-clip-panel.jpg` | 细节放大 1 块 x2 | — |
| `artifacts/14-detail-quickopen-footer.jpg` | 细节放大 1 块 x2 | — |
| `artifacts/15-detail-ai-composer.jpg` | 细节放大 1 块 x2 | — |
| `artifacts/16-detail-settings-nav.jpg` | 细节放大 1 块 x2 | — |
| `artifacts/17-journal-title-before-after.jpg` | 同一隔离演示库和 1280 × 800 pt 窗口。修复提交 44f2e95。 | 差异 7776 px (0.190%) 区块 11 |
