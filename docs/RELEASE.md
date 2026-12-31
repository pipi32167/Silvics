# 发布流程

版本号只由 `scripts/release.sh` 写进 `project.yml`。不要手改，也不要手打 tag。

## 版本策略

版本格式 `<ISO周年>.<ISO周号两位补零>.<minor>`，例 `2026.48.1`、`2026.07.1`。

| 位 | 取值 |
| --- | --- |
| ISO 周年 | 发布当天的 ISO 周年（4 位），周一起始，跨年周归 ISO 周年，不出现第 0 周 |
| ISO 周号 | 发布当天的 ISO 周号，两位补零（`01`–`53`） |
| minor | 同一 ISO 年周内从 `1` 开始，每发一次 +1；进入新周重置为 `1` |

tag 形如 `v2026.48.1`，与 `CFBundleShortVersionString` 一致。
传入版本的年周必须等于发布当天的 ISO 年周，脚本会在预检前校验。
`CFBundleVersion`（构建号）用 `git rev-list --count HEAD`，每次发布唯一，不用手管。

## 发版前：先合并到 main

发版脚本在哪个分支跑，就把 `HEAD` 推到**那个分支**。所以顺序固定：

1. 功能分支提 PR，合并进 `main`。
2. 在 `main` 的干净工作区发版（不要在功能分支或 worktree 里直接发）。

在功能分支上跑会得到「tag 有了、main 没有」的状态，事后要手工补 `git push origin <分支>:main`。

## 常用命令

```bash
# 0. 取当前 ISO 年周的下一个版本号（同周已有版本取 minor 最大者 +1，否则 1）
#    只看已有 tag 与 project.yml，不构建、不跑测试、不改文件，工作区脏也能跑
NEXT="$(scripts/release.sh --next)"   # 例：2026.53.1

# 1. 验证 GitHub 上传通道（可选，怀疑网络时用）
scripts/release.sh --check-upload

# 2. 先干跑：跑单测 + 构建 + 打包，不提交、不打 tag、不上传
scripts/release.sh "$NEXT" --dry-run

# 3. 正式发布（跑单测 → 构建 → 打包 → 二次确认）
scripts/release.sh "$NEXT"

# 4. 确认这次只动打包相关的东西，跳过单测门禁（发版记录里写原因）
scripts/release.sh "$NEXT" --skip-tests
```

干跑完记得还原版本号：`git checkout -- project.yml`。

单测门禁会跑 `xcodebuild test`（Debug、跳过签名），任一条红就停。
日志在 `${TMPDIR:-/tmp}/silvics-release-test.log`。

## ```text
预检（Xcode / xcodegen / gh / 工作区干净 / tag 不存在）
  → 跑单测（任何一条红就停；--skip-tests 可跳过）
  → 写版本号 + 构建号到 project.yml
  → xcodegen generate
  → Release 构建（arm64）
  → 断言 Info.plist 版本
  → ad-hoc 签名 + codesign --verify --strict + xattr -cr
  → dist/dmg-root（App + Applications 符号链接）→ hdiutil UDZO
  → hdiutil verify + sha256
  → 生成 release notes（概述 + git log + 安装说明 + 校验和）
  → commit chore(release) → annotated tag → git push（SSH）
  → gh release create --verify-tag
```

产物：`dist/Silvics-<版本>.dmg`、`dist/release-notes.md`。`dist/` 不入库。

## 验收报告归档

每次验收的产物放 `docs/acceptance/<主题>-v<版本>/`，版本号与该次发布一致：

```text
docs/acceptance/ime-render-v0.8.1/report.md
docs/acceptance/ime-render-v0.8.1/artifacts/
```

主题用小写英文短横线，跟分支名里的关键字对齐。先按功能命名再改版本号，
会让「这个报告对应哪个包」需要翻 git 历史才能回答。

## 签名

没有 Apple 开发者证书，包里是 **ad-hoc 签名**（`codesign --sign -`），未公证。

后果：下载者首次打开会被 Gatekeeper 拦。安装说明写在 release notes 里：

1. 拖进「应用程序」。
2. Finder 里右键 App →「打开」→ 再点「打开」。
3. 或者先 `xattr -d com.apple.quarantine /Applications/Silvics.app`。

拿到 Developer ID 后，把脚本里 `codesign --sign -` 换成证书名，再加
`xcrun notarytool submit` 与 `xcrun stapler staple` 两步即可。

## 本机安装

最省事的是 release 资产里的 `install.sh`，一行装好（不需要 clone）：

```bash
curl -fsSL https://github.com/pipi32167/Silvics/releases/download/v<版本>/install.sh | bash
# 换最新版：.../releases/latest/download/install.sh
# 只装不启动：... | bash -s -- --no-launch
```

这行由 `scripts/release.sh` 写进 release notes，`scripts/install.sh` 同时作为资产上传。
也可以从仓库里直接跑：

```bash
scripts/install.sh                 # 装 GitHub 上的最新版，装完启动
scripts/install.sh 0.17.0          # 装指定版本
scripts/install.sh 0.17.0 --no-launch   # 只装不启动
scripts/install.sh --help          # 用法
```

它做这几件事，任何一步失败都打印原因、退出码非 0，且不动 `/Applications`：

1. 取版本与资产地址：有 `gh`（已登录）就 `gh release view`，否则直连
   `https://api.github.com/repos/pipi32167/Silvics/releases`。
2. 从 release 说明里的 `sha256: <64 位>` 取校验和，下载后 `shasum -a 256` 比对，不符即中止。
3. `curl --noproxy '*'` 下载到 `mktemp -d` 的临时目录。
4. `hdiutil attach -nobrowse -readonly -mountpoint <临时目录里的空目录>`，并核对卷内 App 版本。
5. 退出正在运行的 Silvics（只认 `/Applications/Silvics.app` 起的进程；先发 quit 事件，20 s 未退才强杀），
   `rm -rf` 旧 App，`ditto` 拷新的。
6. **拷贝之后**才 `xattr -dr com.apple.quarantine`，然后校验版本、`codesign --verify --strict`、启动。
7. `trap` 里卸挂载、删临时目录：任何退出路径都不留挂载。

下载通道（`api.github.com` 接口查询与 DMG 下载共用 `fetch`，不要只改一处）：

- 配了代理就只走代理：`SILVICS_DOWNLOAD_PROXY` > `HTTPS_PROXY` > `ALL_PROXY`（curl `-x`）。
- 没配就先直连（`--noproxy '*'`，本机实测直连更快）；失败则探测 `127.0.0.1:7890`
  的 TCP 端口，能连上就用它重试一次，并打印实际走的是直连还是代理。
  上一次已经落在代理上，下一次请求先用代理，不再白等一轮超时。
- 每个 curl 都带 `--connect-timeout 15` 与 `-m`（接口 30 s、整包 600 s），不会挂死。

脚本只替换 `/Applications/Silvics.app`，不读写 `~/Library/Application Support/Silvics`（库）
与 `~/Documents/Silvics Vault`（笔记）。

### 为什么每次新版本都要重新信任

这个包是 ad-hoc 签名（`codesign --sign -`），没有 Team ID，Gatekeeper 的 designated requirement
退化成 cdhash：

```text
Signature=adhoc
TeamIdentifier=not set
designated => cdhash H"e4ecbb0e..."
```

cdhash 由可执行文件内容算出，每次重新构建都变。所以新版本在系统眼里是**另一个陌生 App**，
上一版的「仍要打开」记录不继承 —— 这就是「每发一版都要去隐私与安全性里点一次」的根因。
签名身份（Developer ID + Team ID）才会稳定，DR 就会变成「同一开发者签的都信任」。

### 为什么脚本不弹窗

两个条件缺一不可：

- **不带 `com.apple.quarantine`**：这个标记是浏览器打上的；`curl` 下载不打标记，
  所以第一次评估 Gatekeeper 时就没有「从网上下载」这个前提。
- **从 `/Applications` 启动**：带隔离标记的 App 首次启动会被搬到
  `/private/var/folders/.../AppTranslocation/` 里跑，进程路径能看出来。

顺序也重要：`ditto` 会把源卷上的隔离标记一起带过来，**先清源卷无效**，必须在拷到
`/Applications` 之后对目标 `xattr -dr`。

所以 `scripts/install.sh` 装完不弹「无法验证开发者」。从浏览器下 DMG 手动装的路径仍然会弹——
那是 Gatekeeper 在评估带 quarantine 的包，跟签名方式无关。

### 前提与限制

- 需要 macOS 14+、Apple 芯片（包是 arm64）。
- 需要写 `/Applications` 的权限（用 sudo 跑会装成 root 所有，别这么干）。
- ad-hoc 签名只能保证「包没被损坏」（`codesign --verify --strict`），**不证明来源**。
- 要彻底不弹窗、别人的机器上也不弹，只有一条路：Apple 开发者账号 → Developer ID
  证书签名 → `xcrun notarytool submit` 公证 → `xcrun stapler staple`。届时签名步骤换成
  证书名，本脚本的其余逻辑不用改。
- 不装证书的替代做法就两种：本机自己用走 `scripts/install.sh`；给别人时在 release notes 里
  写清右键「打开」。

### 常见失败

| 现象 | 原因与处理 |
| --- | --- |
| `取不到发布信息` | 版本不存在（`gh` 打印 `release not found`），或 `gh` 未登录、`api.github.com` 不通 |
| `sha256 不符` | 下载被截断或代理改了内容，重跑即可；连续不符就别装 |
| `DMG 里的 App 是 X，期望 Y` | 挂到了别的卷。脚本用的是具名 mountpoint，正常撞不上；查 `mount \| grep -i silvics` 有无残留 |
| `安装可能不完整` | 版本/签名/隔离标记三者之一不符，脚本已替换 App。按提示重跑 |
| `20 秒内没退出，强制结束` | App 有模态对话框或卡在同步。已强杀，未保存的输入会丢 |

## 失败处理

| 现象 | 处理 |
| --- | --- |
| tag 已存在 | `scripts/release.sh --rollback <版本>` 后重发 |
| 发布到一半失败（release 建了一半） | 同上回滚，再重跑 |
| 上传 404 / 卡住 | 先 `--check-upload`；本机 `github.com` 的 HTTPS 不通，需要代理时设 `SILVICS_SPM_PROXY=http://127.0.0.1:7890` |
| 构建卡在 `Fetching from https://github.com` | 同上，设 `SILVICS_SPM_PROXY` |
| 想要中文概述 | `RELEASE_SUMMARY="一句话概述" scripts/release.sh 2026.53.1` |

回滚只删 tag 与 release，不自动 revert 版本提交。需要时 `git revert`。

## 发布后自检

```bash
gh release view v2026.53.1 --repo pipi32167/Silvics
hdiutil attach dist/Silvics-2026.53.1.dmg   # 能看到 App 与 Applications 链接
codesign --verify --strict "/Volumes/Silvics/Silvics.app"
shasum -a 256 dist/Silvics-2026.53.1.dmg    # 与 release notes 里的值对比
```
