# Silvics · fix/issue-73-templates-sync 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 0a475d2 |
| 验收时间 | 2026-12-04 09:26 CST |
| 环境 | macOS 27 / Xcode 27.2 / Debug 本地构建 |
| 数据 | drill 双设备 /tmp/reports/silvics-tpl-sync-drill/vaults |
| 缓存版本 | 待确认 |
| 验收人 | agent |

## 结论

通过 2 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 01 三态矩阵：A 有模板 / B 同步前为空 / B 同步后拉到 | B 同步前显示「vault 里还没有模板」且计数 0；B 同步后与 A 一样出现「工作 order 1」「生活 order 2」两行，计数 2 | 通过 | `artifacts/01-三态矩阵.png` |
| 02 | 02 模板行细节 2x：B 同步后 | 两行模板的名字、order、正文摘要与 A 侧一致（工作 order 1 / 写批次 7 的测试；生活 order 2 / 买咖啡豆） | 通过 | `artifacts/02-模板行2x.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 面板开着时同步自动刷新列表 | 触发同步要写真实 UserDefaults（silvics.sync.settings 里的 vaultPath），取证会污染用户设置。该行为由 onChange(lastSyncedAt) + loadAll 保证，用同步报告与单测覆盖，未截图。 |
| 模板顺序/勾选记忆跨设备 | JournalTemplateMemory 是「下次新建用哪些」的本机偏好，存 UserDefaults，按设计不参与同步；面板截图里 A/B 勾选一致只是两边默认取 order 最小的前两个。 |
| 深色 / 其他主题 | 按项目约定只验默认主题（苔绿浅色）。 |

## 复现命令

```bash
SILVICS_TEMPLATE_SYNC_DRILL=/tmp/reports/silvics-tpl-sync-drill/vaults .build/Build/Products/Debug/Silvics.app/Contents/MacOS/Silvics > /tmp/reports/silvics-tpl-sync-drill/drill.log 2>&1; echo exit=$?; cat /tmp/reports/silvics-tpl-sync-drill/drill.log
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test -only-testing:SilvicsTests/TemplateSyncTests
```

## 证据图

### 01 01 三态矩阵：A 有模板 / B 同步前为空 / B 同步后拉到

<img src="artifacts/01-三态矩阵.png" alt="01-01-三态矩阵A-有模板-B-同步前为空-B-同步后拉到" width="640">

[原图](artifacts/01-三态矩阵.png) · 通过 · 判据 B 同步前显示「vault 里还没有模板」且计数 0；B 同步后与 A 一样出现「工作 order 1」「生活 order 2」两行，计数 2

同一份 drill vault：device-a 写模板，device-b 经本地 bare 仓库同步

### 02 02 模板行细节 2x：B 同步后

<img src="artifacts/02-模板行2x.png" alt="02-02-模板行细节-2xB-同步后" width="640">

[原图](artifacts/02-模板行2x.png) · 通过 · 判据 两行模板的名字、order、正文摘要与 A 侧一致（工作 order 1 / 写批次 7 的测试；生活 order 2 / 买咖啡豆）

细节放大 1 块 x2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-三态矩阵.png` | 同一份 drill vault：device-a 写模板，device-b 经本地 bare 仓库同步 | — |
| `artifacts/02-模板行2x.png` | 细节放大 1 块 x2 | — |
