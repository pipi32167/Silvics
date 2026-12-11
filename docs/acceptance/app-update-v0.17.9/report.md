# silvics · feat/issue-106-app-update 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 1f2ffd6 |
| 验收时间 | 2026-12-11 08:05 CST |
| 环境 | macOS 27.2 / Debug / 苔绿浅色 / 离屏 2x / 设置窗最小内容 620x520 |
| 数据 | 沙箱库 /tmp/silvics-106-final-shots/<状态>/silvics.sqlite；沙箱 vault；SILVICS_NO_SYNC=1、SILVICS_NO_UPDATE=1；取证前后 defaults 均无 silvics.updates.settings |
| 版本 | 0.17.9 (394)；未发版，更新目标 0.18.0 为夹具 |
| 缓存版本 | 全量 Debug XCTest（排除 FontInstallScriptTests 27 条）：1667 条 / 0 失败 / TEST SUCCEEDED；更新专项 39 条全过 |
| 验收人 | pi worker |

## 结论

通过 6 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 已是最新 / 正在检查 / 发现新版本 三态 | 状态图标与文案区分已是最新 0.17.9、正在检查、发现新版本 0.18.0；检查中不重复触发；发现新版本时同时给出「检查更新」与「下载并更新」 | 通过 | `artifacts/01-关于页更新状态矩阵.png` |
| 02 | 自动更新关闭时不自动下载 | 自动更新默认关闭；发现新版本后停在「发现新版本」，不进入下载，手动按钮仍可用 | 通过 | `artifacts/01-关于页更新状态矩阵.png` |
| 03 | 下载中与已就绪待退出安装 | 下载中显示 0.18.0 与百分比、禁用重复下载；下载完成后显示「退出时安装」并说明不会自动重新启动；点「更新到 0.18.0」可立即手动更新 | 通过 | `artifacts/01-关于页更新状态矩阵.png` |
| 04 | 下载失败可重试且保留当前版本 | 失败态给出原因、重试按钮与发布说明入口；文案明确当前版本仍可用 | 通过 | `artifacts/01-关于页更新状态矩阵.png` |
| 05 | 设置导航与位置 | 侧栏仍是 外观 / 剪藏 / AI 提问 / 模型服务 / 同步 / 关于 六项，关于选中；更新区在版本卡之下、数据区之上；没有新增设置页 | 通过 | `artifacts/01-关于页更新状态矩阵.png` |
| 06 | 最小窗口 620x520 可操作 | 设置窗最小内容 620x520 时，自动更新行、状态行、按钮与两行说明都不截断，按钮可点 | 通过 | `artifacts/01-关于页更新状态矩阵.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 字体安装脚本测试 | 全量 1694 条全跑 | 跳过 FontInstallScriptTests 27 条 | 环境阻塞，已披露；其余 1667 条全过 | 缺 |
| 自动更新开关截图 | 截图直接显示开关为开 | 离屏自绘把 NSSwitch 一律画成关闭（同页其他开关同样） | 取证通道限制，不是状态错误；由“退出时安装”文案与协调器单测证明 | 缺 |
| 真实安装 | 真实下载并替换 /Applications | 未执行真实 Release 下载；单测用夹具覆盖校验、替换、回滚 | 未做真机端到端，见未覆盖 | 缺 |
| 版本号 | 发版后写入新版本 | 未发版，仍为 0.17.9 (394) | 本轮不发布，0.18.0 仅作状态夹具 | 缺 |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 真实网络下载完整 DMG 并替换 /Applications/Silvics.app | 未在本轮执行真实 Release 下载与安装；单测覆盖校验、替换、回滚、不降级 |
| /Applications 之外、root、sudo、App Translocation、Debug 产物自更新 | 设计上拒绝，未逐项真机演练 |
| FontInstallScriptTests 27 条 | 外部卷上启动 /bin/bash 安装脚本卡在 open，30 分钟上限内无法完成 |

## 复现命令

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test -skip-testing:SilvicsTests/FontInstallScriptTests
SANDBOX=/tmp/silvics-106-shots/ready; mkdir -p "$SANDBOX"; SILVICS_DB="$SANDBOX/silvics.sqlite" SILVICS_VAULT="$SANDBOX/vault" SILVICS_NO_SYNC=1 SILVICS_NO_UPDATE=1 SILVICS_CAPTURE=/tmp/reports/silvics-106/raw/ready.png SILVICS_SHOW=settings-about SILVICS_UPDATE_STATE=ready SILVICS_UPDATE_AUTO=1 SILVICS_UPDATE_VERSION=0.18.0 /Volumes/WD_BLACK_2T/tmp/Xcode/Build/Products/Debug/Silvics.app/Contents/MacOS/Silvics
defaults read com.silvics.app silvics.updates.settings  # 取证前后都应报 key 不存在
```

## 证据图

### 01–06 关于页更新区六态、导航与最小窗口总览

<img src="artifacts/01-关于页更新状态矩阵.png" alt="06-最小窗口-620x520-可操作" width="436">

[原图](artifacts/01-关于页更新状态矩阵.png) · 通过 · 判据 设置窗最小内容 620x520 时，自动更新行、状态行、按钮与两行说明都不截断，按钮可点

六态取自 DEBUG 注入；截图为离屏自绘，NSSwitch 一律画成关闭（同页其他开关同样如此），开关真实状态由状态文案与协调器用例验证。

### 01–06 关于页更新区六态、导航与最小窗口总览

<img src="artifacts/01-关于页更新状态矩阵.png" alt="06-最小窗口-620x520-可操作" width="436">

[原图](artifacts/01-关于页更新状态矩阵.png) · 通过 · 判据 设置窗最小内容 620x520 时，自动更新行、状态行、按钮与两行说明都不截断，按钮可点

状态矩阵 已是最新 0.17.9 / 正在检查 / 发现 0.18.0（自动更新关） / 正在下载 42% / 已下载，退出时安装 / 更新失败，可重试

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-关于页更新状态矩阵.png` | 六态取自 DEBUG 注入；截图为离屏自绘，NSSwitch 一律画成关闭（同页其他开关同样如此），开关真实状态由状态文案与协调器用例验证。 | — |
| `artifacts/01-关于页更新状态矩阵.png` | 状态矩阵 已是最新 0.17.9 / 正在检查 / 发现 0.18.0（自动更新关） / 正在下载 42% / 已下载，退出时安装 / 更新失败，可重试 | — |
