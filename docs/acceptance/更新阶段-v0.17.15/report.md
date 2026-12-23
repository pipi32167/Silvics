# silvics · main 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | e18859705c1eba082e59b14fafa9ce61402eeded |
| 验收时间 | 2026-12-23 16:22 CST |
| 环境 | macOS 27.2.1 / Xcode 27.2 / Swift 6.4 / 1360x1200 @2x（680x600 pt 设置窗），默认主题（苔绿浅色） |
| 数据 | DEBUG 夹具：SILVICS_UPDATE_STATE 取 available、downloading、verifying、preparing、ready、error，SILVICS_UPDATE_VERSION=0.18.0，统一 SILVICS_UPDATE_AUTO=1（自动更新开启，对应 issue #118 的自动更新路径）；每态独立 /tmp 沙箱（SILVICS_DB、SILVICS_VAULT、SILVICS_NO_SYNC=1），独立 bundle id 副本 com.silvics.app.capture118；不写真实库、vault、UserDefaults |
| 缓存版本 | 不适用（macOS 原生应用） |
| 验收人 | agent |

## 结论

通过 2 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 更新阶段文案按序切换（available → downloading → verifying → preparing） | available 显示「发现新版本 0.18.0」与「下载并更新」；downloading 显示「正在下载 0.18.0（42%）」、检查更新禁用、主操作转圈；verifying/preparing 分别显示「正在校验更新包 0.18.0…」「正在准备更新包 0.18.0…」，不显示百分比、不停在 100%，主操作显示「正在校验…」「正在准备…」 | 通过 | `artifacts/01-update-stages-grid.png` |
| 02 | ready 待安装态与 error 失败态 | ready 显示「0.18.0 已下载，退出时安装」、「更新到 0.18.0」与「退出 Silvics 时安装 0.18.0，不会自动重新启动。」；error 显示橙色警告图标、「更新失败」、失败原因「下载失败：网络请求失败（已超时）。当前版本仍可使用。」、发布说明链接与「重试」按钮，检查更新仍可用 | 通过 | `artifacts/02-ready-error-grid.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 改前/改后同场景对照（旧版停在「正在下载 100%」） | 不触碰用户正在运行的 /Applications/Silvics.app（v0.17.14），未下载旧版包另存取证；旧版 DEBUG 夹具无 verifying/preparing 态，且 100% 停顿属于运行时异步过程，无法用状态夹具复现。改前行为由提交 e188597 的 diff 与 4 条新增单测（testLeavesDownloadingAtFullProgressAndAdvancesToPreparing 等）对照说明，本报告只出改后截图。 |
| 真实网络下载与挂载 DMG 过程的截图 | 本轮截图用 SILVICS_UPDATE_STATE 摆状态（不联网、不下载、不挂载）；真实阶段推进、失败与重试由 AppUpdateStagerTests / AppUpdateCoordinatorTests 覆盖。 |
| 深色 / 其它主题 | 按 AGENTS 约定，验收只出默认主题（苔绿浅色），不为其它主题取证。 |

## 复现命令

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate && xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS,arch=arm64" -derivedDataPath "$PWD/.build" SYMROOT="$PWD/.build/Build/Products" OBJROOT="$PWD/.build/Build/Intermediates.noindex" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build
# 全量测试（日志 /tmp/silvics-test-118.log，结果 Executed 1901 tests, with 0 failures (0 unexpected)）
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test > /tmp/silvics-test-118.log 2>&1
# 截图：复制 Debug 产物并改 bundle id（com.silvics.app.capture118），每态独立 /tmp 沙箱；用完按 pid 退出自有副本
CAP=/tmp/silvics-118-capture; DST="$CAP/SilvicsCapture118.app"; rm -rf "$CAP"; mkdir -p "$CAP"; cp -R .build/Build/Products/Debug/Silvics.app "$DST"; mv "$DST/Contents/MacOS/Silvics" "$DST/Contents/MacOS/SilvicsCapture118"; /usr/libexec/PlistBuddy -c "Set :CFBundleName SilvicsCapture118" -c "Set :CFBundleExecutable SilvicsCapture118" -c "Set :CFBundleIdentifier com.silvics.app.capture118" "$DST/Contents/Info.plist"; codesign --force --deep --sign - --identifier com.silvics.app.capture118 "$DST"
for state in available downloading verifying preparing ready error; do SANDBOX="$CAP/state-$state"; rm -rf "$SANDBOX"; mkdir -p "$SANDBOX"; open -n "$DST" --env SILVICS_DB="$SANDBOX/silvics.sqlite" --env SILVICS_VAULT="$SANDBOX/vault" --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=settings-about --env SILVICS_UPDATE_STATE="$state" --env SILVICS_UPDATE_AUTO=1 --env SILVICS_UPDATE_VERSION=0.18.0 --env SILVICS_CAPTURE="/tmp/reports/silvics-118/raw/$state.png"; sleep 4; pkill -f "$DST/Contents/MacOS/SilvicsCapture118"; done
# 设置窗截图取 raw/<state>-1.png（多窗口时 -0 为主窗口、-1 为关于设置窗）；再以 shot-compare 拼图并 finish 生成 report.md
S=~/.local/bin/shot-compare; DIR=/tmp/reports/silvics-118; $S finish --dir "$DIR"
```

## 证据图

### 01 更新阶段文案按序切换（available → downloading → verifying → preparing）

<img src="artifacts/01-update-stages-grid.png" alt="01-更新阶段文案按序切换available--downloading--verifying--preparing" width="640">

[原图](artifacts/01-update-stages-grid.png) · 通过 · 判据 available 显示「发现新版本 0.18.0」与「下载并更新」；downloading 显示「正在下载 0.18.0（42%）」、检查更新禁用、主操作转圈；verifying/preparing 分别显示「正在校验更新包 0.18.0…」「正在准备更新包 0.18.0…」，不显示百分比、不停在 100%，主操作显示「正在校验…」「正在准备…」

四态均为设置窗「关于」页更新区（默认主题，目标版本 0.18.0，自动更新开启）。每态由独立 /tmp 沙箱 + DEBUG 状态夹具启动。

### 02 ready 待安装态与 error 失败态

<img src="artifacts/02-ready-error-grid.png" alt="02-ready-待安装态与-error-失败态" width="720">

[原图](artifacts/02-ready-error-grid.png) · 通过 · 判据 ready 显示「0.18.0 已下载，退出时安装」、「更新到 0.18.0」与「退出 Silvics 时安装 0.18.0，不会自动重新启动。」；error 显示橙色警告图标、「更新失败」、失败原因「下载失败：网络请求失败（已超时）。当前版本仍可使用。」、发布说明链接与「重试」按钮，检查更新仍可用

两态同为自动更新开启；ready 对应下载→校验→准备完成后的待安装态，error 展示失败原因、发布说明与重试入口。

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-update-stages-grid.png` | 四态均为设置窗「关于」页更新区（默认主题，目标版本 0.18.0，自动更新开启）。每态由独立 /tmp 沙箱 + DEBUG 状态夹具启动。 | — |
| `artifacts/02-ready-error-grid.png` | 两态同为自动更新开启；ready 对应下载→校验→准备完成后的待安装态，error 展示失败原因、发布说明与重试入口。 | — |
