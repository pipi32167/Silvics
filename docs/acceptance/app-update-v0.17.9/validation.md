# 自动化验证与限制（issue #106）

本轮是验收后的复审修复。界面与截图未变（`report.md` 与 `artifacts/` 原样保留），
改动集中在更新链路的并发、暂存校验与安装路径纪律。

## 构建

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build
```

结果：`BUILD SUCCEEDED`，新代码零警告。

## 测试

更新专项（本轮新跑）：

```bash
xcodebuild ... test-without-building \
  -only-testing:SilvicsTests/AppUpdateVersionTests \
  -only-testing:SilvicsTests/AppUpdateFeedTests \
  -only-testing:SilvicsTests/AppUpdateSchedulerTests \
  -only-testing:SilvicsTests/AppUpdateSettingsTests \
  -only-testing:SilvicsTests/AppUpdateCoordinatorTests \
  -only-testing:SilvicsTests/AppUpdateStagerTests \
  -only-testing:SilvicsTests/AppUpdateInstallerTests
```

结果：`Executed 62 tests, with 0 failures (0 unexpected)`。

全量（排除 `FontInstallScriptTests`，原因见文末）：

```bash
xcodebuild ... test-without-building -skip-testing:SilvicsTests/FontInstallScriptTests
```

结果：`Executed 1690 tests, with 0 failures (0 unexpected) in 177.823 seconds`，退出码 0。
含字体脚本类时应为 1717 条；1690 条不能称作全量全过。

## 本轮修掉的缺陷与对应用例

1. **取消下载后的状态竞态**（`AppUpdateCoordinator`）
   - 以前取消只把 `downloadTask` 置空，被取消的任务醒来后照样写 `phase` / 进度 / 句柄，
     能把新一代任务的结果覆盖成「待下载」，并让 `isBusy` 变假，于是多开一次下载。
   - 现在每次下载发一个代次（`DownloadJob.generation`），取消时代次前进一格，
     旧任务的所有写入都被代次拦住；作废的暂存包当场交给 `stager.discard` 删掉。
   - 复用暂存包改成整套载荷身份比较（版本 + 资产名 / 大小 / 下载地址 + SHA-256），
     发布说明改了不重下、包被重打过就重下；被新发布顶掉的暂存目录即时清理。
   - 用例：`testCancelledDownloadCannotClobberNewerTask`、`testStopCancelsDownloadAndManualRestartStillWorks`、
     `testRapidToggleKeepsOnlyTheNewestDownload`、`testChangedChecksumForcesFreshDownload`、
     `testSupersededStagedPayloadIsDiscarded`。

2. **暂存阶段就验包**（`AppUpdateStager`）
   - 以前校验和与解包过了就标「已就绪」，bundle id / 版本 / 签名拖到退出安装时才验。
   - 现在解包后立刻在后台队列（与 `hdiutil` / `ditto` / `codesign` 同一处）验 bundle id、
     版本、可执行文件存在与 `codesign --verify --strict`，不过就删暂存目录并报错。
   - 用例：`testStagesVerifiedData`（含「检查不在主线程」断言）、`testRejectsStagedAppWithWrongVersion`、
     `testRejectsStagedAppWithWrongBundleID`、`testRejectsStagedAppWithoutExecutable`。

3. **安装器的路径纪律**（`AppUpdateInstaller`）
   - 安装计划是磁盘上的可写 JSON、路径还能从命令行给，以前 `apply` 直接拿它递归删暂存目录、
     搬备份，等于把 `rm -rf` 交出去。
   - 现在所有路径都按已知根推导再比对：目标是 `installRoot/Silvics.app` 这一个确切路径；
     暂存包只认 `updatesRoot/stage-*/Silvics.app`，日志与安装计划从它推出；
     备份只认目标目录里的 `.Silvics-backup-*.app`；计划文件本身也必须在暂存目录里。
   - 替换前一刻重跑目标检查（存在 / 非符号链接 / 可写 / bundle id / 没有第二个实例 / 非 root），
     读不到进程表就失败关闭；进程表改用 libproc（`proc_listpids` + `proc_pidpath`），
     不再解析 `ps` 文本，路径带空格也不会拆错。
   - 替换改为原子交换 `renamex_np(RENAME_SWAP)`：进程在交换前后死掉，目标路径上都有一份完整 App；
     不支持交换的文件系统退回两次 move，先把旧版本搬到备份路径。
   - 恢复备份不再在安装结束时删掉，改由新版本启动后 `removeSettledRecoveryBackups` 清理
     （重启验收通过才删；路径从运行中的 App 父目录推导，只认前缀 + `.app` 后缀）。
   - 用例：`testApplyRejectsPlanPathsOutsideKnownRoots`（5 项路径逐项篡改，被指的目录一个都不许删）、
     `testApplyRejectsPlanFileOutsideStagingWorkspace`、`testApplyRechecksRunningInstanceBeforeReplacement`、
     `testApplyRechecksTargetSymlinkBeforeReplacement`、`testApplyRejectsExistingBackupPath`、
     `testUnreadableProcessListFailsClosed`、`testOtherRunningInstanceMatchToleratesSpacesInPath`、
     `testPrepareRejectsRenamedCopy`、`testRecoveryBackupsAreRemovedOnlyWhenTheNewAppRuns`、
     `testApplyRelaunchOpensExactTargetPathWithSpaces`。

4. **真实交接（临时根 + 真签名夹具）**
   - `testApplyFromCommandLineHandoffWithSignedFixture`：临时 `Applications/` 与 `Updates/` 两个根，
     新旧两份 App 都用 `codesign --force --sign -` 真签名，走 `prepareInstall` 写计划 JSON →
     `applyFromCommandLine(planPath:)` → 真实 `AppUpdateBundleInspector`（含 `codesign --verify --strict`）
     → 真实 `ditto` → 原子交换。断言退出码 0、目标变 0.18.0、备份留着 0.17.9、暂存目录被清掉。
   - `testApplyFromCommandLineRejectsForeignPlanWithoutWritingThere`：把计划放到暂存目录以外、
     并把 `workspacePath` 改成外层的根，断言退出码 1、那个目录和里面的文件都还在、也没有写出 `install.log`。
   - 全程不碰 `/Applications`、不联网、不执行任何下载来的代码；重新启动用 `open -n "<路径>"`，
     断言只作为单个 argv 参数传入（带空格的路径不会被拆开）。

## 数据隔离

六个状态分别使用 `/tmp/silvics-106-final-shots/<状态>/` 下的 sqlite 与 vault，启动参数：

```bash
SILVICS_DB="$SANDBOX/silvics.sqlite" SILVICS_VAULT="$SANDBOX/vault" \
SILVICS_NO_SYNC=1 SILVICS_NO_UPDATE=1 \
SILVICS_CAPTURE=... SILVICS_SHOW=settings-about \
SILVICS_UPDATE_STATE=ready SILVICS_UPDATE_AUTO=1 SILVICS_UPDATE_VERSION=0.18.0
```

- 截图里的「数据库目录」显示 `/tmp/silvics-106-final-shots/<状态>`，是真实在用的库目录。
- 取证前后 `defaults read com.silvics.app silvics.updates.settings` 都报 key 不存在：DEBUG 注入没有写真实更新偏好。
- 真实库与 vault 未写入；未执行同步。
- 单元测试一律用 `FileManager.default.temporaryDirectory` 下的临时根与注入的进程表，
  不读写 `/Applications`，也不碰真实 `Updates` 目录。

## 取证通道限制

`SILVICS_CAPTURE` 走 `cacheDisplay`，把 `NSSwitch` 一律画成关闭；同页「同步」「定时同步」等既有开关同样如此。
这是截图通道的渲染限制，不是更新开关状态错误。自动更新开启由「退出时安装」状态文案、DEBUG 注入的
coordinator 状态和 `AppUpdateCoordinatorTests` 证明。未用 `screencapture`，避免屏幕录制授权。

## 安装与平台限制

- 信任链：固定仓库 `pipi32167/Silvics` + 固定资产名 `Silvics-{x.y.z}.dmg` + release 正文 SHA-256；
  ad-hoc 签名只能证明包体完整性，不能证明发布者身份。
- 只替换 `installRoot/Silvics.app`；拒绝 root/sudo、不在安装目录、改过名的副本、符号链接目标、
  bundle id 不符、另一实例正在运行、读到进程表失败。改过名的副本（`Silvics 2.app`）也拒绝，
  这是本轮新增的严格化：宁可让用户手动重装，也不去猜哪个才是「这一份」。
- 安装先暂存到 `~/Library/Application Support/Silvics/Updates/stage-*`，验签名后 `ditto` 到同卷，
  原子交换，失败回滚；安装后移除 quarantine，不改任何 Gatekeeper / 安全设置。
- 恢复备份 `.Silvics-backup-*.app` 留在安装目录，由新版本下一次启动时删除；新版本起不来时它仍在原位。
- 未执行真实 GitHub Release 下载与覆盖安装；真实 DMG、Gatekeeper、`/Applications` 首次启动的端到端仍待真机验收。
- 手动安装路径里 `prepareInstall`（含一次 `codesign` 校验）仍在主 actor 上同步跑，实测毫秒级；
  包体校验已移到暂存阶段的后台队列。

## 未覆盖：`FontInstallScriptTests`（27 条，与本 issue 无关）

该类在本工作区（外部卷 `/Volumes/WD_BLACK_2T`）跑不动，本轮仍未解决，但把范围缩到了可复现的证据：

- 现象：`xcodebuild test` 里第一个用例 `testAcceptsTTCCollection` 卡住，`sample` 出来的
  `/bin/bash .../scripts/install-fonts.sh` 进程 787/787 个样本都在 `__open`（`__open + 8`）。
- 同一份脚本、同一份 `.ttc` 夹具、同一套环境（`HOME` 指临时 home、`PATH=/usr/bin:/bin`、
  `SILVICS_FONT_OPEN=/usr/bin/true`）在 shell 里直接跑：0.055 s 内退 0，59 秒都没卡。
- 测试宿主把 stdin 换成 `/dev/null` 也照样卡；说明与「stdin 是终端」无关。
- 试过一条有界（240 s）的内部卷镜像路线：`.` 派生数据 630 MB 且 `#filePath` 会把源码根写死，
  必须整份重编才能换源码根，不属于「顺手一步」的改动，本轮没做。
- 处理：全量测试用 `-skip-testing:SilvicsTests/FontInstallScriptTests`；该类 27 条单独记一条跟进，
  不混入本 issue 的验收结论。本轮未改任何字体相关代码。
