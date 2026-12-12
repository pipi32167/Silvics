# silvics · fix/issue-102-experience 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 32e2ff1 |
| 验收时间 | 2026-12-11 18:53 CST |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4 / Debug / App Sandbox 关 |
| 数据 | 独立库 + vault + SILVICS_NO_SYNC=1；用重新标识并重签的测试包（CFBundleIdentifier=com.silvics.app.capture102i4）运行，状态由 SILVICS_SHOW=issue102-long + SILVICS_LONG_REPLY_STATE 摆出。取证前后对生产域 com.silvics.app 做了 plist 备份与逐键比对：本取证没有写入该域（vaultPath / remoteURL / 导航 / 外观均未变；唯一变化是 用户正在运行的生产 App 自己刷新的 lastSyncedAt）。测试域 com.silvics.app.capture102i4 已删除。 |
| 缓存版本 | SPM SourcePackages 复用 worktree .build/SourcePackages |
| 验收人 | pi |

## 结论

通过 5 项，不通过 0 项，待确认 0 项，未覆盖 4 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 短回答不出按钮；长回答默认收起，点开是完整正文 | 短回答没有「展开」；长回答收起时只露前 8 行并给「展开」；展开后同一份正文完整显示，末尾给「收起」 | 通过 | `artifacts/01-短回答与收起展开.png` |
| 02 | 长回答默认收起：前 8 行 + 「展开」 | 只露前 8 行；底部有「展开」；正文照常渲染；不出现字符截断 | 通过 | `artifacts/02-面板细节-收起.png` |
| 03 | 长回答展开：完整正文 + 「收起」 | 代码块、表格、引用、`[[ ]]` 链接都完整渲染；末尾有「收起」；正文没有被截断 | 通过 | `artifacts/03-面板细节-展开.png` |
| 04 | 短回答不出「展开」 | 五行以内直接完整显示；没有展开按钮，也不裁正文 | 通过 | `artifacts/04-面板细节-短回答.png` |
| 05 | 窄栏 302 pt：同一段长文字仍然收起 | 窄栏里仍然只露前 8 行，底部有「展开」；按钮没有被面板边缘裁掉 | 通过 | `artifacts/05-面板细节-窄栏收起.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 比 302 pt 更窄的面板（旧四栏骨架的 200 pt） | 默认界面右栏固定 302 pt；更窄的可用宽度由 `Issue102LongReplyLayoutTests` 在 220 pt 排版宽度上验证（同一段长文字溢出、宽栏不溢出），未单独截图 |
| 收起 / 展开按钮的真实键盘与 AX 点击录屏 | 按钮走 SwiftUI Button（有 accessibilityLabel、accessibilityIdentifier），状态切换由 `Issue102LongReplyStateTests` 直接驱动 AppState；没有在取证进程里注入真实按键事件 |
| 深色外观 / 其他主题 | 按要求只取默认主题（苔绿浅色）；本条改的是高度裁剪与按钮，与配色无关 |
| 实时流式草稿的折叠 | 流式草稿按要求永远完整显示；本条只折落库的已完成回答 |

## 复现命令

```bash
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build -clonedSourcePackagesDirPath .build/SourcePackages CODE_SIGNING_ALLOWED=NO -only-testing:SilvicsTests/Issue102LongReplyLayoutTests -only-testing:SilvicsTests/Issue102LongReplyStateTests -only-testing:SilvicsTests/Issue50Tests -only-testing:SilvicsTests/Issue60SpacingTests -only-testing:SilvicsTests/Issue102StreamAppTests test
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build -clonedSourcePackagesDirPath .build/SourcePackages CODE_SIGNING_ALLOWED=NO build
# 用重新标识并重签的测试包运行，避免写生产域 com.silvics.app
CAP=/tmp/silvics102i4/app/SilvicsCapture.app; /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.silvics.app.capture102i4" "$CAP/Contents/Info.plist"; codesign --force --deep --sign - --identifier com.silvics.app.capture102i4 "$CAP"
S=/tmp/silvics102i4/sandbox-collapsed; SILVICS_DB=$S/silvics.sqlite SILVICS_VAULT=$S/vault SILVICS_NO_SYNC=1 SILVICS_SHOW=issue102-long SILVICS_LONG_REPLY_STATE=collapsed SILVICS_REFINED_PANEL=ai SILVICS_WINDOW_SIZE=1440x900 SILVICS_CAPTURE=/tmp/silvics102i4/shots/collapsed.png "$CAP/Contents/MacOS/Silvics"
# 其余状态：SILVICS_LONG_REPLY_STATE=short|expanded；展开态加 SILVICS_AI_PANEL_SCROLL=bottom 滚到「收起」
# 本批相关用例：Executed 57 tests, with 0 failures（Issue102LongReplyLayout/State + Issue50 + Issue60Spacing + Issue102StreamApp）
```

## 证据图

### 01 短回答不出按钮；长回答默认收起，点开是完整正文

<img src="artifacts/01-短回答与收起展开.png" alt="01-短回答不出按钮长回答默认收起点开是完整正文" width="720">

[原图](artifacts/01-短回答与收起展开.png) · 通过 · 判据 短回答没有「展开」；长回答收起时只露前 8 行并给「展开」；展开后同一份正文完整显示，末尾给「收起」

同一份会话，只换回答长度与展开状态；默认主题

### 02 长回答默认收起：前 8 行 + 「展开」

<img src="artifacts/02-面板细节-收起.png" alt="02-长回答默认收起前-8-行--展开" width="464">

[原图](artifacts/02-面板细节-收起.png) · 通过 · 判据 只露前 8 行；底部有「展开」；正文照常渲染；不出现字符截断

收起态：前 8 行与「展开」

### 03 长回答展开：完整正文 + 「收起」

<img src="artifacts/03-面板细节-展开.png" alt="03-长回答展开完整正文--收起" width="313">

[原图](artifacts/03-面板细节-展开.png) · 通过 · 判据 代码块、表格、引用、`[[ ]]` 链接都完整渲染；末尾有「收起」；正文没有被截断

展开态：代码块、表格、引用、链接与「收起」

### 04 短回答不出「展开」

<img src="artifacts/04-面板细节-短回答.png" alt="04-短回答不出展开" width="496">

[原图](artifacts/04-面板细节-短回答.png) · 通过 · 判据 五行以内直接完整显示；没有展开按钮，也不裁正文

短回答：不出「展开」

### 05 窄栏 302 pt：同一段长文字仍然收起

<img src="artifacts/05-面板细节-窄栏收起.png" alt="05-窄栏-302-pt同一段长文字仍然收起" width="322">

[原图](artifacts/05-面板细节-窄栏收起.png) · 通过 · 判据 窄栏里仍然只露前 8 行，底部有「展开」；按钮没有被面板边缘裁掉

1000×900 窄窗口：右栏 302 pt 仍收起

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-短回答与收起展开.png` | 同一份会话，只换回答长度与展开状态；默认主题 | — |
| `artifacts/02-面板细节-收起.png` | 收起态：前 8 行与「展开」 | — |
| `artifacts/03-面板细节-展开.png` | 展开态：代码块、表格、引用、链接与「收起」 | — |
| `artifacts/04-面板细节-短回答.png` | 短回答：不出「展开」 | — |
| `artifacts/05-面板细节-窄栏收起.png` | 1000×900 窄窗口：右栏 302 pt 仍收起 | — |
