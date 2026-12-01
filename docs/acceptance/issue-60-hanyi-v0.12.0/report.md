# silvics · feat/issue-60-hanyi 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | d91eb9b |
| 验收时间 | 2026-12-01 20:14 CST |
| 环境 | macOS 27 / Apple 芯片 / Xcode 27.2 — 离屏通道（进程内渲染后栅格化，不用 screencapture、不需 TCC） |
| 数据 | 独立 app 副本：自建 bundle id/偏好/vault/sqlite；字体装到临时目录；汉仪字体用只含名字表的最小 sfnt 夹具，真实字体未获取 |
| 缓存版本 | 无缓存：xcodebuild 现编现跑 |
| 验收人 | pi agent worker |

## 结论

通过 5 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 缺字体到装完 | 未装时给出「获取并安装…」「从文件安装…」「打开字体册」「打开汉仪字库页面」四个动作；装完显示「已安装：汉仪空山楷 W」且不再有获取入口 | 通过 | `artifacts/01-missing-to-installed.png` |
| 02 | 等待下载与收到非目标文件 | 等待时给出目录与最长等待时间，并有「取消等待」；收到不是汉仪空山楷的文件时读出实际族名（Other Sans）并继续等待 | 通过 | `artifacts/02-waiting-and-rejected.png` |
| 03 | 压缩包导入（应用内） | 选 .zip 后自动解压、挑出唯一字体并安装；装完显示已安装 | 通过 | `artifacts/03-zip-import.png` |
| 04 | 命令行：压缩包导入与等待超时 | 左：--from 一个 zip 解压并安装成功、退出码 0；右：--hanyi 在等待期限后报超时、退出码 1 | 通过 | `artifacts/04-cli.png` |
| 05 | 取消等待 | 点「取消等待」后等待进程从 1 个降为 0，面板不再显示等待文案 | 通过 | `artifacts/05-cancel.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 真实汉仪空山楷字形 | 汉仪字体需注册后自行下载，验收用只含名字表的最小 sfnt 夹具，未验证真实字形与字重渲染 |
| 真实网页登录与下载 | 脚本只负责打开页面与监视目录，登录与下载由人完成；未在真实浏览器会话里走完这一步 |
| 浏览器写入下载目录的中间态 | 已过滤 .crdownload/.part/.download 并等待体积稳定，但未在真实浏览器下载过程中实测 |

## 复现命令

无。

## 证据图

### 01 缺字体到装完

<img src="artifacts/01-missing-to-installed.png" alt="01-缺字体到装完" width="640">

[原图](artifacts/01-missing-to-installed.png) · 通过 · 判据 未装时给出「获取并安装…」「从文件安装…」「打开字体册」「打开汉仪字库页面」四个动作；装完显示「已安装：汉仪空山楷 W」且不再有获取入口

同一台机器、同一设置页，只差一次安装

### 02 等待下载与收到非目标文件

<img src="artifacts/02-waiting-and-rejected.png" alt="02-等待下载与收到非目标文件" width="720">

[原图](artifacts/02-waiting-and-rejected.png) · 通过 · 判据 等待时给出目录与最长等待时间，并有「取消等待」；收到不是汉仪空山楷的文件时读出实际族名（Other Sans）并继续等待

字体一节 1:1 裁切

### 03 压缩包导入（应用内）

<img src="artifacts/03-zip-import.png" alt="03-压缩包导入应用内" width="720">

[原图](artifacts/03-zip-import.png) · 通过 · 判据 选 .zip 后自动解压、挑出唯一字体并安装；装完显示已安装

字体一节 1:1 裁切

### 04 命令行：压缩包导入与等待超时

<img src="artifacts/04-cli.png" alt="04-命令行压缩包导入与等待超时" width="720">

[原图](artifacts/04-cli.png) · 通过 · 判据 左：--from 一个 zip 解压并安装成功、退出码 0；右：--hanyi 在等待期限后报超时、退出码 1

真实终端输出，退出码取自脚本实际返回

### 05 取消等待

<img src="artifacts/05-cancel.png" alt="05-取消等待" width="720">

[原图](artifacts/05-cancel.png) · 通过 · 判据 点「取消等待」后等待进程从 1 个降为 0，面板不再显示等待文案

字体一节 1:1 裁切

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-missing-to-installed.png` | 同一台机器、同一设置页，只差一次安装 | — |
| `artifacts/02-waiting-and-rejected.png` | 字体一节 1:1 裁切 | — |
| `artifacts/03-zip-import.png` | 字体一节 1:1 裁切 | — |
| `artifacts/04-cli.png` | 真实终端输出，退出码取自脚本实际返回 | — |
| `artifacts/05-cancel.png` | 字体一节 1:1 裁切 | — |

## 流程与数值

| 项 | 值 |
| --- | --- |
| 全量测试 | 996 项 0 失败（`TEST SUCCEEDED`） |
| 新增用例 | 18 项（脚本 10、Swift 8），每条都先在旧代码上跑红 |
| `--from` 支持格式 | `.ttf` / `.otf` / `.ttc` / `.zip` |
| zip 安全规则 | 先拒 `..` 与绝对路径再解压；忽略 `__MACOSX/._*`；必须恰好一个字体文件，0 个或多于 1 个都报错并列出名字 |
| `--hanyi` 等待参数 | 默认监视 `~/Downloads`，轮询 1 秒，最长 300 秒（`--watch` / `--wait` 可改） |
| 接收条件 | 只接受运行后新出现、体积稳定、文件头是字体、族名匹配汉仪空山楷的文件；不匹配时报出实际读到的族名并继续等待 |
| 取消 | SIGTERM → 清理临时目录、输出最终报告、退出码 1 |
| 不做的事 | 不下载字体、不自动登录、不从第三方站点取文件、不写系统目录、不打包分发 |

测量与判定来源：脚本退出码与 JSON 字段、面板文案、等待进程数（取消前 1、取消后 0），由 `FontInstallScriptTests`、`FontInstallationTests` 与离屏渲染探针读取。
