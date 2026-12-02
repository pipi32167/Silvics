# Silvics 第三阶段 · feat/issue-67-ui-system 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | dbf3fac + 第二阶段源码快照 + 第三阶段未暂存变更 |
| 验收时间 | 2026-12-02 16:06 CST |
| 环境 | macOS 27.2.1 · Retina 2× · WindowServer |
| 数据 | 只有虚构 Markdown、独立应用 ID、独立偏好与数据库、本机 HTTP 与 Git |
| 缓存版本 | 996 项 Debug XCTest，零失败；详见 artifacts/debug-final-test.log |
| 验收人 | 真实按键、WindowServer、AX 与隔离 vault 断言 |

## 结论

通过 21 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 新笔记 · 同数据浅深对比 | 持久标题标签、输入焦点、就地提示及原生动作 | 通过 | `artifacts/01-new-note.jpg` |
| 02 | 重命名 · 长标题与影响范围 | 新标题、引用影响、别名说明、确认均可达 | 通过 | `artifacts/02-rename.jpg` |
| 03 | 新建剪藏 · 网址入口 | 网址标签、导入方式、文件入口和取消可识别 | 通过 | `artifacts/03-clip-input.jpg` |
| 04 | 外观设置 · 浅色与深色 | 平台分组、可读字号标注、分类选中状态 | 通过 | `artifacts/04-settings-appearance.jpg` |
| 05 | 模型服务 · 浅色与深色 | 用途、服务商与备份分组顺序一致 | 通过 | `artifacts/05-settings-providers.jpg` |
| 06 | 同步设置 · 浅色与深色 | 状态、vault 与 Git 地址按原生表单呈现 | 通过 | `artifacts/06-settings-sync.jpg` |
| 07 | 补记日记 · 浅色与深色 | 可读日期标签、预演、取消和补记 | 通过 | `artifacts/07-backdate.jpg` |
| 08 | 提及整理 · 浅色与深色 | 标题、候选与确认动作使用统一字阶 | 通过 | `artifacts/08-mentions.jpg` |
| 09 | 新笔记 · 无效、重复、写入失败 | 就地给原因，保留输入，可修正后创建 | 通过 | `artifacts/09-note-workflow.jpg` |
| 10 | 剪藏预览 · 浅色前后与深色大字号 | 标签与状态可读，保留可滚预览及底边操作 | 通过 | `artifacts/10-clip-preview.jpg` |
| 11 | 剪藏 · 网址校验、加载与真实失败 | 错值阻止提交，加载及 404 就地反馈 | 通过 | `artifacts/11-clip-states.jpg` |
| 12 | 剪藏 · 返回、禁用、保存中 | 预览 Esc 返回输入，保存中防重复 | 通过 | `artifacts/12-clip-save.jpg` |
| 13 | 外观 · 最大支持字号与最小窗口 | 19 pt 正文、16 pt 代码、18 pt 面板字号仍可用 | 通过 | `artifacts/13-panel-max.jpg` |
| 14 | 提及 · 预览、返回、确认、撤销 | 确认前正文不变，转换与撤销可核对 | 通过 | `artifacts/14-mention-workflow.jpg` |
| 15 | 同步设置 · 远端校验、失败、重试 | 保留地址与失败原因，重试可成功 | 通过 | `artifacts/15-sync-workflow.jpg` |
| 16 | 快速打开 · 180 段长正文 Esc 复测 | 原焦点、选区、正文与实测视口一致 | 通过 | `artifacts/16-viewport.jpg` |
| 17 | 快速打开 · 真实搜狗拼音回归 | 组字阶段方向键、Esc 与 Return 先由输入法处理；上屏后应用操作可用 | 通过 | `artifacts/17-ime.jpg` |
| 18 | 字段标签与反馈 · 2 倍细节 | 字段、提示、错误与主操作可区分 | 通过 | `artifacts/18-label-detail.jpg` |
| 19 | 模型服务 · 加载、真实失败、删除确认 | 长名称显示，加载期禁用重复拉取，失败可读，取消保留服务商 | 通过 | `artifacts/19-model-workflow.jpg` |
| 20 | 真实 macOS 全键盘访问 | 可用 Tab、Shift-Tab、Esc 与箭头操作 | 通过 | `artifacts/20-full-keyboard-access.jpg` |
| 21 | 真实 VoiceOver · 新笔记与设置 | 在系统旁白启动时走查弹窗与设置 | 通过 | `artifacts/21-voiceover.jpg` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| macOS 原生蓝色列表键盘焦点 | 应用管理的文本色对最低 4.5∶1 | 保留系统强调底及系统白字，这是平台例外。阶段二 sRGB 测量为浅色 4.31∶1、深色 3.58∶1，低于 4.5∶1，取自第二阶段 report.md 与 05-modules-light.png、05-modules-dark.png。阶段三复用应用管理色，这次建模的应用管理文本组合最小值为 4.60∶1，多行输入描边 3.57∶1，聚焦描边 5.26∶1。 | 设计稿未覆盖 | `artifacts/contrast.log` |
| 快速打开的历史 Esc 偏移 | 保留正文、焦点、原选区与视口 | 第二阶段按 Cmd+↓、Shift+← 两次、Cmd+P、↑↓、输入 lib、Esc，169 字正文编辑框纵坐标从 50 变为 175 pt。新对照短文和 180 段长文均未重现。试做了仅在关闭时恢复原偏移的变更，未见可证明的改进，最终移除，保留原机制。详细日志在 artifacts/viewport-*-{short,long}.log 与 viewport-pixels.log。原始记录在第二阶段 artifacts/keyboard.log。 | 待确认 | `artifacts/16-viewport.jpg` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 独立的 AI 草稿、取消、会话写入和清空恢复缺陷 | 另有任务。本批覆盖设置表单视觉、模型服务状态与剪藏保存。 |
| 供应商真实密钥、网络远端及专有字体安装 | 只使用内存密钥存储、本机 HTTP 和 Git，以及系统字体。安装与用户真实网络账户未用于本次。 |
| 旁白逐字段播报与所有面板的完整遍历 | 实际走查集中在新笔记和外观设置，保留了旁白光标与部分字幕。其他面板的字段和按钮有 AX 及实际按键记录。 |

## 复现命令

```bash
对照源码在 .build/phase3/source，指纹、工作树差异和构建日志在 artifacts/phase2-source.sha256、phase2-baseline.diff 和 baseline-build.log。使用 xcodebuild Debug 构建对照与当前代码。
用 xcrun swiftc artifacts/Probe.swift -o .build/phase3/probe 构建探针。用 artifacts/capture.sh prepare before|signed <Debug Silvics.app> 创建隔离应用，运行 artifacts/visual.sh 及 artifacts/workflows.sh；截图原片保留在 artifacts/raw。
用 artifacts/viewport.sh before short|long 及最终二进制复测，用 artifacts/ime.sh final 复测真实拼音。
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer，SILVICS_NO_KEYCHAIN=1，xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination platform=macOS -derivedDataPath .build SYMROOT="$PWD/.build/Build/Products" OBJROOT="$PWD/.build/Build/Intermediates.noindex" CODE_SIGNING_ALLOWED=NO test；然后 XCTEST_DEVICES_DIR="$PWD/.build/phase3/XCTestDevices" xctest-cache-clean.sh -y。
```

## 证据图

### 01 新笔记 · 同数据浅深对比

<img src="artifacts/01-new-note.jpg" alt="01-新笔记--同数据浅深对比" width="640">

[原图](artifacts/01-new-note.jpg) · 通过 · 判据 持久标题标签、输入焦点、就地提示及原生动作

1200 × 720 pt 浅色及 900 × 600 pt 深色。空标题时主操作禁用。

### 02 重命名 · 长标题与影响范围

<img src="artifacts/02-rename.jpg" alt="02-重命名--长标题与影响范围" width="640">

[原图](artifacts/02-rename.jpg) · 通过 · 判据 新标题、引用影响、别名说明、确认均可达

实际输入同一个 19 字标题，1 篇笔记、1 条引用。操作走原来的改名和引用更新。

### 03 新建剪藏 · 网址入口

<img src="artifacts/03-clip-input.jpg" alt="03-新建剪藏--网址入口" width="640">

[原图](artifacts/03-clip-input.jpg) · 通过 · 判据 网址标签、导入方式、文件入口和取消可识别

打开新建剪藏时聚焦网址。主操作随输入方式变更。

### 04 外观设置 · 浅色与深色

<img src="artifacts/04-settings-appearance.jpg" alt="04-外观设置--浅色与深色" width="640">

[原图](artifacts/04-settings-appearance.jpg) · 通过 · 判据 平台分组、可读字号标注、分类选中状态

默认设置外窗 680 × 600 pt。最小设置内容 620 × 520 pt，对应实测外窗 620 × 572 pt。

### 05 模型服务 · 浅色与深色

<img src="artifacts/05-settings-providers.jpg" alt="05-模型服务--浅色与深色" width="640">

[原图](artifacts/05-settings-providers.jpg) · 通过 · 判据 用途、服务商与备份分组顺序一致

模型服务与 AI 提问用不同图标。分类选中有勾选、加重和 AXSelected。

### 06 同步设置 · 浅色与深色

<img src="artifacts/06-settings-sync.jpg" alt="06-同步设置--浅色与深色" width="640">

[原图](artifacts/06-settings-sync.jpg) · 通过 · 判据 状态、vault 与 Git 地址按原生表单呈现

设置沿用同一纸面、原生控件及说明文字规则。长 vault 路径可用键盘在字段内移动查看。

### 07 补记日记 · 浅色与深色

<img src="artifacts/07-backdate.jpg" alt="07-补记日记--浅色与深色" width="640">

[原图](artifacts/07-backdate.jpg) · 通过 · 判据 可读日期标签、预演、取消和补记

Esc 取消，没有新增文件。原生日期字段持有焦点时 Return 由日期控件处理，点击补记新建同一建议日期。

### 08 提及整理 · 浅色与深色

<img src="artifacts/08-mentions.jpg" alt="08-提及整理--浅色与深色" width="640">

[原图](artifacts/08-mentions.jpg) · 通过 · 判据 标题、候选与确认动作使用统一字阶

没有选择时预览按钮禁用。转换以实际预览为前置。

### 09 新笔记 · 无效、重复、写入失败

<img src="artifacts/09-note-workflow.jpg" alt="09-新笔记--无效重复写入失败" width="720">

[原图](artifacts/09-note-workflow.jpg) · 通过 · 判据 就地给原因，保留输入，可修正后创建

两种校验通过按键触发。以普通文件临时阻塞隔离 vault 的 notes 目录注入真实写盘失败，恢复目录后连续 Return 只新增 1 篇。

### 10 剪藏预览 · 浅色前后与深色大字号

<img src="artifacts/10-clip-preview.jpg" alt="10-剪藏预览--浅色前后与深色大字号" width="720">

[原图](artifacts/10-clip-preview.jpg) · 通过 · 判据 标签与状态可读，保留可滚预览及底边操作

使用相同粘贴正文，依次真实输入、换行、导入。深色使用 18 pt 系统等宽面板字号。

### 11 剪藏 · 网址校验、加载与真实失败

<img src="artifacts/11-clip-states.jpg" alt="11-剪藏--网址校验加载与真实失败" width="720">

[原图](artifacts/11-clip-states.jpg) · 通过 · 判据 错值阻止提交，加载及 404 就地反馈

本机 HTTP 服务延时后返回 404。加载期重复 Return 仅产生 1 次请求。Esc 取消后未新增剪藏。

### 12 剪藏 · 返回、禁用、保存中

<img src="artifacts/12-clip-save.jpg" alt="12-剪藏--返回禁用保存中" width="720">

[原图](artifacts/12-clip-save.jpg) · 通过 · 判据 预览 Esc 返回输入，保存中防重复

原正文含两次普通 Return 和本机图片。清空标题禁用两个保存按钮。延时图片保存中 Esc 与重复 Return 不破坏流程。图片请求 1 次，新增剪藏 1 篇。

### 13 外观 · 最大支持字号与最小窗口

<img src="artifacts/13-panel-max.jpg" alt="13-外观--最大支持字号与最小窗口" width="720">

[原图](artifacts/13-panel-max.jpg) · 通过 · 判据 19 pt 正文、16 pt 代码、18 pt 面板字号仍可用

用系统等宽字体与 620 × 520 pt 内容尺寸对照。控件字形沿用系统字体。

### 14 提及 · 预览、返回、确认、撤销

<img src="artifacts/14-mention-workflow.jpg" alt="14-提及--预览返回确认撤销" width="720">

[原图](artifacts/14-mention-workflow.jpg) · 通过 · 判据 确认前正文不变，转换与撤销可核对

使用一篇有可转换提及的虚构正文。Esc 从预览返回选择，确认后文件带引用，撤销后恢复。

### 15 同步设置 · 远端校验、失败、重试

<img src="artifacts/15-sync-workflow.jpg" alt="15-同步设置--远端校验失败重试" width="720">

[原图](artifacts/15-sync-workflow.jpg) · 通过 · 判据 保留地址与失败原因，重试可成功

无效文本禁用测试按钮。本机不存在的仓库注入实际 Git 失败，改成空裸仓库后测试成功，隔离偏好已持久化。

### 16 快速打开 · 180 段长正文 Esc 复测

<img src="artifacts/16-viewport.jpg" alt="16-快速打开--180-段长正文-Esc-复测" width="640">

[原图](artifacts/16-viewport.jpg) · 通过 · 判据 原焦点、选区、正文与实测视口一致

匹配的 1200 × 720 pt 窗口和 7226 个 UTF-16 单元。对照、试验和交付均保留 7224:2 选区。编辑区域像素无差异，后续可写入且可撤销。历史跳转未在本次复现。

### 17 快速打开 · 真实搜狗拼音回归

<img src="artifacts/17-ime.jpg" alt="17-快速打开--真实搜狗拼音回归" width="640">

[原图](artifacts/17-ime.jpg) · 通过 · 判据 组字阶段方向键、Esc 与 Return 先由输入法处理；上屏后应用操作可用

仅复测快速打开键盘和 IME 受影响路径。其他第二阶段截图、主题、阅读器及待办用例继续引用第二阶段报告。

### 18 字段标签与反馈 · 2 倍细节

<img src="artifacts/18-label-detail.jpg" alt="18-字段标签与反馈--2-倍细节" width="640">

[原图](artifacts/18-label-detail.jpg) · 通过 · 判据 字段、提示、错误与主操作可区分

细节放大 1 块 x2

### 19 模型服务 · 加载、真实失败、删除确认

<img src="artifacts/19-model-workflow.jpg" alt="19-模型服务--加载真实失败删除确认" width="720">

[原图](artifacts/19-model-workflow.jpg) · 通过 · 判据 长名称显示，加载期禁用重复拉取，失败可读，取消保留服务商

服务商配置来自隔离偏好种子。加载和失败由本机 HTTP 503 触发。删除只验证确认与取消。实际使用内存密钥存储。

### 20 真实 macOS 全键盘访问

<img src="artifacts/20-full-keyboard-access.jpg" alt="20-真实-macOS-全键盘访问" width="640">

[原图](artifacts/20-full-keyboard-access.jpg) · 通过 · 判据 可用 Tab、Shift-Tab、Esc 与箭头操作

通过系统设置启用真实功能。新笔记移动到相似项和取消并退出。设置按键经过滑块、开关和主题按钮；面板字号 13.5 → 14 → 13.5。运行后还原系统设置。见 artifacts/accessibility-fka.log。

### 21 真实 VoiceOver · 新笔记与设置

<img src="artifacts/21-voiceover.jpg" alt="21-真实-VoiceOver--新笔记与设置" width="640">

[原图](artifacts/21-voiceover.jpg) · 通过 · 判据 在系统旁白启动时走查弹窗与设置

通过系统设置启动真实 VoiceOver，键盘打开新笔记、输入错误标题、使用 VO+→，然后取消并检查设置。运行后还原旁白开关。实际旁白窗口和旁白光标均已捕获。AX 单独核对聚焦字段名「标题」、错误和禁用；旁白字幕只记录了部分语音。见 artifacts/accessibility-voiceover-final.log。

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-new-note.jpg` | 1200 × 720 pt 浅色及 900 × 600 pt 深色。空标题时主操作禁用。 | — |
| `artifacts/02-rename.jpg` | 实际输入同一个 19 字标题，1 篇笔记、1 条引用。操作走原来的改名和引用更新。 | — |
| `artifacts/03-clip-input.jpg` | 打开新建剪藏时聚焦网址。主操作随输入方式变更。 | — |
| `artifacts/04-settings-appearance.jpg` | 默认设置外窗 680 × 600 pt。最小设置内容 620 × 520 pt，对应实测外窗 620 × 572 pt。 | — |
| `artifacts/05-settings-providers.jpg` | 模型服务与 AI 提问用不同图标。分类选中有勾选、加重和 AXSelected。 | — |
| `artifacts/06-settings-sync.jpg` | 设置沿用同一纸面、原生控件及说明文字规则。长 vault 路径可用键盘在字段内移动查看。 | — |
| `artifacts/07-backdate.jpg` | Esc 取消，没有新增文件。原生日期字段持有焦点时 Return 由日期控件处理，点击补记新建同一建议日期。 | — |
| `artifacts/08-mentions.jpg` | 没有选择时预览按钮禁用。转换以实际预览为前置。 | — |
| `artifacts/09-note-workflow.jpg` | 两种校验通过按键触发。以普通文件临时阻塞隔离 vault 的 notes 目录注入真实写盘失败，恢复目录后连续 Return 只新增 1 篇。 | — |
| `artifacts/10-clip-preview.jpg` | 使用相同粘贴正文，依次真实输入、换行、导入。深色使用 18 pt 系统等宽面板字号。 | — |
| `artifacts/11-clip-states.jpg` | 本机 HTTP 服务延时后返回 404。加载期重复 Return 仅产生 1 次请求。Esc 取消后未新增剪藏。 | — |
| `artifacts/12-clip-save.jpg` | 原正文含两次普通 Return 和本机图片。清空标题禁用两个保存按钮。延时图片保存中 Esc 与重复 Return 不破坏流程。图片请求 1 次，新增剪藏 1 篇。 | — |
| `artifacts/13-panel-max.jpg` | 用系统等宽字体与 620 × 520 pt 内容尺寸对照。控件字形沿用系统字体。 | — |
| `artifacts/14-mention-workflow.jpg` | 使用一篇有可转换提及的虚构正文。Esc 从预览返回选择，确认后文件带引用，撤销后恢复。 | — |
| `artifacts/15-sync-workflow.jpg` | 无效文本禁用测试按钮。本机不存在的仓库注入实际 Git 失败，改成空裸仓库后测试成功，隔离偏好已持久化。 | — |
| `artifacts/16-viewport.jpg` | 匹配的 1200 × 720 pt 窗口和 7226 个 UTF-16 单元。对照、试验和交付均保留 7224:2 选区。编辑区域像素无差异，后续可写入且可撤销。历史跳转未在本次复现。 | — |
| `artifacts/17-ime.jpg` | 仅复测快速打开键盘和 IME 受影响路径。其他第二阶段截图、主题、阅读器及待办用例继续引用第二阶段报告。 | — |
| `artifacts/18-label-detail.jpg` | 细节放大 1 块 x2 | — |
| `artifacts/19-model-workflow.jpg` | 服务商配置来自隔离偏好种子。加载和失败由本机 HTTP 503 触发。删除只验证确认与取消。实际使用内存密钥存储。 | — |
| `artifacts/20-full-keyboard-access.jpg` | 通过系统设置启用真实功能。新笔记移动到相似项和取消并退出。设置按键经过滑块、开关和主题按钮；面板字号 13.5 → 14 → 13.5。运行后还原系统设置。见 artifacts/accessibility-fka.log。 | — |
| `artifacts/21-voiceover.jpg` | 通过系统设置启动真实 VoiceOver，键盘打开新笔记、输入错误标题、使用 VO+→，然后取消并检查设置。运行后还原旁白开关。实际旁白窗口和旁白光标均已捕获。AX 单独核对聚焦字段名「标题」、错误和禁用；旁白字幕只记录了部分语音。见 artifacts/accessibility-voiceover-final.log。 | — |
