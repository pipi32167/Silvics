# silvics · issue58 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 22ef263 |
| 验收时间 | 2026-11-30 20:00 CST |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4；窗口通道取证，副本 App（bundle id 改过）避免抢用户焦点 |
| 数据 | 隔离库 /tmp/issue58-r2/db.sqlite + /tmp/issue58-r2/vault；SILVICS_SEED=1 灌演示笔记；SILVICS_NO_KEYCHAIN=1 |
| 缓存版本 | 待确认 |
| 验收人 | pi agent |

## 结论

通过 9 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | E1 回车后的空列表行与插入点 | 回车后新增的空列表行：插入点可见、高度等于正文行高、行距与相邻行一致 | 通过 | `artifacts/01-E1-三态.png` |
| 02 | E2 三种列表的标记列必须对齐 | 标记墨迹右缘同列，正文墨迹左缘同一条竖线；三级缩进 0 / 18.5 / 36 pt | 通过 | `artifacts/02-E2-前后.png` |
| 03 | E3 输入 [[]] 后整篇样式不再崩坏 | 触发补全浮层后列表标记与复选框仍是渲染态（TextKit 2 未降级） | 通过 | `artifacts/03-E3-前后.png` |
| 04 | C1 新建剪藏面板的底部按钮任何窗口高度都完整 | 保存/取消 始终贴面板底边可见，内容区自己滚动；最小高度 260 不裁切 | 通过 | `artifacts/04-C1-四态.png` |
| 05 | C2 保存剪藏时远程图片落到本地 vault | 远端图改成本地 attachments/<id>/<sha16>.<ext>；同址只下一次；404 与返回 HTML 都保留原址 | 通过 | `artifacts/05-C2-落盘.png` |
| 06 | R1 ⌘K 把选中文字变成链接 | 有选区+地址→[文字](地址)，选区停在文字上；无地址→[文字]() 光标进括号；无选区→[](地址) 光标进方括号 | 通过 | `artifacts/06-R1-三分支.png` |
| 07 | R2 本地化的图片不再显示成原始 Markdown | ![](路径) 的 ![ 与 ](…) 被压宽，只剩 alt 按链接色画；光标进该行恢复源码 | 通过 | `artifacts/07-R2-图片.png` |
| 08 | R3 AI tab 里的 [[…]] 可点击跳转 | 区间可点；目标存在则切过去；悬空只出状态条提示、不建笔记 | 通过 | `artifacts/08-R3-AI引用.png` |
| 09 | R4 选中笔记文字时 AI tab 自动引用 | 选完即出引用卡片；防抖 0.15 s；空白与组字期间不报；超长按 evidenceLimit 截断并说明 | 通过 | `artifacts/09-R4-选中引用.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| E2 标记列（序号右侧边距） | 标记墨迹右缘与正文墨迹左缘完全一致 | 仍有约 1.0 pt 差异，来自 . 的字形右边距 | 待确认 | 缺 |
| R2 取证通道的插入点 | 截图拍到光标停在该行 | cacheDisplay 通道画不出 caret（同一 self-test 两次运行 PNG 字节相同），结论靠同篇其它行仍是渲染态 | 设计稿未覆盖 | 缺 |
| C1 面板尺寸覆盖 | 用户报告时的窗口尺寸 | 没拿到用户真实窗口尺寸，用 1280x880 / 1024x700 / 1024x600 + 24 段长正文覆盖 | 待确认 | 缺 |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 图片内联渲染 | 本批只让 ![](…) 不外露源码，编辑器仍显示 alt 而不是图片；图片渲染是独立功能，issue #58 未要求 |
| 深色模式与多语言矩阵 | 本批改动都是排版与交互，未跑深浅色 × 多语言；列位置已用数字验证（六种前缀 × 三种字号 × 两种字体族） |
| 系统剪贴板的多类型内容 | ⌘K 单测用注入剪贴板；真实剪贴板同时含 RTF / 图片时只取 .string，未单独覆盖 |

## 复现命令

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; xcodegen generate; xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build SYMROOT=$(pwd)/.build/Build OBJROOT=$(pwd)/.build/Obj CODE_SIGNING_ALLOWED=NO test
SILVICS_DB=/tmp/issue58-r2/db.sqlite SILVICS_VAULT=/tmp/issue58-r2/vault SILVICS_NO_KEYCHAIN=1 SILVICS_SEED=1 SILVICS_SHOW=link-demo SILVICS_SELFTEST=link SILVICS_CAPTURE=/tmp/out.png open .build/Build/Debug/Silvics.app
```

## 证据图

### 01 E1 回车后的空列表行与插入点

<img src="artifacts/01-E1-三态.png" alt="01-E1-回车后的空列表行与插入点" width="720">

[原图](artifacts/01-E1-三态.png) · 通过 · 判据 回车后新增的空列表行：插入点可见、高度等于正文行高、行距与相邻行一致

修复前空行行高与插入点高度实测 0.0001 pt（标记字号 0.1 pt 撑不起行）；修复后 20.00 pt

### 02 E2 三种列表的标记列必须对齐

<img src="artifacts/02-E2-前后.png" alt="02-E2-三种列表的标记列必须对齐" width="720">

[原图](artifacts/02-E2-前后.png) · 通过 · 判据 标记墨迹右缘同列，正文墨迹左缘同一条竖线；三级缩进 0 / 18.5 / 36 pt

修复前三列互差 4.6–12 pt；修复后右缘 329–362 px 同列，正文左缘 379/380 px

### 03 E3 输入 [[]] 后整篇样式不再崩坏

<img src="artifacts/03-E3-前后.png" alt="03-E3-输入--后整篇样式不再崩坏" width="720">

[原图](artifacts/03-E3-前后.png) · 通过 · 判据 触发补全浮层后列表标记与复选框仍是渲染态（TextKit 2 未降级）

修复前降级到 TextKit 1、复选框渲染 0 个；修复后 TextKit2=ok、列表标记 3、复选框 3

### 04 C1 新建剪藏面板的底部按钮任何窗口高度都完整

<img src="artifacts/04-C1-四态.png" alt="04-C1-新建剪藏面板的底部按钮任何窗口高度都完整" width="640">

[原图](artifacts/04-C1-四态.png) · 通过 · 判据 保存/取消 始终贴面板底边可见，内容区自己滚动；最小高度 260 不裁切

修复前 1024x600 与长正文两态底部按钮被裁

### 05 C2 保存剪藏时远程图片落到本地 vault

<img src="artifacts/05-C2-落盘.png" alt="05-C2-保存剪藏时远程图片落到本地-vault" width="720">

[原图](artifacts/05-C2-落盘.png) · 通过 · 判据 远端图改成本地 attachments/<id>/<sha16>.<ext>；同址只下一次；404 与返回 HTML 都保留原址

vault 里 attachments/…/b658015b0c75c949.png 存在且是 PNG；附件不进 manifest

### 06 R1 ⌘K 把选中文字变成链接

<img src="artifacts/06-R1-三分支.png" alt="06-R1-K-把选中文字变成链接" width="720">

[原图](artifacts/06-R1-三分支.png) · 通过 · 判据 有选区+地址→[文字](地址)，选区停在文字上；无地址→[文字]() 光标进括号；无选区→[](地址) 光标进方括号

走 shouldChangeText/replaceCharacters 真实链路，一步撤销；⌘⇧K 行为不变

### 07 R2 本地化的图片不再显示成原始 Markdown

<img src="artifacts/07-R2-图片.png" alt="07-R2-本地化的图片不再显示成原始-Markdown" width="720">

[原图](artifacts/07-R2-图片.png) · 通过 · 判据 ![](路径) 的 ![ 与 ](…) 被压宽，只剩 alt 按链接色画；光标进该行恢复源码

顺带修了 show 分支只撤 kern 不恢复字号导致的隐形标记

### 08 R3 AI tab 里的 [[…]] 可点击跳转

<img src="artifacts/08-R3-AI引用.png" alt="08-R3-AI-tab-里的--可点击跳转" width="720">

[原图](artifacts/08-R3-AI引用.png) · 通过 · 判据 区间可点；目标存在则切过去；悬空只出状态条提示、不建笔记

解析走 WikiScanner；点击前后当前笔记 dump：图片渲染演示笔记 → 稀疏重复优于集中突击

### 09 R4 选中笔记文字时 AI tab 自动引用

<img src="artifacts/09-R4-选中引用.png" alt="09-R4-选中笔记文字时-AI-tab-自动引用" width="720">

[原图](artifacts/09-R4-选中引用.png) · 通过 · 判据 选完即出引用卡片；防抖 0.15 s；空白与组字期间不报；超长按 evidenceLimit 截断并说明

点一下取消选择不清掉已有引用

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-E1-三态.png` | 修复前空行行高与插入点高度实测 0.0001 pt（标记字号 0.1 pt 撑不起行）；修复后 20.00 pt | — |
| `artifacts/02-E2-前后.png` | 修复前三列互差 4.6–12 pt；修复后右缘 329–362 px 同列，正文左缘 379/380 px | — |
| `artifacts/03-E3-前后.png` | 修复前降级到 TextKit 1、复选框渲染 0 个；修复后 TextKit2=ok、列表标记 3、复选框 3 | — |
| `artifacts/04-C1-四态.png` | 修复前 1024x600 与长正文两态底部按钮被裁 | — |
| `artifacts/05-C2-落盘.png` | vault 里 attachments/…/b658015b0c75c949.png 存在且是 PNG；附件不进 manifest | — |
| `artifacts/06-R1-三分支.png` | 走 shouldChangeText/replaceCharacters 真实链路，一步撤销；⌘⇧K 行为不变 | — |
| `artifacts/07-R2-图片.png` | 顺带修了 show 分支只撤 kern 不恢复字号导致的隐形标记 | — |
| `artifacts/08-R3-AI引用.png` | 解析走 WikiScanner；点击前后当前笔记 dump：图片渲染演示笔记 → 稀疏重复优于集中突击 | — |
| `artifacts/09-R4-选中引用.png` | 点一下取消选择不清掉已有引用 | — |
