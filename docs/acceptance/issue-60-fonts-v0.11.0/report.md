# silvics · feat/issue-60-experience 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | c72af42 |
| 验收时间 | 2026-12-01 16:15 CST |
| 环境 | macOS 27 / Apple 芯片 / Xcode 27.2 / Swift 6.4；窗口通道取证（进程内 cacheDisplay 拍自家窗口，不用 screencapture、不需要 TCC）；每个变体一份 app 副本（改 bundle id、偏好域、可执行名），独立 vault/sqlite，字体装到 state/<变体>/fonts（SILVICS_FONT_DIR → --dest），真实 ~/Library/Fonts 未动 |
| 数据 | state/<变体>/{index.sqlite,vault/notes}：seed.py 灌 3 篇笔记；state/install-light/fonts/LXGWWenKai-Regular.ttf（25,928,940 B，--wenkai 真下载）；state/fixtures/KongShanKai-Regular.ttf（170 B，与单测同源的 FontFixture 最小 sfnt） |
| 缓存版本 | 无缓存：xcodegen generate 后 xcodebuild build/test 现编现跑 |
| 测试 | /tmp/reports/silvics-60-font-install/test-suite.log：Executed 942 tests, with 0 failures；** TEST SUCCEEDED **（xcresult 摘要 artifacts/test-suite-green-summary.json）。同一份用例里含 #60 第一阶段的 FontInstallationTests / FontInstallScriptTests / FontFixtureBuilder |
| 验收人 | pi agent worker |

## 结论

通过 8 项，不通过 0 项，待确认 0 项，未覆盖 5 项。

自装字体这条路走通了：设置 → 外观 → 字体一节能判出「霞鹜文楷（未安装）」并给三个真能点的动作；点「下载并安装霞鹜文楷」会真下载 25,928,940 B，装进指定字体目录、注册进当前进程并立刻换字（探针读到编辑区字体族从 .AppleSystemUIFontSerif 变成 LXGW WenKai）。装完这一次里成功提示与「已安装：LXGW WenKai · Regular」同时在，下载入口消失；重启后靠启动的 --check 判为已安装，只剩「在字体册中显示」。非字体文件被脚本拒绝时，面板红字与命令行 exit=1 一致。`视图 → 字体安装…` 直接把设置窗停在外观页（同进程里先开「备份与同步…」停在同步，作为「落点由菜单决定」的对照）。

过程中修掉一个真缺陷：装完后设置页会再跑一次 `refreshFontAvailability`，而 `FontInstaller.check()` 无条件把 `.failed` 清成 `.idle`，于是「不是字体文件」这类失败原因被立刻抹掉，用户只看到按钮恢复可用。改成记 `phaseSource`（检查 / 安装），检查只清自己上次留下的失败；新增 `testInstallFailureSurvivesTheCheckThatFollowsIt` 先在旧实现上跑红（artifacts/test-red-before-fix.log），修完转绿（artifacts/test-fonts-green.log）。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 缺字体 → 下载安装 → 已安装（成功提示留下，下载入口消失） | 字体一节：左「霞鹜文楷（未安装）」+ 下载/从文件/打开字体册三个按钮；右「已安装：LXGW WenKai · Regular」+ 只剩「在字体册中显示」+ 一行「已安装 霞鹜文楷（LXGWWenKai-Regular）」。预览文本字形随之从衬线换成霞鹜文楷 | 通过 | `artifacts/01-缺字体到装完-pair.png` |
| 02 | 下载进度与装完 | 左：「正在下载并安装霞鹜文楷…」+ 进度圈，下载与从文件两个按钮置灰（installer.isRunning），「打开字体册」仍可点；右：进度圈消失、换成已安装状态 | 通过 | `artifacts/02-下载中与装完-pair.png` |
| 03 | 视图 → 字体安装… 直达设置的外观页 | 同一进程里连续两条菜单：左「备份与同步…」把设置窗停在「同步」（窗口标题即当前页）；关掉后再点右「字体安装…」，同一扇窗停在「外观」并露出字体一节。落点由菜单决定，不是「打开设置默认就是外观」 | 通过 | `artifacts/03-菜单深链-pair.png` |
| 04 | 重启之后：已安装结论来自 --check，不是进程内缓存 | 两图都只留「在字体册中显示」、都没有下载入口；差别只有装完当次多一行「已安装 霞鹜文楷（LXGWWenKai-Regular）」成功提示（重启后 phase 回到 idle）。右图的已安装是启动时 --check 判出来的 | 通过 | `artifacts/04-装完与重启后-pair.png` |
| 05 | 重启后字体一节 1:1：已安装 + 无下载入口 | 「字体族」显示「霞鹜文楷」（不带「未安装」后缀）、下一行「已安装：LXGW WenKai · Regular」、按钮只有一个「在字体册中显示」；这一块里不存在「下载并安装霞鹜文楷」 | 通过 | `artifacts/05-重启后字体区-crop.png` |
| 06 | 深色外观下的缺字体状态 | 深色下字体一节与浅色同构：字体族「霞鹜文楷（未安装）」、一句说明、三个按钮（下载并安装霞鹜文楷 / 从文件安装… / 打开字体册）、OFL 说明；红字位置为空（还没失败过） | 通过 | `artifacts/06-缺字体-浅色与深色-pair.png` |
| 07 | 非字体文件被拒：面板红字留着 | 按钮下方红字「<路径> 不是字体文件（.ttf / .otf / .ttc 的文件头都不对）。请选字体文件，不要选压缩包或网页。」；字体仍是「未安装」，安装目录里没多出文件 | 通过 | `artifacts/07-非字体拒绝-crop.png` |
| 08 | 命令行：--check 前后退出码、非字体拒绝、系统目录拒绝 | 四条都是真跑：① 空目录 --check 报两族未安装、exit=1；② 两族已安装（真霞鹜文楷 + 170 B 汉仪空山楷夹具）--check exit=0；③ --from 一个文本文件被拒、exit=1；④ --dest /Library/Fonts 被拒、exit=2。图上的 exit 行是脚本真实退出码 | 通过 | `artifacts/08-命令行退出码-矩阵.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 装完之后的反向刷新（FontInstaller.check） | 设置页装完 / 装失败后各跑一次 refreshFontAvailability：成功提示要留着，失败原因更要留着（红字是用户唯一的线索，docs/字体安装.md 第 2 节） | 原实现只保住成功提示：check() 无条件把 .failed 清成 .idle，于是装失败的红字被紧随其后的那次检查抹掉，用户只看到按钮恢复可用。改为记 phaseSource（check / install），检查只清自己上次留下的失败。证据图见用例 07 | 已修复 | `artifacts/test-red-before-fix.log` |
| --from 安装成功后的提示行 | 装好后给出一行说明（docs/字体安装.md 第 3 节没规定行数） | 同一句「已安装到 <路径>」打印两次：动作结束时一次，收尾重新检查的说明里又一次；「两个字体族都已安装。/ 结论：两个字体族都已安装。」同样重复。不影响判定与退出码 | 待确认 | `artifacts/raw/cli-check-after.txt` |
| 全量测试的稳定性（与本改动无关联证据） | xcodebuild test 一次跑完 942 项，TEST SUCCEEDED | 第一次全量跑在 Issue58SelectionQuoteTests.testCollapsingSelectionReportsNothing 上测试宿主提前退出（xcresult：941/942，failureText「The test runner exited with code 0 before finishing running tests」）；单独跑该类 12 项全过，紧接着重跑全量 942/942 全过。两次日志都在 artifacts/ | 待确认 | `artifacts/test-suite-flake-summary.json` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 汉仪空山楷的真实字体文件安装 | 专有字体，本机没有合法文件；只用 170 B 的最小 sfnt 夹具（与单测同源 FontFixture）验证「已安装」判定与 --check exit=0，没有用真字体跑「装完预览区换字」 |
| 「打开字体册」「在字体册中显示」「打开汉仪字库页面」三个跳转按钮 | 点了会拉起字体册与浏览器、抢用户焦点（本机另有正在使用的 Silvics），取证时不触发；按钮存在与文案在图里，跳转本身需实测 |
| 系统选文件面板（NSOpenPanel）的真实交互 | 取证用 SILVICS_FONT_PICK 跳过面板、直接走同一条 installFromFile 路径；面板外观、allowedContentTypes 只按代码审读，没有截图 |
| 装进真实 ~/Library/Fonts 并在系统级生效 | 全部取证都把字体目录指到 state/<变体>/fonts（真实字体目录必须保持未动）；系统级生效只能靠人工真机验收 |
| 下载失败的失败态 | 本机代理可用，--wenkai 真下载成功（25,928,940 B）；没有故意制造网络故障。失败文案由单测 testInstallFailureCarriesStderrIntoMessage 用桩覆盖（stderr「下载失败：HTTP 404」进红字） |

## 复现命令

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; cd ~/work/dev/Silvics-60-experience && xcodegen generate
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build
bash /tmp/reports/silvics-60-font-install/fixtures/run-install-light.sh   # 缺字体 → 点下载 → 装完 → 重启；四张窗口图落 artifacts/raw/
bash /tmp/reports/silvics-60-font-install/fixtures/run-states.sh   # 深色缺字体 + 非字体拒绝两张图
bash /tmp/reports/silvics-60-font-install/fixtures/run-cli.sh   # 四条命令行取证：文本 + textshot 画图
bash /tmp/reports/silvics-60-font-install/fixtures/compose-report.sh   # 八张用例图全部由 shot-compare 拼接
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test > /tmp/reports/silvics-60-font-install/test-suite.log 2>&1; grep -E "TEST (SUCCEEDED|FAILED)|Executed [0-9]+ tests" /tmp/reports/silvics-60-font-install/test-suite.log
```

## 证据图

### 01 缺字体 → 下载安装 → 已安装（成功提示留下，下载入口消失）

<img src="artifacts/01-缺字体到装完-pair.png" alt="01-缺字体--下载安装--已安装成功提示留下下载入口消失" width="640">

[原图](artifacts/01-缺字体到装完-pair.png) · 通过 · 判据 字体一节：左「霞鹜文楷（未安装）」+ 下载/从文件/打开字体册三个按钮；右「已安装：LXGW WenKai · Regular」+ 只剩「在字体册中显示」+ 一行「已安装 霞鹜文楷（LXGWWenKai-Regular）」。预览文本字形随之从衬线换成霞鹜文楷

同一 app 副本（SILVICS_APPEARANCE=family=wenKai）；左：字体目录空；点「下载并安装霞鹜文楷」→ 真下载 25,928,940 B → 装后那次 refreshFontAvailability 之后成功提示仍在。进程内探针读到的编辑区字体：装前 artifacts/editor-font-before-install.json（.AppleSystemUIFontSerif）→ 装后 artifacts/editor-font-after-install.json（LXGW WenKai）

### 02 下载进度与装完

<img src="artifacts/02-下载中与装完-pair.png" alt="02-下载进度与装完" width="640">

[原图](artifacts/02-下载中与装完-pair.png) · 通过 · 判据 左：「正在下载并安装霞鹜文楷…」+ 进度圈，下载与从文件两个按钮置灰（installer.isRunning），「打开字体册」仍可点；右：进度圈消失、换成已安装状态

点击后 1.5 s 抓拍；25.9 MB 经本机代理下载，落盘后按钮与状态自动更新，不重启

### 03 视图 → 字体安装… 直达设置的外观页

<img src="artifacts/03-菜单深链-pair.png" alt="03-视图--字体安装-直达设置的外观页" width="640">

[原图](artifacts/03-菜单深链-pair.png) · 通过 · 判据 同一进程里连续两条菜单：左「备份与同步…」把设置窗停在「同步」（窗口标题即当前页）；关掉后再点右「字体安装…」，同一扇窗停在「外观」并露出字体一节。落点由菜单决定，不是「打开设置默认就是外观」

两条都是探针在 app 内调用真实 NSMenuItem action；设置窗尺寸 SILVICS_SETTINGS_SIZE=820x1400

### 04 重启之后：已安装结论来自 --check，不是进程内缓存

<img src="artifacts/04-装完与重启后-pair.png" alt="04-重启之后已安装结论来自---check不是进程内缓存" width="720">

[原图](artifacts/04-装完与重启后-pair.png) · 通过 · 差异 110965 px (3.222%) 区块 3 · 判据 两图都只留「在字体册中显示」、都没有下载入口；差别只有装完当次多一行「已安装 霞鹜文楷（LXGWWenKai-Regular）」成功提示（重启后 phase 回到 idle）。右图的已安装是启动时 --check 判出来的

右图是同一 app 副本重启后重新打开设置页抓的；字体文件已躺在安装目录里

### 05 重启后字体一节 1:1：已安装 + 无下载入口

<img src="artifacts/05-重启后字体区-crop.png" alt="05-重启后字体一节-11已安装--无下载入口" width="640">

[原图](artifacts/05-重启后字体区-crop.png) · 通过 · 判据 「字体族」显示「霞鹜文楷」（不带「未安装」后缀）、下一行「已安装：LXGW WenKai · Regular」、按钮只有一个「在字体册中显示」；这一块里不存在「下载并安装霞鹜文楷」

细节放大 1 块 x1

### 06 深色外观下的缺字体状态

<img src="artifacts/06-缺字体-浅色与深色-pair.png" alt="06-深色外观下的缺字体状态" width="640">

[原图](artifacts/06-缺字体-浅色与深色-pair.png) · 通过 · 判据 深色下字体一节与浅色同构：字体族「霞鹜文楷（未安装）」、一句说明、三个按钮（下载并安装霞鹜文楷 / 从文件安装… / 打开字体册）、OFL 说明；红字位置为空（还没失败过）

左右同一份 seed 数据、同一份空字体目录，只有外观不同（SILVICS_DARK=1 → darkAqua）

### 07 非字体文件被拒：面板红字留着

<img src="artifacts/07-非字体拒绝-crop.png" alt="07-非字体文件被拒面板红字留着" width="640">

[原图](artifacts/07-非字体拒绝-crop.png) · 通过 · 判据 按钮下方红字「<路径> 不是字体文件（.ttf / .otf / .ttc 的文件头都不对）。请选字体文件，不要选压缩包或网页。」；字体仍是「未安装」，安装目录里没多出文件

细节放大 1 块 x1

### 08 命令行：--check 前后退出码、非字体拒绝、系统目录拒绝

<img src="artifacts/08-命令行退出码-矩阵.png" alt="08-命令行--check-前后退出码非字体拒绝系统目录拒绝" width="720">

[原图](artifacts/08-命令行退出码-矩阵.png) · 通过 · 判据 四条都是真跑：① 空目录 --check 报两族未安装、exit=1；② 两族已安装（真霞鹜文楷 + 170 B 汉仪空山楷夹具）--check exit=0；③ --from 一个文本文件被拒、exit=1；④ --dest /Library/Fonts 被拒、exit=2。图上的 exit 行是脚本真实退出码

命令与 stdout+stderr+退出码由 fixtures/run-cli.sh 原样抄进 artifacts/raw/cli-*.txt，同一份文本再交给 fixtures/textshot 画图；没有手写任何一行输出

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-缺字体到装完-pair.png` | 同一 app 副本（SILVICS_APPEARANCE=family=wenKai）；左：字体目录空；点「下载并安装霞鹜文楷」→ 真下载 25,928,940 B → 装后那次 refreshFontAvailability 之后成功提示仍在。进程内探针读到的编辑区字体：装前 artifacts/editor-font-before-install.json（.AppleSystemUIFontSerif）→ 装后 artifacts/editor-font-after-install.json（LXGW WenKai） | — |
| `artifacts/02-下载中与装完-pair.png` | 点击后 1.5 s 抓拍；25.9 MB 经本机代理下载，落盘后按钮与状态自动更新，不重启 | — |
| `artifacts/03-菜单深链-pair.png` | 两条都是探针在 app 内调用真实 NSMenuItem action；设置窗尺寸 SILVICS_SETTINGS_SIZE=820x1400 | — |
| `artifacts/04-装完与重启后-pair.png` | 右图是同一 app 副本重启后重新打开设置页抓的；字体文件已躺在安装目录里 | 差异 110965 px (3.222%) 区块 3 |
| `artifacts/05-重启后字体区-crop.png` | 细节放大 1 块 x1 | — |
| `artifacts/06-缺字体-浅色与深色-pair.png` | 左右同一份 seed 数据、同一份空字体目录，只有外观不同（SILVICS_DARK=1 → darkAqua） | — |
| `artifacts/07-非字体拒绝-crop.png` | 细节放大 1 块 x1 | — |
| `artifacts/08-命令行退出码-矩阵.png` | 命令与 stdout+stderr+退出码由 fixtures/run-cli.sh 原样抄进 artifacts/raw/cli-*.txt，同一份文本再交给 fixtures/textshot 画图；没有手写任何一行输出 | — |
