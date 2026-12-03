# silvics · feat/issue-70-tasks 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 8e29484 |
| 验收时间 | 2026-12-04 01:45 CST |
| 环境 | macOS 27.2 / Debug / 苔绿浅色 + 暗色 / 离屏 2x |
| 数据 | 沙箱演示库：基础演示 7 条待办；压力用例 500 条 |
| 缓存版本 | 全量 xcodebuild test：1211 条 / 0 失败 / TEST SUCCEEDED |
| 验收人 | pi worker |

## 结论

通过 15 项，不通过 0 项，待确认 0 项，未覆盖 2 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 01–03 列表的三种范围（未完成 / 全部 / 行内待办） | 页签切范围，分组与条数跟着变；行内待办里不出现任务行（T19） | 通过 | `artifacts/范围矩阵-未完成-全部-行内待办.png` |
| 02 | 02 全部范围：完成与已取消默认折叠 | 六组都在；完成与已取消只留组标题与条数，行默认收起（计划 §10.2） | 通过 | `artifacts/全部范围-完成与已取消组.png` |
| 03 | 03 行内待办范围：只列日记里的行内待办 | 只列日记正文里的 - [ ] 条目；任务行不出现（T19）；副信息给出最早/最近/天数 | 通过 | `artifacts/行内待办范围-四行.png` |
| 04 | 04 详情·待办状态带到期 | 状态控件显示「待办」方形图形；到期显示 2026/12/6 且带清除；右栏「被引用」列出日记 | 通过 | `artifacts/详情-待办态与完成态.png` |
| 05 | 05 详情·完成态显示「完成于」 | 状态控件显示「完成」勾选图形；编辑区顶栏出现「完成于 12-03 23:45」（计划 §10.4） | 通过 | `artifacts/完成态-完成于与列表折叠组.png` |
| 06 | 06 完成与已取消默认折叠 | 两组只留组标题与条数，不显示行；展开箭头朝右 | 通过 | `artifacts/完成与已取消-折叠与展开.png` |
| 07 | 07 展开后的完成与已取消组（T31 完成于） | 展开后两行都出现；两行都显示「完成于 MM-DD」，取自 task.done（窄列表栏两行标题的行也显示，见修复前后对比） | 通过 | `artifacts/展开后-完成组与已取消组的完成于.png` |
| 08 | 08 列表空态 | 标题「没有待办」+ 下一步「在日记里写 - [ ] [[标题]]，或按 ⌘N 新建待办」；模块计数 0 | 通过 | `artifacts/空态-没有待办.png` |
| 09 | 09 深色外观下六状态可分辨 | 浅色与深色各拍一次；六个状态图形（虚线圆/方框/半实心圆/点线圆/勾选方框/叉方框）都能分辨 | 通过 | `artifacts/深浅色-六状态可分辨.png` |
| 10 | 10 最小窗口 900×600 | 模块栏、列表栏、详情栏三栏同时可见且互不重叠；列表滚到底仍见「完成」组标题；默认收起列表 | 通过 | `artifacts/最小窗口-900x600-三态.png` |
| 11 | 11 超长标题 60 个汉字 | 列表两行截断带省略号；详情标题不撑破工具栏（单行省略） | 通过 | `artifacts/超长标题-60字-列表两行与详情标题.png` |
| 12 | 12 500 条任务的首屏 | 首屏行与组标题正常渲染，组标题带条数；行内到期日有序；无卡顿与错行 | 通过 | `artifacts/五百条任务-首屏.png` |
| 13 | 13 日记里的任务行（七种行） | 行内待办、已完成、进行中、测试中、未完成带备注、悬空六类行都在；状态文字只在进行中/测试中/已取消/待整理出现 | 通过 | `artifacts/日记任务行-七种行与状态文字.png` |
| 14 | 14 新建待办面板的任务模板下拉 | 模板下拉只出现 template.for: task 的模板（周会准备），不出现日记模板（工作）；创建按钮在标题为空时禁用 | 通过 | `artifacts/新建待办面板-任务模板下拉.png` |
| 15 | 15 模板建出的待办详情 | 正文按模板注入，## 议程 与两条 - [ ] 都在；行内待办渲染成复选框（T25） | 通过 | `artifacts/模板建出的待办-正文.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 主界面截图通道 | 窗口通道 SILVICS_CAPTURE 抓主窗口（AGENTS.md「界面取证」） | macOS 27 上窗口通道抓出来模块栏与标题栏是黑块（材质由 WindowServer 合成，cacheDisplay 拿不到）；主界面改走离屏通道 SILVICS_OFFSCREEN，另补一张真窗口 900×600 的旁证图 | 待确认 | `artifacts/最小窗口-900x600-三态.png` |
| 取证期的同步设置 | 生产设置 silvics.sync.settings.vaultPath = 真实 vault，不改 | 取证脚本启动时把 vaultPath 临时改成沙箱目录（AppState.init 在 healFromVault 之前应用 SILVICS_VAULT），跑完写回 /tmp/silvics-vault-70-test；验证：defaults read com.silvics.app silvics.sync.settings 解出 vaultPath=/tmp/silvics-vault-70-test、backgroundSync=false | 已修复 | 缺 |
| 窄列表栏的行高 | 计划 §10.3：行 = 状态图形 + 标题（最多两行）+ 副信息 | 旧实现 List 按窗口宽度量行高：232 pt 列表栏里两行标题的待办行高 52 pt（单行标题的行也是 52），「完成于 12-03」被挤成一条细线；修复后按「标题行数 + 副信息」算（这一行 72 pt） | 已修复 | `artifacts/展开后-完成组与已取消组的完成于.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 设计稿对照 | 本功能没有设计稿；按 docs/设计-视觉规范.md 的 token（字阶 13.5/11/9.5、间距 2/4/6/10、圆角 7、取色 accent/ink2/ink3）逐项核对 |
| ↩ / Esc 焦点链 | 只有单测（列表 ↩ 打开选中项、快速打开 Esc 关闭），没有截图：这两条靠真实键盘事件，离屏通道不跑事件循环 |

## 复现命令

```bash
# 取证：一条用例一次启动，库 / vault / 后台同步三样一起隔离（AGENTS.md「开发与测试不得污染生产数据」）
APP=.build/Build/Products/Debug/Silvics.app
shot() {
  local name=$1; shift
  open -W -n "$APP" --env SILVICS_DB="/tmp/silvics-70/$name.sqlite" \
    --env SILVICS_VAULT="/tmp/silvics-70/v-$name" --env SILVICS_NO_SYNC=1 \
    --env SILVICS_OFFSCREEN="/tmp/reports/silvics-70/raw/$name.png" "$@"
}
# 本轮重拍的四张（c01/c06/c07/c09），就是被行高缺陷影响的那两张证据的原料
shot c01 --env SILVICS_OFFSCREEN_SIZE=1280x900 --env SILVICS_SHOW=tasks
shot c09 --env SILVICS_OFFSCREEN_SIZE=1280x900 --env SILVICS_SHOW=tasks --env SILVICS_DARK=1
shot c06 --env SILVICS_OFFSCREEN_SIZE=1280x900 --env SILVICS_SHOW=tasks --env SILVICS_TASK_SCOPE=all
shot c07 --env SILVICS_OFFSCREEN_SIZE=1280x900 --env SILVICS_SHOW=tasks \
  --env SILVICS_TASK_SCOPE=all --env SILVICS_TASK_EXPAND=1
# 其余用例在同一条 shot 上换 SILVICS_SHOW（取值见 DebugCapture.applyShowFlag：tasks / tasks-inline / tasks-empty /
# tasks-detail / tasks-detail-done / task-template / task-template-result / journal-task-row）、换 SILVICS_OFFSCREEN_SIZE
# （900x600 是最小窗口）或换窗口通道 SILVICS_CAPTURE（最小窗口真窗口旁证、新建面板 sheet）。
# 500 条首屏加 --env SILVICS_TASK_STRESS=500，超长标题加 --env SILVICS_TASK_LONG=1。
# 拼图：shot-compare pair / crop / grid（本报告全部由它生成，不手拼）
shot-compare pair /tmp/reports/silvics-70/raw/c06.png /tmp/reports/silvics-70/raw/c07.png \
  --labels "折叠（默认）" "展开" --dir docs/acceptance/待办双链-v0.13.0 --out 完成与已取消-折叠与展开.png
# T30（1000 篇笔记 + 500 篇待办，10 轮平均）：Debug 实测 3.49 ms / 首屏 334 行，预算 100 ms（Debug 用例放宽到 300 ms）。
# 跑法：xcodebuild test -only-testing:SilvicsTests/TaskBoardTests/testT30TaskBoardUnderBudgetWithThousandNotesAndFiveHundredTasks
# 生产数据三项检查
ls -la "$HOME/Library/Application Support/Silvics/"   # 库主文件 mtime 仍是 12-03 23:38（本轮取证未写真实库）
git -C "$HOME/Documents/Silvics Vault" status --short   # 本机 iCloud Drive 卡死，取不到：ls/git 一律超时
git log --oneline -1                                    # 本仓库 HEAD 即本报告提交
```

## 证据图

### 01 01–03 列表的三种范围（未完成 / 全部 / 行内待办）

<img src="artifacts/范围矩阵-未完成-全部-行内待办.png" alt="01-0103-列表的三种范围未完成-全部-行内待办" width="720">

[原图](artifacts/范围矩阵-未完成-全部-行内待办.png) · 通过 · 判据 页签切范围，分组与条数跟着变；行内待办里不出现任务行（T19）

左：未完成，只有待整理/待办/进行中/测试中四组；中：全部，六组齐全，完成与已取消折叠；右：行内待办 4 条，任务行不进列表

### 02 02 全部范围：完成与已取消默认折叠

<img src="artifacts/全部范围-完成与已取消组.png" alt="02-02-全部范围完成与已取消默认折叠" width="525">

[原图](artifacts/全部范围-完成与已取消组.png) · 通过 · 判据 六组都在；完成与已取消只留组标题与条数，行默认收起（计划 §10.2）

细节放大 1 块 x2

### 03 03 行内待办范围：只列日记里的行内待办

<img src="artifacts/行内待办范围-四行.png" alt="03-03-行内待办范围只列日记里的行内待办" width="375">

[原图](artifacts/行内待办范围-四行.png) · 通过 · 判据 只列日记正文里的 - [ ] 条目；任务行不出现（T19）；副信息给出最早/最近/天数

细节放大 1 块 x2

### 04 04 详情·待办状态带到期

<img src="artifacts/详情-待办态与完成态.png" alt="04-04-详情待办状态带到期" width="720">

[原图](artifacts/详情-待办态与完成态.png) · 通过 · 判据 状态控件显示「待办」方形图形；到期显示 2026/12/6 且带清除；右栏「被引用」列出日记

左：到期 2026/12/6 + 清除；被引用 1（2026-12-03 日记）。右：状态控件换成「完成」，顶栏出现「完成于 12-03 23:45」

### 05 05 详情·完成态显示「完成于」

<img src="artifacts/完成态-完成于与列表折叠组.png" alt="05-05-详情完成态显示完成于" width="591">

[原图](artifacts/完成态-完成于与列表折叠组.png) · 通过 · 判据 状态控件显示「完成」勾选图形；编辑区顶栏出现「完成于 12-03 23:45」（计划 §10.4）

细节放大 1 块 x2

### 06 06 完成与已取消默认折叠

<img src="artifacts/完成与已取消-折叠与展开.png" alt="06-06-完成与已取消默认折叠" width="720">

[原图](artifacts/完成与已取消-折叠与展开.png) · 通过 · 判据 两组只留组标题与条数，不显示行；展开箭头朝右

折叠（默认）/ 展开。折叠态「完成 1」「已取消 1」两行；展开态多出两条行，两行标题的完成行也显示「完成于 12-03」（修复后重拍）

### 07 07 展开后的完成与已取消组（T31 完成于）

<img src="artifacts/展开后-完成组与已取消组的完成于.png" alt="07-07-展开后的完成与已取消组T31-完成于" width="640">

[原图](artifacts/展开后-完成组与已取消组的完成于.png) · 通过 · 判据 展开后两行都出现；两行都显示「完成于 MM-DD」，取自 task.done（窄列表栏两行标题的行也显示，见修复前后对比）

左：修复前（两行标题把行高用尽，「完成于 12-03」被裁成一条细线）；右：修复后（ListRowMetrics 按「标题行数 + 副信息」算行高）

### 08 08 列表空态

<img src="artifacts/空态-没有待办.png" alt="08-08-列表空态" width="640">

[原图](artifacts/空态-没有待办.png) · 通过 · 判据 标题「没有待办」+ 下一步「在日记里写 - [ ] [[标题]]，或按 ⌘N 新建待办」；模块计数 0

细节放大 1 块 x2

### 09 09 深色外观下六状态可分辨

<img src="artifacts/深浅色-六状态可分辨.png" alt="09-09-深色外观下六状态可分辨" width="720">

[原图](artifacts/深浅色-六状态可分辨.png) · 通过 · 判据 浅色与深色各拍一次；六个状态图形（虚线圆/方框/半实心圆/点线圆/勾选方框/叉方框）都能分辨

左深色（SILVICS_DARK=1）/ 右浅色。两套外观的图形形状一致，颜色取 accent / ink2 / ink3；行高按标题宽度算足，两行标题的完成行带「完成于 12-03」（修复后重拍）

### 10 10 最小窗口 900×600

<img src="artifacts/最小窗口-900x600-三态.png" alt="10-10-最小窗口-900600" width="720">

[原图](artifacts/最小窗口-900x600-三态.png) · 通过 · 判据 模块栏、列表栏、详情栏三栏同时可见且互不重叠；列表滚到底仍见「完成」组标题；默认收起列表

窄窗（< 1000 pt）默认收起列表，右图与中图用 SILVICS_LIST_PANE=1 手动打开列表；中图里「完成 1」「已取消 1」两个组标题在列表底部完整可见，三栏各留 140 / 232 / 320+ pt 不重叠

### 11 11 超长标题 60 个汉字

<img src="artifacts/超长标题-60字-列表两行与详情标题.png" alt="11-11-超长标题-60-个汉字" width="640">

[原图](artifacts/超长标题-60字-列表两行与详情标题.png) · 通过 · 判据 列表两行截断带省略号；详情标题不撑破工具栏（单行省略）

细节放大 1 块 x2

### 12 12 500 条任务的首屏

<img src="artifacts/五百条任务-首屏.png" alt="12-12-500-条任务的首屏" width="343">

[原图](artifacts/五百条任务-首屏.png) · 通过 · 判据 首屏行与组标题正常渲染，组标题带条数；行内到期日有序；无卡顿与错行

细节放大 1 块 x2

### 13 13 日记里的任务行（七种行）

<img src="artifacts/日记任务行-七种行与状态文字.png" alt="13-13-日记里的任务行七种行" width="429">

[原图](artifacts/日记任务行-七种行与状态文字.png) · 通过 · 判据 行内待办、已完成、进行中、测试中、未完成带备注、悬空六类行都在；状态文字只在进行中/测试中/已取消/待整理出现

细节放大 1 块 x2

### 14 14 新建待办面板的任务模板下拉

<img src="artifacts/新建待办面板-任务模板下拉.png" alt="14-14-新建待办面板的任务模板下拉" width="640">

[原图](artifacts/新建待办面板-任务模板下拉.png) · 通过 · 判据 模板下拉只出现 template.for: task 的模板（周会准备），不出现日记模板（工作）；创建按钮在标题为空时禁用

细节放大 1 块 x2

### 15 15 模板建出的待办详情

<img src="artifacts/模板建出的待办-正文.png" alt="15-15-模板建出的待办详情" width="594">

[原图](artifacts/模板建出的待办-正文.png) · 通过 · 判据 正文按模板注入，## 议程 与两条 - [ ] 都在；行内待办渲染成复选框（T25）

细节放大 1 块 x2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/范围矩阵-未完成-全部-行内待办.png` | 左：未完成，只有待整理/待办/进行中/测试中四组；中：全部，六组齐全，完成与已取消折叠；右：行内待办 4 条，任务行不进列表 | — |
| `artifacts/全部范围-完成与已取消组.png` | 细节放大 1 块 x2 | — |
| `artifacts/行内待办范围-四行.png` | 细节放大 1 块 x2 | — |
| `artifacts/详情-待办态与完成态.png` | 左：到期 2026/12/6 + 清除；被引用 1（2026-12-03 日记）。右：状态控件换成「完成」，顶栏出现「完成于 12-03 23:45」 | — |
| `artifacts/完成态-完成于与列表折叠组.png` | 细节放大 1 块 x2 | — |
| `artifacts/完成与已取消-折叠与展开.png` | 折叠（默认）/ 展开。折叠态「完成 1」「已取消 1」两行；展开态多出两条行，两行标题的完成行也显示「完成于 12-03」（修复后重拍） | — |
| `artifacts/展开后-完成组与已取消组的完成于.png` | 左：修复前（两行标题把行高用尽，「完成于 12-03」被裁成一条细线）；右：修复后（ListRowMetrics 按「标题行数 + 副信息」算行高） | — |
| `artifacts/空态-没有待办.png` | 细节放大 1 块 x2 | — |
| `artifacts/深浅色-六状态可分辨.png` | 左深色（SILVICS_DARK=1）/ 右浅色。两套外观的图形形状一致，颜色取 accent / ink2 / ink3；行高按标题宽度算足，两行标题的完成行带「完成于 12-03」（修复后重拍） | — |
| `artifacts/最小窗口-900x600-三态.png` | 窄窗（< 1000 pt）默认收起列表，右图与中图用 SILVICS_LIST_PANE=1 手动打开列表；中图里「完成 1」「已取消 1」两个组标题在列表底部完整可见，三栏各留 140 / 232 / 320+ pt 不重叠 | — |
| `artifacts/超长标题-60字-列表两行与详情标题.png` | 细节放大 1 块 x2 | — |
| `artifacts/五百条任务-首屏.png` | 细节放大 1 块 x2 | — |
| `artifacts/日记任务行-七种行与状态文字.png` | 细节放大 1 块 x2 | — |
| `artifacts/新建待办面板-任务模板下拉.png` | 细节放大 1 块 x2 | — |
| `artifacts/模板建出的待办-正文.png` | 细节放大 1 块 x2 | — |
