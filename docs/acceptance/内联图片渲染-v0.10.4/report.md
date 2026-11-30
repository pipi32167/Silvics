# silvics · inline-image 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 46ce9a9 |
| 验收时间 | 2026-12-01 07:17 CST |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4；窗口通道取证，副本 App 改名重签避免抢用户焦点 |
| 数据 | 隔离库 /tmp/silvics-img/db.sqlite + /tmp/silvics-img/vault；演示剪藏用现画 PNG（带尺寸标注，便于看出缩放与颠倒） |
| 缓存版本 | 待确认 |
| 验收人 | pi agent |

## 结论

通过 3 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 三种尺寸的本地图片按原比例渲染 | 宽图缩到列宽、小图不放大、超高的图被 480 pt 上限压住；正文前后文字位置不变；深色下同 | 通过 | `artifacts/01-深浅色.png` |
| 02 | 光标落进图片段落时恢复源码 | 光标进该段：撤掉行高预留、图片标记与 alt 恢复原字号；其它图片照常渲染 | 通过 | `artifacts/02-光标行回源码.png` |
| 03 | 远程 URL 与缺失文件维持 alt 文字 | http(s) 与不存在的文件都不画图、不联网、不报错，显示 alt 并保留链接色 | 通过 | `artifacts/03-远程与缺失.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 同一行夹在文字中间的图片 | 识别要求图片独占一段（一行一张）。夹在文字里的仍是 alt 文字。这是本批的明确取舍：渲染需要独占行高，夹排要把行高、基线、点击命中全部重算 |
| 超过 8 MB 的图片 | 按设计不解码（避免大文件卡住编辑），显示 alt。真实剪藏里未遇到，未单独截图 |
| GIF / WebP / SVG 等其它格式 | 只按扩展名放行 png/jpg/jpeg/gif/webp，未逐一验证解码结果；解码失败会画淡色占位 |

## 复现命令

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build SYMROOT=$(pwd)/.build/Build OBJROOT=$(pwd)/.build/Obj CODE_SIGNING_ALLOWED=NO test
SILVICS_DB=/tmp/silvics-img/db.sqlite SILVICS_VAULT=/tmp/silvics-img/vault SILVICS_NO_KEYCHAIN=1 SILVICS_SHOW=inline-images SILVICS_CAPTURE=/tmp/out.png open .build/Build/Debug/Silvics.app
```

## 证据图

### 01 三种尺寸的本地图片按原比例渲染

<img src="artifacts/01-深浅色.png" alt="01-三种尺寸的本地图片按原比例渲染" width="720">

[原图](artifacts/01-深浅色.png) · 通过 · 判据 宽图缩到列宽、小图不放大、超高的图被 480 pt 上限压住；正文前后文字位置不变；深色下同

1600x400 缩到列宽；300x150 保持原尺寸；200x300 与 600x1600 按高度上限等比压到 480 pt

### 02 光标落进图片段落时恢复源码

<img src="artifacts/02-光标行回源码.png" alt="02-光标落进图片段落时恢复源码" width="720">

[原图](artifacts/02-光标行回源码.png) · 通过 · 判据 光标进该段：撤掉行高预留、图片标记与 alt 恢复原字号；其它图片照常渲染

同一篇里第一段变回源码（标记与路径可见），下面两张仍是图片

### 03 远程 URL 与缺失文件维持 alt 文字

<img src="artifacts/03-远程与缺失.png" alt="03-远程-URL-与缺失文件维持-alt-文字" width="720">

[原图](artifacts/03-远程与缺失.png) · 通过 · 判据 http(s) 与不存在的文件都不画图、不联网、不报错，显示 alt 并保留链接色

同一篇里本地那张照常渲染；远程显示「远程图片」、缺失显示「缺失图片」

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-深浅色.png` | 1600x400 缩到列宽；300x150 保持原尺寸；200x300 与 600x1600 按高度上限等比压到 480 pt | — |
| `artifacts/02-光标行回源码.png` | 同一篇里第一段变回源码（标记与路径可见），下面两张仍是图片 | — |
| `artifacts/03-远程与缺失.png` | 同一篇里本地那张照常渲染；远程显示「远程图片」、缺失显示「缺失图片」 | — |
