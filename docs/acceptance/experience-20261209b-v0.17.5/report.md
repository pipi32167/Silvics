# silvics · issue-97-notice-ime 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | a135d6b（issue-97 第 3、4 项 + 两项取证工具，rebase 到 0.17.4 之后）+ 全量 1617 项测试通过 |
| 验收时间 | 2026-12-09 14:55 CST |
| 环境 | macOS 27 / Xcode 27.2 / Debug 构建 / 1800x1200 |
| 数据 | 沙箱夹具：issue97-demo（昨天 6 条任务、三种写法）+ backdate-result（成功提示）+ status-notice（四档提示） |
| 缓存版本 | sandbox /tmp/sb97c-* |
| 验收人 | agent |

## 结论

通过 5 项，不通过 0 项，待确认 0 项，未覆盖 2 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 01 输入法组字时，任务引用行的行首图形不再消失 | 组字串 nihao 停在组合态时，## 工作 段 6 条任务引用行的行首图形（空框 / 🔄 / 🧪 / ⏳）全部还在；普通笔记链接「迁移笔记」仍无图形；3 条带项目符号的写法不再显示项目符号 | 通过 | `artifacts/01-ime-task-glyph.png` |
| 02 | 02 成功提示不再长得像警告 | 「已建 2026-12-08 的日记。」配灰色对勾而不是橙色警告三角；文案、背景、圆角、× 按钮位置不变 | 通过 | `artifacts/02-success-notice.png` |
| 03 | 03 提示会自己消失 | 成功提示 3.5 s 后自动淡出，5.5 s 的快门里提示条已不在，页面其余部分不变 | 通过 | `artifacts/03-auto-dismiss.png` |
| 04 | 04 四档提示的图标与颜色 | 成功=灰色对勾圆圈、信息=灰色 i、警告=橙色空心三角、错误=橙色实心三角；文案与 × 按钮不变；成功与信息用次要文字色，不再像警告 | 通过 | `artifacts/04-notice-levels.png` |
| 05 | 05 组字期间行首图形细节（2x） | 组字串未上屏时六种图形都在自己那一行：空框 ×3 / 🔄 / 🧪 / ⏳；图形与正文左缘对齐、行高不变 | 通过 | `artifacts/05-ime-glyph-zoom.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 06 错误提示的浅橙底 | 视觉规范写「错误用警示图标、ink 文案和浅橙底」。本次按用户诉求只改图标与自动消失，背景仍是 regularMaterial；浅橙底会与深色模式下的对比度一起重算，留作后续单独改动。 |
| 07 系统通知中心 | 「按通知方式做」实现为 App 内浮层 toast（自动淡出、可手动关），未接 UNUserNotificationCenter：需要用户授权弹窗，ad-hoc 签名下也不稳。 |

## 复现命令

```bash
cd ~/work/dev/Silvics-97b-notice-ime && xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test
# 组字取证：SILVICS_SELFTEST=issue97-ime（沙箱三件套 + 改 bundle id 的 App 拷贝）
open /tmp/silvics97c-app/Silvics.app --env SILVICS_DB=/tmp/sb97c-ime-after/silvics.sqlite --env SILVICS_VAULT=/tmp/sb97c-ime-after/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SELFTEST=issue97-ime --env SILVICS_CAPTURE=/tmp/reports/silvics-97b/artifacts/raw/06-after-ime.png
# 提示条取证：SILVICS_SHOW=backdate-result / status-notice，SILVICS_CAPTURE_DELAY 控制快门
```

## 证据图

### 01 01 输入法组字时，任务引用行的行首图形不再消失

<img src="artifacts/01-ime-task-glyph.png" alt="01-01-输入法组字时任务引用行的行首图形不再消失" width="720">

[原图](artifacts/01-ime-task-glyph.png) · 通过 · 差异 2511 px (0.116%) 区块 7 · 判据 组字串 nihao 停在组合态时，## 工作 段 6 条任务引用行的行首图形（空框 / 🔄 / 🧪 / ⏳）全部还在；普通笔记链接「迁移笔记」仍无图形；3 条带项目符号的写法不再显示项目符号

同一钩子（SILVICS_SELFTEST=issue97-ime）在 0.17.3 与修复后各跑一次；左边缺图形的正是 - [[X]] / [[X]] 两种写法，右边齐了

### 02 02 成功提示不再长得像警告

<img src="artifacts/02-success-notice.png" alt="02-02-成功提示不再长得像警告" width="720">

[原图](artifacts/02-success-notice.png) · 通过 · 差异 2333 px (0.108%) 区块 1 · 判据 「已建 2026-12-08 的日记。」配灰色对勾而不是橙色警告三角；文案、背景、圆角、× 按钮位置不变

修复前 0.17.3 / 修复后

### 03 03 提示会自己消失

<img src="artifacts/03-auto-dismiss.png" alt="03-03-提示会自己消失" width="720">

[原图](artifacts/03-auto-dismiss.png) · 通过 · 差异 69444 px (3.215%) 区块 4 · 判据 成功提示 3.5 s 后自动淡出，5.5 s 的快门里提示条已不在，页面其余部分不变

提示出现时 / 5.5 s 后

### 04 04 四档提示的图标与颜色

<img src="artifacts/04-notice-levels.png" alt="04-04-四档提示的图标与颜色" width="640">

[原图](artifacts/04-notice-levels.png) · 通过 · 判据 成功=灰色对勾圆圈、信息=灰色 i、警告=橙色空心三角、错误=橙色实心三角；文案与 × 按钮不变；成功与信息用次要文字色，不再像警告

状态矩阵 成功 success / 信息 info / 警告 warning / 错误 error

### 05 05 组字期间行首图形细节（2x）

<img src="artifacts/05-ime-glyph-zoom.png" alt="05-05-组字期间行首图形细节2x" width="429">

[原图](artifacts/05-ime-glyph-zoom.png) · 通过 · 判据 组字串未上屏时六种图形都在自己那一行：空框 ×3 / 🔄 / 🧪 / ⏳；图形与正文左缘对齐、行高不变

细节放大 1 块 x2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-ime-task-glyph.png` | 同一钩子（SILVICS_SELFTEST=issue97-ime）在 0.17.3 与修复后各跑一次；左边缺图形的正是 - [[X]] / [[X]] 两种写法，右边齐了 | 差异 2511 px (0.116%) 区块 7 |
| `artifacts/02-success-notice.png` | 修复前 0.17.3 / 修复后 | 差异 2333 px (0.108%) 区块 1 |
| `artifacts/03-auto-dismiss.png` | 提示出现时 / 5.5 s 后 | 差异 69444 px (3.215%) 区块 4 |
| `artifacts/04-notice-levels.png` | 状态矩阵 成功 success / 信息 info / 警告 warning / 错误 error | — |
| `artifacts/05-ime-glyph-zoom.png` | 细节放大 1 块 x2 | — |
