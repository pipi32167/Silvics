# AGENTS.md

Silvics：单人用的 macOS 原生笔记应用。笔记正文是 Markdown 纯文本，写到已有标题时自动提示建立连接。

开工前先读这几份：

- `docs/设计文档.md` —— 设计取舍与本机实测数据（13 章）
- `docs/HANDOFF.md` —— 进度、已知坑、下一步
- `docs/RELEASE.md` —— 版本策略与发布脚本
- `docs/备份与同步.md` —— vault 格式、git 同步流程、合并与冲突规则
- `docs/笔记类型与元数据.md` —— 类型注册表、frontmatter 分层、未知键保留、sqlite 定位
- `docs/日记编辑器边界用例.md` —— 日记编辑器的边界用例（页内 77 条 + 端到端 28 条），实现时按编号写 XCTest

## UI 设计

- 新增或修改界面、布局、交互、组件、控件文案、视觉变量或主题前，必须先读 [Silvics UI 设计技能](.agents/skills/silvics-ui-design/SKILL.md)。评审原型或截图时也使用这份技能。
- 开发前按技能记录主要内容、关键状态和通过条件。实现时参考 [视觉规范](docs/设计-视觉规范.md)。验收按本文件的「界面取证」与「发版与验收」执行。

## 工作流：一个 issue 一个 worktree

**每个分支任务都必须有 GitHub issue：先建 issue 或关联已有 issue，再开工。** 只有用户明确说「不用 issue」才跳过。issue 号是 worktree 名、分支名（`feat/issue-<号>-...`）、commit 标题里的 `[issue-<号>]`、验收报告目录的唯一锚点；缺了它，代码、证据与回复串不起来，事后无从追溯。

**每个新 issue 开工前先开独立 worktree，不在主工作区动手。**

```bash
cd ~/work/dev/Silvics
git worktree add ~/work/dev/Silvics-<issue关键字> -b <type>/<issue关键字> main
cd ~/work/dev/Silvics-<issue关键字>
# 在这里改代码、提交。测试和取证使用下文的内置盘副本。
```

为什么：主工作区会同时有别的 agent 或另一条线在写。踩过的坑：

- 同一工作区里别人未提交的 `DebugCapture.swift` 被整文件 `git add` 带进了 PDF 剪藏那次提交，其中引用了尚未提交的 `EditorTextView.debugFlagsChangedCount`，**main 直接编不过**，只好补一次「撤回误并入」的提交。
- 别人的未提交改动会在主工作区里凭空出现又消失，`git status` 一会儿干净一会儿脏，验收截图与构建结果都无法信任。

配套纪律：

- **只 `git add` 自己写过的路径**，不要 `git add -A` / `git add .`。提交前 `git status --short` 逐行确认。
- 新 worktree 没有代理变量，SPM 会卡在 `Fetching from https://github.com/...`。构建前把 `DEVELOPER_DIR`、`HTTPS_PROXY`、`GIT_CONFIG_*` 按「环境」一节设好。
- 收尾删掉 worktree：`git worktree remove ~/work/dev/Silvics-<issue关键字>`（分支留着，等合并后再删）。

## 移动卷权限与内置盘空间（issue #121）

**禁止让用户反复点击「允许」。** XCTest 会启动 Silvics，字体测试还会用 `#filePath` 读取源码旁的脚本。仅隔离库和 vault 仍可能触发 macOS 的移动卷访问弹窗。主 agent 和子任务都遵守以下规则。

- 源仓库、worktree、长期缓存和验收归档留在外接盘。静态检查和文档修改无需创建内置盘副本。
- 运行 Silvics、宿主测试、界面取证或含测试的发布脚本前，先用 `df -h /System/Volumes/Data` 查可用空间，用 `du -sh` 估算副本、依赖和构建峰值。空间不足就暂停运行，继续静态工作。禁止回退到外接盘启动或删除其他任务的文件。
- 内置盘只放运行必需的文件。同一任务串行复用一套构建产物，切换版本先核对源码。普通测试不复制 Git 历史、旧构建目录或验收图库。各场景独立隔离库和 vault。
- 启动前检查工作目录、源码、Swift 包、DerivedData、测试宿主、App 副本、库、vault、日志和截图的实际路径。任何一项指向移动卷都先修正。检查符号链接、Git alternates 和 Xcode 自定义构建位置。
- 本机 Xcode 自定义路径会把预编译头放在外接盘。按下例显式指定 `SHARED_PRECOMPS_DIR` 和 `BUILD_DIR`，不要改全局偏好。仅在运行子进程的 shell 里清除指向外接盘的环境变量。取证时用 `lsof` 抽查本次测试宿主和副本的打开文件。
- 若仍弹窗，停止本次触发请求的进程并报告。不要自动点击、修改系统权限、重置授权或循环重试。不要退出用户正在用的 Silvics。
- 本次进程退出后，由开发工具将报告和所需产物归档到外接盘。按全局清理规则核对归属、修改时间和进程占用，清理本次副本与构建产物，报告释放量和剩余空间。保留验收报告。

## 环境

| 项 | 值 |
| --- | --- |
| 系统 | macOS 27，Apple 芯片 |
| Xcode | 27.2，不在默认位置 |
| Swift | 6.4 |
| 工程生成 | xcodegen 2.48 |
| 依赖 | GRDB 7、swift-markdown（SPM 拉取） |

```bash
# 必须。不设会报「xcodebuild requires Xcode」。
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

本机到 `github.com` 的 HTTPS 不通。首次构建卡在 `Fetching from https://github.com/...` 时挂代理：

```bash
export HTTPS_PROXY=http://127.0.0.1:7890 HTTP_PROXY=http://127.0.0.1:7890
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.proxy GIT_CONFIG_VALUE_0=http://127.0.0.1:7890
```

发布脚本也认 `SILVICS_SPM_PROXY=http://127.0.0.1:7890`，它会把上面三个变量一起设好。

依赖拉好后不再需要代理。SSH 推送、`api.github.com`、`uploads.github.com` 直连可用。

## 命令

以下示例用于已提交的待测版本。在对应 worktree 执行。未提交的改动须同步到副本并核对差异。已有内置盘副本时复用它。发布脚本需要 Git 历史，不能在源码快照里发布。

```bash
# 每个任务只建一次。先检查空间。
RUN=$(mktemp -d /private/tmp/silvics-run.XXXXXXXX) || exit 1
git rev-parse HEAD > "$RUN/revision" || exit 1
mkdir -p "$RUN/src/Support" || exit 1
(set -o pipefail; git archive HEAD project.yml Sources Tests scripts | tar -x -C "$RUN/src") || exit 1
cd "$RUN/src" || exit 1
# 本例在独立 shell 中运行，避免将原外接盘工作目录传给测试宿主。
unset OLDPWD PASEO_AGENT_CWD PI_SESSION_FILE
xcodegen generate || exit 1
# 改动 Swift 文件清单后重新生成工程。本机 Xcode 需要显式指定绝对路径。
BUILD="$RUN/build"
args=(-project Silvics.xcodeproj -scheme Silvics -configuration Debug
  -destination 'platform=macOS' -derivedDataPath "$BUILD/DerivedData"
  -clonedSourcePackagesDirPath "$BUILD/SourcePackages"
  SYMROOT="$BUILD/Build/Products" OBJROOT="$BUILD/Build/Intermediates.noindex"
  BUILD_DIR="$BUILD/Build/Products" DSTROOT="$BUILD/dst"
  SHARED_PRECOMPS_DIR="$BUILD/Build/Intermediates.noindex/PrecompiledHeaders"
  CODE_SIGNING_ALLOWED=NO)
xcodebuild "${args[@]}" -showBuildSettings > "$RUN/settings.log" || exit 1
grep -E ' (SRCROOT|BUILD_DIR|TARGET_BUILD_DIR|SYMROOT|OBJROOT|DSTROOT|SHARED_PRECOMPS_DIR|TEST_HOST|BUNDLE_LOADER) =' "$RUN/settings.log"
# 仅匹配移动卷路径，避免误判系统数据卷。
if grep -Eq '(^|[[:space:]=:])/Volumes/' "$RUN/settings.log"; then exit 1; fi
```

测试前后分别记录空间。首次运行会生成依赖与构建缓存，不能只按源码大小估算。启动和播种只用下方隔离取证流程。

```bash
# 确认路径都在内置盘后按需二选一。测试会自动构建。
xcodebuild "${args[@]}" build > "$RUN/build.log" 2>&1
# 在独立子 shell 执行，保留测试退出码。测试后按全局规则清理 XCTest 缓存。
(result=0
 xcodebuild "${args[@]}" test > "$RUN/test.log" 2>&1 || result=$?
 grep -E 'Executed [0-9]+ tests|TEST (SUCCEEDED|FAILED)' "$RUN/test.log" || true
 exit "$result")
```

回到源码 worktree 后再按需生成图标。

```bash
# 重新生成 App 图标。.xcassets 在 sources 下自动收，不用重跑 xcodegen。
swiftc -O -o /tmp/icongen tools/icon/draw.swift
/tmp/icongen Sources/Silvics/Resources/Assets.xcassets /tmp/reports/silvics-icon
```

**不要跑 `-configuration Release` 的测试。** 测试目标用 `@testable import`，Release 下报 `Unable to resolve Swift module dependency`。需要 Release 性能数字就单独 `swiftc -O` 编相关文件。

## 发布

含测试的发布脚本也遵守上文的内置盘运行规则。

版本号只由脚本写，不要手改 `project.yml` 里的 `CFBundleShortVersionString` / `CFBundleVersion`，也不要手打 tag。

```bash
scripts/release.sh --next               # 打印当前 ISO 年周下的下一个版本号
scripts/release.sh 2026.53.1 --dry-run  # 只构建 + 打包，产物落 dist/
scripts/release.sh 2026.53.1            # 提交版本号、打 tag、推送、建 GitHub Release
scripts/release.sh --rollback 2026.53.1 # 删 release 与远端 / 本地 tag
scripts/release.sh --check-upload       # 验证上传通道
```

包是 ad-hoc 签名（无开发者证书），下载者首次打开需右键「打开」。细节见 `docs/RELEASE.md`。

本机安装走 `scripts/install.sh`：它从 GitHub Release 下载 DMG、校验 sha256、替换 `/Applications/Silvics.app`，并在**拷贝之后** `xattr -dr com.apple.quarantine` + 从 `/Applications` 启动（不走浏览器，不弹「仍要打开」）。只碰 `/Applications/Silvics.app`，不碰库与 vault。

## 测试

`Tests/SilvicsTests/`，XCTest，共 349 项（P1–P3、备份与同步、设置页、同步时机、冲突合并、类型注册表、日记、代码高亮）。

`EditorKit/` 与 `Core/` 不得导入 SwiftUI 或 AppKit 的 UI 部分。改这两个目录时先补失败测试再改实现。

测试进程一律用自己的临时 vault 与库（`TestEnvironment.isRunningTests`，路径 `<TMPDIR>/silvics-tests-<pid>/`）。显式给的 `SILVICS_DB` / `SILVICS_VAULT` 仍然优先。测试也不改写 `silvics.sync.settings`，也不跑后台同步。原因：测试宿主启动会走 `healFromVault`，它去数真实 vault 的文件；真实目录一慢（实测 iCloud Drive 卡死），`xcodebuild test` 直接报「test runner hung before establishing connection」。

不许删的回归测试：

- `testStrongRangeUsesUTF8Columns` —— `SourceLocation.column` 的单位是 UTF-8 字节。
- `testDanglingResolvesWhenTargetCreatedLater` —— 后建的目标笔记要接上已有悬空边。
- `testResolvedBecomesDanglingAfterRename` —— 目标改名后旧边要退回悬空。
- `testOverlappingPatternsAllReported` —— Aho–Corasick 的 `out` 要沿 fail 链合并。
- `testOffsetStaysCorrectAfterLengthChangingCharacter` —— 归一化逐字符映射 UTF-16 偏移。
- `testAliasProducesMentionAndResolvesLink` —— 别名既能产生提及，也能被 `[[ ]]` 解析。
- `testRenameRewritesBodies` —— 改名要改正文，并保留显示名与锚点。
- `testHeadingIsNotTag` —— ATX 标题的 `#` 不是标签。
- `testSearchFirstScreenUnderBudgetWithThousandNotes` —— 1000 条笔记搜索预算 100 ms。

## 硬约束

- `NSRange` 一律是 UTF-16 单位。`swift-markdown` 的 line/column 转区间必须走 `MarkdownStyler.buildByteToUTF16Map`。
- 正文是唯一真相。`note.body` 之外的表（link / mention / tag / FTS）都是索引，任何时候都能从正文重建。
- `[[ ]]` 解析用自写的 `WikiScanner`，不要改成 swift-markdown 自定义语法。
- `NSTextView.isRichText` 必须保持 `true`。
- **压宽的块级前缀（缩进 / 列表 / 待办 / 引用 / 标题）不得成为插入点落点。** 它们字符还在正文里、屏幕上看不见：一落进去打字就是在标记中间插字（`- [ ]乙 甲`，复选框整段消失），退格会逐字符啃出 `[ ] 甲` 这种半截。吸附与整段删除走 `CollapsedPrefix`（区间 / 吸附 / 删除都是纯函数，不碰 `NSTextView`），挂在 `EditorTextView.insertionPrefixes` + `Coordinator.snapSelectionToCollapsedPrefix` 上。
- 新增一类折叠前缀必须登记进 `CollapsedPrefix.ranges(in:)`，并同时补「点内部 / 打字 / 退格」三条用例。**围栏行、表格分隔行、行内标记不在此列**：它们靠「光标进段露源码」（S62 / S65 / S66），插入点必须能落进定界符，不吸附也不整段删。
- App Sandbox 保持关闭，否则连不上本地 Ollama。
- `link` 与 `mention` 表的位置列名是 `location`，不要用 SQLite 保留字 `offset`。
- `resolveAllLinks` 必须把 `alias` 表算进去，唯一入口是 `linkTargets(in:)`。
- 提及扫描不得在按键时重建自动机，用 `MentionIndex.scanner(in:)`（按标题集合指纹缓存）。
- 新增笔记类型 = 加一个 `NoteType` 描述符 + 注册进 `NoteTypes.all`。列表、计数、搜索、提及、补全全部读描述符，不要写 `type == "..."`。
- 剪藏（`type=clip`）是单向引用：`emitsLinks=false`（正文不产边）、`isMentionTarget=false`（不进提及）、`inMainList=false`（不进「全部」与孤儿）、`tagsInBody=false`（标签读 `note.tags`）。
- `completionItems` 必须过滤 `linkable`；`rename` / `renameImpact` 只重写 `emitsLinks=true` 的正文。
- 剪藏标题不走 `validateTitle`，走 `ClipTitle`：去 Markdown 标记、换掉 `[ ] ( )`、日期式标题追加来源、重名追加来源或序号。日记标题是日期，撞上会建不出当天日记。
- `note.tags` 只给 `tagsInBody=false` 的类型用；其他类型文件里的 `tags:` 原样留在未知层，不能丢。
- 标签列表与计数必须带类型范围：概念侧栏不显示剪藏标签，剪藏范围不显示概念标签。
- manifest 哈希是整篇（frontmatter + 正文），`VaultFormat.manifestSchema = 4`（3 起带 AI 会话，4 起带日记模板）。改哈希算法要同时改 `verify()` 与导入判定。
- 「同步剪藏」开关只在 `VaultSync.shouldSync(type:)` 判断；不要在导出、导入各写一份。
- 索引重算只能走 `reindexAll(note:in:)`，顺序：引用 → 引用解析 → FTS → 提及 → 标签。
- L3（概念抽取）与 L4（语义近邻）的建议永不改写用户正文。
- 模型服务的密钥只进 Keychain（`service=com.silvics.app.provider`，`account=provider-<uuid>`）。UserDefaults 与导出 JSON 里只有 `keyAccount` 引用，任何日志不得写明文。
- 单测不得碰真钥匙串：用 `InMemorySecretStore`。
- 本地服务（magpie / Ollama）靠 `ProviderConfig.requiresKey=false` 免密钥；不要靠填假 key 绕过。
- 冲突合并的模型输出必须先过 `ConflictResolver.clean` 与 `validate`：去分隔标记、拒冲突标记、拒异常长。
- **撤销/重做只能走 `EditorUndoStack`，不要再接 `NSUndoManager` 或窗口的 `undoManager`。** 实测（macOS 27 / TextKit 2）`groupingLevel` 恒为 1，整场输入合成一步，`⌘Z` 一次清空整篇；`breakUndoCoalescing()` 只断合并不断分组，补不上。步长规则在 `UndoPolicy`（句读 / 40 字 / 停笔 1.5 s / 换段落）。
- **外部整体替换正文（改名、别名、批量转换、冲突合并）必须调 `applyExternalText`**：它清空撤销栈并以新正文为新起点。旧快照带着旧正文的 range，留着会删错位置（实测抛 `NSRangeException`）。
- 同步设置改动必须立即写 UserDefaults。不要再出现「只有点同步才保存」的实现。
- 同步跑不跑由 `SyncScheduler.shouldRun` 判定（启动 10 s / 定时间格 / 失败退避 5-15-60 / 有冲突不跑）。不要在别处另写一套判断。
- **vault 导出只写不删。** 库空了不能连带清空 vault（备份会一起没）。删除笔记走 `VaultSync.removeFromVault(id:)`。
- **绝不让 git 做合并。** `git merge` 会把冲突标记写进正文。合并走 `LineMerge`，git 只收已解决干净的提交。
- **判断 git 成败只看退出码。** `git remote get-url` 失败时也会往 stdout 写 `error: ...`，拿输出判空会误判。
- **读 git 里的文件内容不 trim。** `GitClient.fileContent` 走 `runChecked(trimOutput: false)`：末尾换行被裁掉就会和磁盘、`.base/` 字节对不上，三方合并把「没改」判成「两边都改了」。
- **路径 diff 用 `-z`，模板额外加 `--no-renames`。** 非 ASCII 文件名默认会被转义成八进制并加引号（「工作.md」→ `"templates/\345..."`）；模板改名要拆成「删旧 + 建新」两条，笔记不能关改名检测（改类型会换目录，拆开会把同一篇删掉）。
- **日记模板与笔记同规则同步，但不进库。** 真相是 `templates/<名字>.md`；base 在 `.base/templates/`；合并走 `VaultSync.resolveTemplates`（`LineMerge`，合不干净留档报冲突）。新增类型目录或改路径口径时一起看 `VaultFormat.isTemplatePath`。
- **AI 会话落 `ai/<note-id>.jsonl`，一条消息一行。** 清空写 `role=clear` 标记，不删文件；删文件会被另一台的追加复活。
- **会话合并只能走 `AIConversation.merge`。** 按 `id` 去重、按 `at` 排序、用最新清空标记截断。别在别处另写一套。
- **远端 `ai/*.jsonl` 必须先三方合并再交给 git。** `VaultSync.resolveRemote` 调 `mergeRemoteConversations`，因为 `beginMergeKeepingOurs` 会让 git 整篇保留我方版本。
- **会话里不写密钥与完整网页正文。** 证据上限 6000 字，会话上限 200 条 / 200 KB，两道闸都在 `AIConversation.trim`。
- **提示词与正文都是不可信数据。** 系统提示词必须声明网页内容不可执行，模型输出全部本地校验。
- **`TextNormalizer.bodyHash` 必须跨进程稳定。** 用 SHA256，不要用 Swift `Hasher`（每进程随机加盐）。
- `MentionIndex.rebuildAll` 必须保留 `dismissed`（用户的决定不在正文里）。

## 分层与目录

```text
UI → App → Core / EditorKit     反向依赖不允许
```

- 新增源文件放 `Sources/Silvics/<层>/`，删加文件后重跑 `xcodegen generate`。
- 文档（设计、交接、发布）放 `docs/`；根目录只留 `README.md` 与 `AGENTS.md`。
- 图标母版是 `tools/icon/draw.swift`，不要手改 `Assets.xcassets` 里的 PNG；不要给 `AppIcon.appiconset` 加深色变体（deployment target 14 下 actool 会报 10 条 `unassigned children`）。

## 经验教训

按需增改。每条都带「为什么」和「怎么防」，只写踩过的，不写推测的。

1. **换结构比修 bug 便宜**：日记 v1 用结构化字段（`sections[].items[]`）存正文，模板段落成了固定槽位，于是「模块里加不进内容」这类问题修不完。改成「日记就是一份 Markdown 文本」后整类问题消失。动手前先问：这个结构允许用户做什么、禁止什么。
2. **一个约束消掉半类问题**：公式只当块级代码（```` ```latex ````），`$100 和 $200` 的歧义、`\$` 转义、代码里的 `$`、行内附件的复制语义全部不存在。设计时优先选约束，别急着加功能。
3. **真相只能有一个**：sqlite 曾同时是主存储、索引和缓存，三者迟早不一致。倒转成「先写文件、再更新索引」后，验收压成一句：删掉 `silvics.sqlite`，能从 vault 全量重建。
4. **未知数据原样保留**：frontmatter 里不认识的键、不认识的段，读进 `extra` 存着，写回一字不改。独立审查查出 5 处静默丢内容全属这一类。多版本共存时，删数据比不显示严重得多。
5. **测试要能抓红**：新增用例必须先在旧代码上跑红。把源码 stash 回旧版本重跑，10 条全红才证明测试有效。只跑新代码全绿说明不了任何事。
6. **验收必须真机跑**：批次 2 单测 257 项全绿，真机跑出 `vaultSeeded` 缺陷 —— 换 vault 目录后永不播种，此时删库丢 21 篇。这类缺陷单测测不出。
7. **断言按内容定位，不按行号或后缀**：端到端审计里 4 条「失败」全是断言写错（写死行号、`endsWith` 匹配不到带 `*` 的闭合围栏）。按行号断言，改一次文档就全废。
8. **边界用例编号化就是契约**：`S/E/T/C/X/H/L` 编号跨语言、跨实现都成立，是唯一能带进 Swift 的资产。代码会重写，用例不会。移植时按编号写 XCTest。
9. **测试不得碰真实状态**：不写真实 `UserDefaults`（用独立 suite）、不写 `~/Documents`（用临时 vault）。曾把本机提及开关设成 `true`，全量用例直接数组越界崩溃。
10. **页面级用例管逻辑，端到端审计管交互**：JS 原型里 77 条管解析与模型，28 条真键入/回车/粘贴管编辑行为。前者能直搬，后者要在目标平台重写。两套都跑过才算验完。
11. **别跟 AppKit 的撤销分组硬碰**：`⌘Z` 一次清空整篇，第一反应是调 `breakUndoCoalescing()`。实测它只断「合并」，不断「分组」；而分组在真实事件循环里永不关闭（`groupingLevel` 恒 1），所以整场输入还是一步。改成按操作记前后快照后，粒度、跨笔记隔离、外部替换后的安全性三件事一起解决。判据先落在「一次 ⌘Z 少几个字」这种可量的数上，别先谈手感。
12. **「压宽」压不住 tab**：行首缩进靠「字号 0.1 pt + 负 kern」压到 0 宽，空格有效、tab 无效 —— tab 走的是段落制表位（默认 28 pt 一格），字号和 kern 都不参与。实测 `\t- 甲` 在渲染态仍白占 6 pt。要么清空 `tabStops` 并把 `defaultTabInterval` 压到 0.1 pt（写 0 会让 TextKit 2 不再给这一段产出 `textLineFragments`，整段量不到位置），要么别承诺 tab 缩进不占宽。另外 `markerRange` 里记的是「字符数」不是「视觉宽度」：一个 tab 是 1 个字符、4 个宽度，混用会把 `- ` 一起削掉。
13. **组字期间只刷一部分装饰 = 半套刷新**：`refreshDecorationsDuringComposition` 只补了列表标记、折叠前缀、代码块、引用竖线、行尾空白五类，任务行（`TaskRefs.rows`，要查库）没进这份名单，于是 `taskRowsLength` 与正文长度一对不上就整批作废 —— `- [ ] [[X]]` 还有 `listMarkers` 兜着，`- [[X]]` / `[[X]]` 的行首图形整片消失，看起来像「任务引用行的图形没了」（issue #97 第 4 项，用户截图里上方三条裸链接没图形、下方普通列表项的项目符号还在，就是这个形态）。为什么：组字期间 `restyle` 必须让路（I01–I04），任何「按字符偏移画」的东西都会停在组字前的位置，谁没被补到谁就出错。怎么防：新增一类自绘装饰时同时交一份“组字期间怎么办”的答案 —— 能重算的登记进 `refreshDecorationsDuringComposition`，不能重算（要查库、要外部表）的给一个纯函数重算入口（照 `EditorKit/TaskRowRealign.realigned(_:in:)`：只搬 `markerRange` / `linkRange`，其余字段沿用旧值，对不上的行直接丢，宁可不画也不画错位置），并且只在 `isComposingText` 时启用、算一次就缓存（`draw` 也会读，不能每帧重扫）、组字结束后回到真解析。用例在 `Issue97ImeTests`（R09）。

## 界面取证

优先用下方隔离副本自绘窗口，无需录屏权限。设置 `SILVICS_CAPTURE` 指定内置盘输出路径。按场景传入 `SILVICS_SELECT`、`SILVICS_SHOW`、`SILVICS_RENAME_TO` 或 `SILVICS_SELFTEST`。

- 多个可见窗口时输出 `out-0.png`、`out-1.png`。
- `SILVICS_SELFTEST=convert` 合成一次 `⌘⇧K`，走真实 `keyDown` → `shouldChangeText` 链路。

冲突演练：`scripts/conflict-drill.sh`（两台设备改同一段 → diff3 冲突 → magpie 合并，打印耗时与结果）。

真截屏：`screencapture -x -o -l<windowID> out.png`（窗口 ID 用 `CGWindowListCopyWindowInfo`；`-l` 抓 sheet 会连父窗口一起捕获）。**注意 TCC 在进程启动时判定**：给宿主 App 授权后，除界面进程外还要重启常驻的 supervisor / daemon 侧进程。

窗口通道的三条实操：

- **先 `caffeinate -d -u -t 1800`**：显示器一睡，`screencapture` 拍出来是全黑的（或锁屏壁纸），而进程仍然活着，很容易误判成「窗口没画出来」。
- **避开本机正在用的 Silvics**：直接跑 Debug 产物会和用户那份抢焦点，`System Events` 按进程名找窗口会找到别人的。做法是把 `.app` 拷一份，改 `CFBundleName` / `CFBundleExecutable` / `CFBundleIdentifier`，`codesign --force --deep --sign - --identifier <新 id>` 重签，再按**自己的 pid** 找窗口（`CGWindowListCopyWindowInfo` 里有 `kCGWindowOwnerPID`）。
- **`screencapture -l<sheet id>` 返回的是父窗口画面**（含 sheet）。所以要先把主窗口 resize 到目标尺寸（`System Events` 设 `size of window 1`），再抓 sheet 的 id，出来的就是「主窗口 + 面板」的整块。

截图默认放 `/tmp/reports/silvics-*`。要贴进 issue 时，把报告与截图拷到 `docs/acceptance/<功能>-v<版本>/`（`report.md` + `artifacts/*.png`，图先 `sips -Z 1280` 压一遍），再链 GitHub 地址。

### 开发与测试不得污染生产数据

真实数据在这两处。任何开发、测试、取证动作都不要写进去：

| 数据 | 真实位置 |
| --- | --- |
| 库 | `~/Library/Application Support/Silvics/silvics.sqlite` |
| vault | `~/Documents/Silvics Vault`，远端 `git@github.com:pipi32167/silvics-vault.git` |

规则：

1. 三样一起隔离：`SILVICS_DB`、`SILVICS_VAULT`、后台同步。少一样都会漏。
2. 只设 `SILVICS_VAULT` 等于没隔离。索引照样写真实库，真实库里就会出现演示笔记。
3. 后台同步开关存在 UserDefaults（`silvics.sync.settings`），沙箱库隔离不了它。启动必须带 `SILVICS_NO_SYNC=1`。
4. 播放演示数据（`SILVICS_SEED`、`SILVICS_SHOW=<场景>`）时，库与 vault 必须都在沙箱内。`DebugCapture` 自己再挡一层，不满足就拒绝播种并打印原因。
5. `SILVICS_VAULT` 和 `SILVICS_REMOTE` 会写入偏好。取证前备份真实偏好，按上文准备独立 bundle ID 的重签副本。事后核对真实路径，禁止用旧备份覆盖用户在取证期间的改动。
6. 从内置盘启动。先将 `CAPTURE_EXE` 设为重签副本的可执行文件绝对路径。新建空沙箱即可播种，禁止删除真实库。

```bash
SANDBOX=$(mktemp -d "${RUN:?先准备内置盘运行目录}/scene.XXXXXXXX") || exit 1
mkdir "$SANDBOX/vault" || exit 1
cd "$SANDBOX" || exit 1
env -i HOME="$HOME" USER="$USER" LOGNAME="$LOGNAME" TMPDIR="$TMPDIR" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
  SILVICS_DB="$SANDBOX/silvics.sqlite" SILVICS_VAULT="$SANDBOX/vault" \
  SILVICS_NO_SYNC=1 SILVICS_NO_UPDATE=1 SILVICS_CAPTURE="$SANDBOX/out.png" SILVICS_SHOW=quickopen \
  "${CAPTURE_EXE:?需先准备内置盘重签副本}" > "$SANDBOX/app.log" 2>&1 &
CAPTURE_PID=$!
```

7. 收尾要检查真实数据没被动过：`ls -la "$HOME/Library/Application Support/Silvics/"` 的修改时间、`defaults read com.silvics.app silvics.sync.settings` 里的 `vaultPath`、`git -C "$HOME/Documents/Silvics Vault" status --short` 为空、`git -C "$HOME/Documents/Silvics Vault" log --oneline -1` 没有新提交。
8. **测试启动的 App（Debug 产物或副本）用完立即退出。** 按自己的 pid 或副本 bundle id 结束，不要按进程名把用户正在用的 Silvics 一起杀掉；结束前确认没有自己启动的残留进程与窗口，并清掉临时副本。否则多跑几次取证就会留一堆残留 App。

事故事实（issue #70）：取证时只隔离了 vault，库与后台同步留在真实环境。同步把演示任务与演示日记推到真实 vault 远端，覆盖了当天日记，删除了 5 个模板。恢复提交在 vault 仓库 `772c6f3`。

## 发版与验收

每次功能做完做两件事：发 release，把验收报告贴到 issue 评论。

### 版本号

- 版本格式 `<ISO周年>.<ISO周号两位补零>.<minor>`，例 `2026.48.1`、`2026.07.1`；tag 仍为 `v<版本>`（`v2026.48.1`）。
- 年、周取 ISO 周口径：周一起始，跨年周归 ISO 周年，不出现第 0 周；周号两位补零。
- 同一 ISO 年周内 `minor` 从 1 开始，每发一次 +1；进入新周重置为 1。
- 发版前先跑 `scripts/release.sh --next` 取当前 ISO 年周的下一个版本号（同周已有版本取 minor 最大者 +1，否则 1）。它同时看已有 tag（`v<年>.<周>.*`）与 `project.yml` 里的 `CFBundleShortVersionString`。
- 传入的年周必须等于发布当天的 ISO 年周，脚本会校验并拒绝。
- 已经按旧规则发出去的 `0.x` 版本不回滚、不改号；更新通道仍能识别旧三段数字版本，年周版本数值上更大（`2026.01.1 > 0.17.20`）。
- 版本号只由 `scripts/release.sh` 写入 `project.yml`。
- 脚本在哪个分支跑，就把 `HEAD` 推到**那个分支**（分支跑就推分支，不推 main）。在 worktree 里发版后要自己补一次 `git push origin <分支>:main`，或者发版前先把分支合进 main 再跑。
- 并行干活时版本号会被别人抢：发版前先跑 `scripts/release.sh --next`，再 `git tag --list "v<版本>"` 与 `gh release list` 各看一眼，撞了就顺延。

### 一行安装

- **发完版必须给一行安装命令**，不要只说「去下载 DMG」：

```bash
curl -fsSL https://github.com/pipi32167/Silvics/releases/download/v<版本>/install.sh | bash
```

- 这行由 `scripts/release.sh` 自动写进该 release 的 notes，`scripts/install.sh` 同时作为 release 资产上传。两者缺一就是 404：不要手写这行，也不要手工建 release。
- issue 回帖里也要带上这行，用户拿到的是这条命令，不是「先 clone 再跑 `scripts/install.sh`」。
- 回填旧版本用 `gh release upload <tag> scripts/install.sh --clobber` 加 `gh release edit <tag> --notes-file`，改前先备份 notes、改后 diff 确认其余内容一字未变。

### 验收报告

- 正文用 `shot-compare finish` 生成的 `report.md`。
- 不要手写报告，图片也不要手工拼。
- 报告五段：结论、用例表、偏差、未覆盖、复现命令。
- 证据必须是拼接图：并排、状态矩阵、2x 放大。
- 单张原图不算证据。
- **实现做完必须在该 issue 里回复，这是交付的一部分，不是可选项。** 没有 issue 回复视为没做完。截图也要内嵌进回复，不能只丢一个报告链接。
- 回复里写清：改了什么（逐条对应用户提的问题）、每条的原因、全量测试结果（`Executed N tests` 那一行）、报告链接、已知未覆盖项、还没做的后续。
- 标题写版本号（未发版就写目标版本并注明未发版）。
- **只验默认主题。** 除用户明确要求，验收一律只出默认主题（苔绿浅色）的截图；浅色/深色、其他主题的额外取证不算加分，也不要为它多花时间。
- **按用户报的触发场景取证。** 用户说「标签太多出现滚动条后文字被截」，就用「标签多 + 默认窗口高度」的真 fixture 去复现，不要用「把窗口压矮」这类近似手法替代；近似 fixture 拍出来全绿也不能说明问题没有。

### 报告入库

- 放 `docs/acceptance/<功能>-v<版本>/`。
- 结构：`report.md` 加 `artifacts/*.png`。
- 图片先 `sips -Z 1280` 压一遍，整份 ≤ 2 MB。
- issue 评论里链这份报告的 GitHub 地址。

### 发版前检查

1. `xcodebuild test` 全过。
2. 报告齐，图能打开。
3. 跑过 `xctest-cache-clean.sh`。
