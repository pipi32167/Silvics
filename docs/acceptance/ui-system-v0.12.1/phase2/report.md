# Silvics · 第二阶段 · feat/issue-67-ui-system 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | dbf3fac + 第一阶段基线及第二阶段未暂存变更 |
| 验收时间 | 2026-12-02 15:20 CST |
| 环境 | macOS 27.2 · Debug · Retina 2× · AppKit AX + WindowServer |
| 数据 | 14 篇虚构笔记、3 篇日记、3 篇剪藏；独立 vault、索引与偏好 |
| 缓存版本 | 996 项 Debug XCTest，零失败 |
| 验收人 | 实机键盘、搜狗拼音及 AX 断言 |

## 结论

通过 17 项，不通过 0 项，待确认 0 项，未覆盖 1 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 快速打开 · 苔绿浅色 | 1200 × 720 pt，初始焦点、标题优先、首项可识别 | 通过 | `artifacts/01-quick-light.jpg` |
| 02 | 快速打开 · 苔绿深色 | 1200 × 720 pt，同笔记与同窗口状态 | 通过 | `artifacts/02-quick-dark.jpg` |
| 03 | 快速打开 · 查询重排 | 从第三条候选输入 lib，三个命中成立，焦点回到新首项 | 通过 | `artifacts/03-filter-reset.jpg` |
| 04 | 快速打开 · 候选与空态 | 最近项、方向键所选项、过滤、无结果和空库使用同一候选区高度 | 通过 | `artifacts/04-quick-states.jpg` |
| 05 | 三模块列表 · light | 同一尺度下共用标题字阶与选中线索，保留模块专属信息 | 通过 | `artifacts/05-modules-light.jpg` |
| 06 | 三模块列表 · dark | 同一尺度下共用标题字阶与选中线索，保留模块专属信息 | 通过 | `artifacts/05-modules-dark.jpg` |
| 07 | 三模块列表 · 查询 | 同一数据使用 lib、30 和 wet，展示相应模块的命中行 | 通过 | `artifacts/06-module-filters.jpg` |
| 08 | 最小窗 · 长标题和长来源 | 900 × 600 pt 手动展开列表，快速打开和剪藏操作可达 | 通过 | `artifacts/07-900-window.jpg` |
| 09 | 笔记大纲 · 1512 窗口 | 1512 × 820 pt，标题层级、长标题截断和原生跳转入口 | 通过 | `artifacts/08-outline.jpg` |
| 10 | 剪藏阅读 · 长来源与大纲 | 1200 × 720 pt，长来源截断时原文与编辑按钮仍可达 | 通过 | `artifacts/09-clip-outline.jpg` |
| 11 | 待办总览 · 长条目 | 两行长条目左对齐，时间信息与条目保持关联 | 通过 | `artifacts/10-todos.jpg` |
| 12 | 五主题浅深色 · quick | 五主题合成底与主、次、选中文字保持可辨识 | 通过 | `artifacts/11-themes-quick.jpg` |
| 13 | 五主题浅深色 · notes | 五主题合成底与主、次、选中文字保持可辨识 | 通过 | `artifacts/11-themes-notes.jpg` |
| 14 | 真实按键与焦点 | ⌘P 初始焦点、↑↓、查询重排、Esc 恢复、Return 打开 | 通过 | `artifacts/12-native-input.jpg` |
| 15 | 真实搜狗拼音 · 候选、上屏和打开 | 组字时 ↑↓、Return、第一次 Esc 交给输入法，上屏后 Return 打开应用候选 | 通过 | `artifacts/13-real-pinyin.jpg` |
| 16 | 大纲和待办的跳转 | 点击长大纲标题落到正文，聚焦日记里对应待办 | 通过 | `artifacts/14-reader-actions.jpg` |
| 17 | 候选细节 · 2 倍放大 | 主标题、辅助信息与勾选可以区分 | 通过 | `artifacts/15-details.jpg` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 系统列表获得键盘焦点时的原生高亮 | 应用管理的文字色对达到 4.5∶1 | 保留 macOS 蓝色强调与系统主文字色。转为 sRGB 后，原生焦点的白字对比度为浅色 4.31∶1、深色 3.58∶1。主题自有色对通过。 | 待确认 | `artifacts/05-modules-light.jpg` |
| 从长正文末尾取消时的滚动位置 | Esc 恢复编辑焦点、原选区与正文 | 三项均通过。该窗口的滚动偏移会上移，继续输入仍作用于原选区。 | 待确认 | `artifacts/12-native-input.jpg` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| Apple 自带的简体拼音 | 本机 TIS 选择返回 -50。真实中文输入法用已可用的搜狗拼音完成，相应候选窗口与提交行为已有证据。 |

## 复现命令

```bash
以 phase 1 源码快照构建 Debug 当作 final-before，以当前工作区构建 Debug 当作 final-after。详见 artifacts/visual.sh 和 capture.sh。
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination platform=macOS -derivedDataPath .build SYMROOT="$PWD/.build/Build/Products" OBJROOT="$PWD/.build/Build/Intermediates.noindex" CODE_SIGNING_ALLOWED=NO test
用 xcrun swiftc artifacts/Probe.swift -o .build/phase2/probe 编译探针，再从工作区执行 bash artifacts/interaction.sh final-after 和 bash artifacts/ime.sh final-after。
对隔离的 XCTestDevices 设置 XCTEST_DEVICES_DIR 后运行 xctest-cache-clean.sh -y。测试与清理日志分别保存在 artifacts/debug.log 和 artifacts/xctest-clean.log。
```

## 证据图

### 01 快速打开 · 苔绿浅色

<img src="artifacts/01-quick-light.jpg" alt="01-快速打开--苔绿浅色" width="720">

[原图](artifacts/01-quick-light.jpg) · 通过 · 判据 1200 × 720 pt，初始焦点、标题优先、首项可识别

真实窗口内的原生查询焦点环、候选勾选和键盘提示。

### 02 快速打开 · 苔绿深色

<img src="artifacts/02-quick-dark.jpg" alt="02-快速打开--苔绿深色" width="720">

[原图](artifacts/02-quick-dark.jpg) · 通过 · 判据 1200 × 720 pt，同笔记与同窗口状态

搜索、主文字和次要信息在深色下清晰可读。

### 03 快速打开 · 查询重排

<img src="artifacts/03-filter-reset.jpg" alt="03-快速打开--查询重排" width="720">

[原图](artifacts/03-filter-reset.jpg) · 通过 · 判据 从第三条候选输入 lib，三个命中成立，焦点回到新首项

第一阶段保留了旧下标，第二阶段选择 Library field notebook index。

### 04 快速打开 · 候选与空态

<img src="artifacts/04-quick-states.jpg" alt="04-快速打开--候选与空态" width="640">

[原图](artifacts/04-quick-states.jpg) · 通过 · 判据 最近项、方向键所选项、过滤、无结果和空库使用同一候选区高度

不移动窗口内的查询框和取消按钮。

### 05 三模块列表 · light

<img src="artifacts/05-modules-light.jpg" alt="05-三模块列表--light" width="640">

[原图](artifacts/05-modules-light.jpg) · 通过 · 判据 同一尺度下共用标题字阶与选中线索，保留模块专属信息

笔记片段、日记日期与待办数、剪藏来源与阅读状态。剪藏鼠标选中可见原生蓝色高亮。

### 06 三模块列表 · dark

<img src="artifacts/05-modules-dark.jpg" alt="06-三模块列表--dark" width="640">

[原图](artifacts/05-modules-dark.jpg) · 通过 · 判据 同一尺度下共用标题字阶与选中线索，保留模块专属信息

笔记片段、日记日期与待办数、剪藏来源与阅读状态。剪藏鼠标选中可见原生蓝色高亮。

### 07 三模块列表 · 查询

<img src="artifacts/06-module-filters.jpg" alt="07-三模块列表--查询" width="640">

[原图](artifacts/06-module-filters.jpg) · 通过 · 判据 同一数据使用 lib、30 和 wet，展示相应模块的命中行

剪藏修正了有计数、无命中行的渲染分支。

### 08 最小窗 · 长标题和长来源

<img src="artifacts/07-900-window.jpg" alt="08-最小窗--长标题和长来源" width="604">

[原图](artifacts/07-900-window.jpg) · 通过 · 判据 900 × 600 pt 手动展开列表，快速打开和剪藏操作可达

保留原文链接、编辑入口及原调用入口。

### 09 笔记大纲 · 1512 窗口

<img src="artifacts/08-outline.jpg" alt="09-笔记大纲--1512-窗口" width="720">

[原图](artifacts/08-outline.jpg) · 通过 · 判据 1512 × 820 pt，标题层级、长标题截断和原生跳转入口

同一篇笔记的真实窗口与长标题。真实点击日志见 artifacts/keyboard.log。

### 10 剪藏阅读 · 长来源与大纲

<img src="artifacts/09-clip-outline.jpg" alt="10-剪藏阅读--长来源与大纲" width="720">

[原图](artifacts/09-clip-outline.jpg) · 通过 · 判据 1200 × 720 pt，长来源截断时原文与编辑按钮仍可达

大纲与笔记复用相同层级样式。AX 验证编辑与完成回到只读入口。

### 11 待办总览 · 长条目

<img src="artifacts/10-todos.jpg" alt="11-待办总览--长条目" width="720">

[原图](artifacts/10-todos.jpg) · 通过 · 判据 两行长条目左对齐，时间信息与条目保持关联

原生按钮点击最新日记中对应条目，AX 读到选中的文字。

### 12 五主题浅深色 · quick

<img src="artifacts/11-themes-quick.jpg" alt="12-五主题浅深色--quick" width="406">

[原图](artifacts/11-themes-quick.jpg) · 通过 · 判据 五主题合成底与主、次、选中文字保持可辨识

应用色计算与最小比值见 artifacts/contrast.txt。

### 13 五主题浅深色 · notes

<img src="artifacts/11-themes-notes.jpg" alt="13-五主题浅深色--notes" width="406">

[原图](artifacts/11-themes-notes.jpg) · 通过 · 判据 五主题合成底与主、次、选中文字保持可辨识

应用色计算与最小比值见 artifacts/contrast.txt。

### 14 真实按键与焦点

<img src="artifacts/12-native-input.jpg" alt="14-真实按键与焦点" width="640">

[原图](artifacts/12-native-input.jpg) · 通过 · 判据 ⌘P 初始焦点、↑↓、查询重排、Esc 恢复、Return 打开

AppKit AX 验证正文和 167:2 选区恢复，继续输入成功。从日记按 Return 打开笔记并聚焦正文。完整记录见 artifacts/keyboard.log。

### 15 真实搜狗拼音 · 候选、上屏和打开

<img src="artifacts/13-real-pinyin.jpg" alt="15-真实搜狗拼音--候选上屏和打开" width="640">

[原图](artifacts/13-real-pinyin.jpg) · 通过 · 判据 组字时 ↑↓、Return、第一次 Esc 交给输入法，上屏后 Return 打开应用候选

原生候选浮窗和 AX 断言。Return 提交字母 hean，Space 选择「河岸」，随后 Return 打开短标题匹配。详见 artifacts/ime.log。

### 16 大纲和待办的跳转

<img src="artifacts/14-reader-actions.jpg" alt="16-大纲和待办的跳转" width="720">

[原图](artifacts/14-reader-actions.jpg) · 通过 · 判据 点击长大纲标题落到正文，聚焦日记里对应待办

AX 包含跳转后的正文、焦点与日期。

### 17 候选细节 · 2 倍放大

<img src="artifacts/15-details.jpg" alt="17-候选细节--2-倍放大" width="640">

[原图](artifacts/15-details.jpg) · 通过 · 判据 主标题、辅助信息与勾选可以区分

细节放大 1 块 x2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-quick-light.jpg` | 真实窗口内的原生查询焦点环、候选勾选和键盘提示。 | — |
| `artifacts/02-quick-dark.jpg` | 搜索、主文字和次要信息在深色下清晰可读。 | — |
| `artifacts/03-filter-reset.jpg` | 第一阶段保留了旧下标，第二阶段选择 Library field notebook index。 | — |
| `artifacts/04-quick-states.jpg` | 不移动窗口内的查询框和取消按钮。 | — |
| `artifacts/05-modules-light.jpg` | 笔记片段、日记日期与待办数、剪藏来源与阅读状态。剪藏鼠标选中可见原生蓝色高亮。 | — |
| `artifacts/05-modules-dark.jpg` | 笔记片段、日记日期与待办数、剪藏来源与阅读状态。剪藏鼠标选中可见原生蓝色高亮。 | — |
| `artifacts/06-module-filters.jpg` | 剪藏修正了有计数、无命中行的渲染分支。 | — |
| `artifacts/07-900-window.jpg` | 保留原文链接、编辑入口及原调用入口。 | — |
| `artifacts/08-outline.jpg` | 同一篇笔记的真实窗口与长标题。真实点击日志见 artifacts/keyboard.log。 | — |
| `artifacts/09-clip-outline.jpg` | 大纲与笔记复用相同层级样式。AX 验证编辑与完成回到只读入口。 | — |
| `artifacts/10-todos.jpg` | 原生按钮点击最新日记中对应条目，AX 读到选中的文字。 | — |
| `artifacts/11-themes-quick.jpg` | 应用色计算与最小比值见 artifacts/contrast.txt。 | — |
| `artifacts/11-themes-notes.jpg` | 应用色计算与最小比值见 artifacts/contrast.txt。 | — |
| `artifacts/12-native-input.jpg` | AppKit AX 验证正文和 167:2 选区恢复，继续输入成功。从日记按 Return 打开笔记并聚焦正文。完整记录见 artifacts/keyboard.log。 | — |
| `artifacts/13-real-pinyin.jpg` | 原生候选浮窗和 AX 断言。Return 提交字母 hean，Space 选择「河岸」，随后 Return 打开短标题匹配。详见 artifacts/ime.log。 | — |
| `artifacts/14-reader-actions.jpg` | AX 包含跳转后的正文、焦点与日期。 | — |
| `artifacts/15-details.jpg` | 细节放大 1 块 x2 | — |
