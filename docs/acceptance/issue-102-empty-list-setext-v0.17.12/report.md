# silvics · fix/issue-102-experience 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 32e2ff1 |
| 验收时间 | 2026-12-11 12:44 CST |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4 / Debug / App Sandbox 关 |
| 数据 | SILVICS_DB + SILVICS_VAULT 都在 /tmp 下的独立沙箱，SILVICS_NO_SYNC=1；正文 = `技术细节包含但不限于\n- \n\n真标题\n---\n`（issue 原样 + 一段真 Setext 做对照） |
| 缓存版本 | SPM SourcePackages 从主工作区 .build/SourcePackages 复制过来 |
| 验收人 | pi |

## 结论

通过 5 项，不通过 0 项，待确认 0 项，未覆盖 4 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 普通段落 + 空列表行：修复前后整窗对比 | 第一行「技术细节包含但不限于」保持正文字号（16.5 pt），与下面真 Setext「真标题」明显不同字号；空列表行仍是可编辑的列表行；正文一个字不改 | 通过 | `artifacts/01-空列表行-修复前后-整窗.png` |
| 04 | 正文区 4x：第一行字号 / 段高 / 行距对照 | 第一行与空列表行的行距、字号按正文排；空列表行只画一个项目符号，符号与插入点在一行 | 通过 | `artifacts/02-正文区-字号对比-4x.png` |
| 05 | 在空列表行敲 12：两种实现的「恢复正常」态一致 | 键入后第一行都是正文字号；列表行变成 `- 12` 且插入点在行尾；两图除行首编号外没有差异 | 通过 | `artifacts/03-键入后-两种实现一致.png` |
| 06 | 修复后：空列表行 → 键入 12 | 两态第一行字号、段高、大纲完全不变；空列表行始终是一个可编辑列表行 | 通过 | `artifacts/04-新实现-空行到键入-状态矩阵.png` |
| 09 | 真 Setext（甲\n---）未被带走：4x | `真标题` 仍按 H2 排字，下划线行 `---` 折殁、不占高；两种实现逐像素一致 | 通过 | `artifacts/05-真Setext-4x.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 深色外观 / 其他字体 | 只取默认主题（苔绿浅色 + 文楷）的图；本条改的是区间判定（字与段高），与配色、字体无关 |
| 系统输入法真机敲字 | 自检用 NSEvent.keyDown 投递真按键（与用户同一条 keyDown → insertText 链路），没有经过输入法组字；组字期间的空列表行不在本条范围内（相关回归在 Issue97ImeTests） |
| CRLF 正文里的列表行渲染 | CRLF 只保证「不变成标题」（Issue102EmptyListUnderlineTests 有用例）。逐行扫描按 `\n` 切行（WikiScanner.lineRanges），CRLF 下一行都切不出来，列表行本来就不识别 —— 这是独立的既有缺陷，不在本条范围内 |
| 引用行里的 `> - ` | 同样只保证不变成标题。逐行扫描的列表正则不允许 `> ` 前缀，所以 `> - ` 本来就不画项目符号（与 `> - 甲` 一致）；要它变成列表行是另一个需求的判断 |

## 复现命令

```bash
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build -clonedSourcePackagesDirPath .build/SourcePackages SYMROOT=$PWD/.build/Build/Products OBJROOT=$PWD/.build/Build/Intermediates CODE_SIGNING_ALLOWED=NO -only-testing:SilvicsTests/Issue102EmptyListUnderlineTests test
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build -clonedSourcePackagesDirPath .build/SourcePackages SYMROOT=$PWD/.build/Build/Products OBJROOT=$PWD/.build/Build/Intermediates CODE_SIGNING_ALLOWED=NO build
SANDBOX=/tmp/silvics102/sandbox-new; SILVICS_DB=$SANDBOX/silvics.sqlite SILVICS_VAULT=$SANDBOX/vault SILVICS_NO_SYNC=1 SILVICS_SHOW=issue102-demo SILVICS_SELFTEST=issue102 SILVICS_CAPTURE=/tmp/silvics102/shots-new/shot.png SILVICS_QUIT_AFTER_SELFTEST=1 .build/Build/Products/Debug/Silvics.app/Contents/MacOS/Silvics
```

## 证据图

### 01 普通段落 + 空列表行：修复前后整窗对比

<img src="artifacts/01-空列表行-修复前后-整窗.png" alt="01-普通段落--空列表行修复前后整窗对比" width="720">

[原图](artifacts/01-空列表行-修复前后-整窗.png) · 通过 · 差异 12611 px (0.243%) 区块 5 · 判据 第一行「技术细节包含但不限于」保持正文字号（16.5 pt），与下面真 Setext「真标题」明显不同字号；空列表行仍是可编辑的列表行；正文一个字不改

修复前第一行按 H2 排字（23.1 pt、段高 27），与「真标题」一个字号；修复后回到 16.5 pt / 段高 19

### 细节放大 1 块 x4

<img src="artifacts/02-raw-修复前-裁剪.png" alt="细节放大-1-块-x4" width="640">

[原图](artifacts/02-raw-修复前-裁剪.png) ·

### 细节放大 1 块 x4

<img src="artifacts/02-raw-修复后-裁剪.png" alt="细节放大-1-块-x4" width="640">

[原图](artifacts/02-raw-修复后-裁剪.png) ·

### 04 正文区 4x：第一行字号 / 段高 / 行距对照

<img src="artifacts/02-正文区-字号对比-4x.png" alt="04-正文区-4x第一行字号-段高-行距对照" width="720">

[原图](artifacts/02-正文区-字号对比-4x.png) · 通过 · 判据 第一行与空列表行的行距、字号按正文排；空列表行只画一个项目符号，符号与插入点在一行

修复前第一行占一整段标题行高、下面空出一截；修复后两行紧挨着，字号与正文一致

### 05 在空列表行敲 12：两种实现的「恢复正常」态一致

<img src="artifacts/03-键入后-两种实现一致.png" alt="05-在空列表行敲-12两种实现的恢复正常态一致" width="720">

[原图](artifacts/03-键入后-两种实现一致.png) · 通过 · 差异 0 px (0.000%) 区块 0 · 判据 键入后第一行都是正文字号；列表行变成 `- 12` 且插入点在行尾；两图除行首编号外没有差异

修复前靠「敲一个字」才恢复，修复后从空行开始就是正常字号 —— 字号不再随有没有敲字跳变

### 06 修复后：空列表行 → 键入 12

<img src="artifacts/04-新实现-空行到键入-状态矩阵.png" alt="06-修复后空列表行--键入-12" width="720">

[原图](artifacts/04-新实现-空行到键入-状态矩阵.png) · 通过 · 判据 两态第一行字号、段高、大纲完全不变；空列表行始终是一个可编辑列表行

自检日志：两次都是 第一行字号=16.50 段高=19.00，标题只有 2@15（真 Setext），大纲只有「真标题」

### 细节放大 1 块 x4

<img src="artifacts/05-raw-修复前-真标题.png" alt="细节放大-1-块-x4" width="640">

[原图](artifacts/05-raw-修复前-真标题.png) ·

### 细节放大 1 块 x4

<img src="artifacts/05-raw-修复后-真标题.png" alt="细节放大-1-块-x4" width="640">

[原图](artifacts/05-raw-修复后-真标题.png) ·

### 09 真 Setext（甲\n---）未被带走：4x

<img src="artifacts/05-真Setext-4x.png" alt="09-真-Setext甲-n---未被带走4x" width="720">

[原图](artifacts/05-真Setext-4x.png) · 通过 · 判据 `真标题` 仍按 H2 排字，下划线行 `---` 折殁、不占高；两种实现逐像素一致

窄判据只认「一个 `-` + 空白」的空列表行；`---` / `===` / 裸 `-` 仍是真 Setext

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-空列表行-修复前后-整窗.png` | 修复前第一行按 H2 排字（23.1 pt、段高 27），与「真标题」一个字号；修复后回到 16.5 pt / 段高 19 | 差异 12611 px (0.243%) 区块 5 |
| `artifacts/02-raw-修复前-裁剪.png` | 细节放大 1 块 x4 | — |
| `artifacts/02-raw-修复后-裁剪.png` | 细节放大 1 块 x4 | — |
| `artifacts/02-正文区-字号对比-4x.png` | 修复前第一行占一整段标题行高、下面空出一截；修复后两行紧挨着，字号与正文一致 | — |
| `artifacts/03-键入后-两种实现一致.png` | 修复前靠「敲一个字」才恢复，修复后从空行开始就是正常字号 —— 字号不再随有没有敲字跳变 | 差异 0 px (0.000%) 区块 0 |
| `artifacts/04-新实现-空行到键入-状态矩阵.png` | 自检日志：两次都是 第一行字号=16.50 段高=19.00，标题只有 2@15（真 Setext），大纲只有「真标题」 | — |
| `artifacts/05-raw-修复前-真标题.png` | 细节放大 1 块 x4 | — |
| `artifacts/05-raw-修复后-真标题.png` | 细节放大 1 块 x4 | — |
| `artifacts/05-真Setext-4x.png` | 窄判据只认「一个 `-` + 空白」的空列表行；`---` / `===` / 裸 `-` 仍是真 Setext | — |
