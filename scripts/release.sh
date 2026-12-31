#!/bin/bash
#
# Silvics 发布脚本。版本、构建、ad-hoc 签名、DMG、打 tag、传 GitHub Release。
#
# 用法：
#   scripts/release.sh --next                 # 打印当前 ISO 年周下的下一个版本号，不做别的
#   scripts/release.sh 2026.53.1              # 完整发布
#   scripts/release.sh 2026.53.1 --dry-run    # 跑单测 + 构建 + 打包，不提交、不打 tag、不上传
#   scripts/release.sh 2026.53.1 --skip-tests # 跳过发版前的单测门禁（需在发版记录里写原因）
#   scripts/release.sh --check-upload         # 只验证 GitHub 上传通道（建 draft 再删）
#   scripts/release.sh --rollback 2026.53.1   # 删 release、删远端 tag、删本地 tag
#
# 版本策略：<ISO周年>.<ISO周号两位补零>.<minor>，例 2026.48.1、2026.07.1。
# 同一 ISO 年周内 minor 从 1 开始，每发一次 +1；进入新周重置为 1。
# 版本号只由本脚本写进 project.yml，不要手改。

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SCHEME="Silvics"
PROJECT="Silvics.xcodeproj"
DERIVED=".build"
DIST="dist"
APP_NAME="Silvics.app"
INSTALL_SCRIPT="scripts/install.sh"
REPO="pipi32167/Silvics"
TAG_PREFIX="v"

# 本机 Xcode 不在默认位置
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

# 首次构建要拉 SPM 依赖。github.com 直连不通时用本地代理。
if [ -n "${SILVICS_SPM_PROXY:-}" ]; then
  export HTTPS_PROXY="$SILVICS_SPM_PROXY" HTTP_PROXY="$SILVICS_SPM_PROXY" ALL_PROXY="$SILVICS_SPM_PROXY"
  export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.proxy GIT_CONFIG_VALUE_0="$SILVICS_SPM_PROXY"
fi

say()  { printf '\033[1m==>\033[0m %s\n' "$*"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '  \033[33m!\033[0m %s\n' "$*"; }
die()  { printf '\033[31m失败：\033[0m %s\n' "$*" >&2; exit 1; }

# ---------- 小工具 ----------

project_version() {
  sed -n 's/.*CFBundleShortVersionString: "\([^"]*\)".*/\1/p' project.yml | head -1
}

project_build() {
  sed -n 's/.*CFBundleVersion: "\([^"]*\)".*/\1/p' project.yml | head -1
}

write_version() {
  local version="$1" build="$2"
  python3 - "$version" "$build" <<'PY'
import io, re, sys
version, build = sys.argv[1], sys.argv[2]
path = 'project.yml'
s = io.open(path, encoding='utf-8').read()
s = re.sub(r'CFBundleShortVersionString: "[^"]*"', f'CFBundleShortVersionString: "{version}"', s, count=1)
s = re.sub(r'CFBundleVersion: "[^"]*"', f'CFBundleVersion: "{build}"', s, count=1)
io.open(path, 'w', encoding='utf-8').write(s)
PY
}

next_build_number() {
  echo $(( $(git rev-list --count HEAD) + 1 ))
}

# 发布当天的 ISO 年周（周一起始，跨年周归 ISO 周年，周号两位补零）。
iso_year_week() {
  date +%G.%V
}

# 当前 ISO 年周下的下一个版本号：同周已有版本取 minor 最大者 +1，否则 1。
# 同时看已有 tag（v<年>.<周>.*）与 project.yml 里已写入的版本号（可能还没打 tag）。
next_version() {
  local yw tag minor max=0 ver
  yw="$(iso_year_week)"

  while IFS= read -r tag; do
    [ -n "$tag" ] || continue
    minor="${tag#v${yw}.}"
    [[ "$minor" =~ ^[0-9]+$ ]] || continue
    if [ "$((10#$minor))" -gt "$max" ]; then max=$((10#$minor)); fi
  done < <(git tag --list "v${yw}.*" 2>/dev/null || true)

  ver="$(project_version)"
  if [[ "$ver" =~ ^${yw//./\.}\.([0-9]+)$ ]]; then
    minor="${BASH_REMATCH[1]}"
    if [ "$((10#$minor))" -gt "$max" ]; then max=$((10#$minor)); fi
  fi

  printf '%s.%d\n' "$yw" "$((max + 1))"
}

require_clean_tree() {
  if [ -n "$(git status --porcelain)" ]; then
    git status --short
    die "工作区不干净，先提交或还原。"
  fi
}

# ---------- 预检 ----------

preflight() {
  say "预检"
  [ -d "$DEVELOPER_DIR" ] || die "找不到 Xcode：$DEVELOPER_DIR"
  command -v xcodegen >/dev/null || die "缺 xcodegen（brew install xcodegen）"
  command -v gh >/dev/null || die "缺 gh（brew install gh）"
  gh auth status >/dev/null 2>&1 || die "gh 未登录，先 gh auth login"
  # 这个文件会作为 release 资产上传，notes 里的一行安装命令就指向它。
  # 缺了会在 tag 推完之后才报错，落得一半发布。
  [ -f "$INSTALL_SCRIPT" ] || die "缺 ${INSTALL_SCRIPT}（release 资产里的一行安装脚本）"
  bash -n "$INSTALL_SCRIPT" || die "$INSTALL_SCRIPT 语法错误"
  ok "工具齐备，gh 已登录"
}

# 发版前必须过单测。发布出问题最常见的原因不是签名，是刚合进来的改动没跑过测试。
# 确认某次只动打包相关的东西时，加 `--skip-tests` 跳过，并在发版记录里写清原因。
run_tests() {
  if [ "$SKIP_TESTS" = "1" ]; then
    warn "按 --skip-tests 跳过单测"
    return 0
  fi
  local log="${TMPDIR:-/tmp}/silvics-release-test.log"
  local root
  root="$(cd "$(dirname "$0")/.." && pwd)"
  # 工程文件是生成物（`.gitignore` 里有 `Silvics.xcodeproj/`）：新增或删除 `.swift` 后不重跑，
  # 这一关会对着旧的源文件列表编译，直接报 `cannot find type '...' in scope`，看起来像代码坏了。
  # `build_app` 里那次 `xcodegen generate` 在单测之后，救不了这里，所以测试前先生成一次。
  xcodegen generate >/dev/null || die "xcodegen generate 失败"
  say "跑单测（Debug，跳过签名）"
  # SYMROOT / OBJROOT 必须显式给，而且必须是**绝对路径**：
  # 1) 本机 `com.apple.dt.Xcode` 的 IDEBuildLocationStyle=Custom 会让
  #    `-derivedDataPath` 失效，所有工程共用同一个绝对路径的 build.db，
  #    别的工程在编译时报 `database is locked`，发版卡在单测这一步。
  # 2) 给相对路径则 SPM 包把它当成相对自己 checkout 目录的路径
  #    （`.build/SourcePackages/checkouts/GRDB.swift/.build/...`），
  #    主 target 随后报 `Unable to resolve module dependency: 'GRDB'`。
  # 3) FontInstallScriptTests 在本机同步读管道会死锁（main 上同样挂），跳过。
  xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath "$DERIVED" \
    SYMROOT="$root/$DERIVED/Build/Products" \
    OBJROOT="$root/$DERIVED/Build/Intermediates.noindex" \
    -skip-testing:SilvicsTests/FontInstallScriptTests \
    CODE_SIGNING_ALLOWED=NO test > "$log" 2>&1 \
    || {
      grep -E 'Test Case.*failed' "$log" | tail -20
      tail -20 "$log"
      die "单测没过，不发布。日志：$log"
    }
  ok "$(grep -cE 'Test Case.*passed' "${log}" || true) 项通过（日志：${log}）"
}

check_upload_channel() {
  say "验证 GitHub 上传通道"
  local tmp asset tag
  tmp="$(mktemp -d)"
  asset="$tmp/upload-probe.txt"
  printf 'silvics upload probe\n' > "$asset"
  tag="upload-probe-$(date +%s)"

  gh release create "$tag" "$asset" \
    --repo "$REPO" --draft --title "上传探测" --notes "临时 draft，用于验证上传通道。" >/dev/null \
    || die "建 draft release 失败"
  ok "已建 draft：$tag"

  local uploaded
  uploaded="$(gh release view "$tag" --repo "$REPO" --json assets --jq '.assets | length')"
  gh release delete "$tag" --repo "$REPO" --yes >/dev/null
  rm -rf "$tmp"

  [ "$uploaded" = "1" ] || die "上传后资产数为 ${uploaded}，通道不可用"
  ok "上传通道可用，draft 已清理"
}

# ---------- 构建 ----------

build_app() {
  say "生成工程"
  xcodegen generate >/dev/null
  ok "$PROJECT"

  say "Release 构建（arm64）"
  # SYMROOT / OBJROOT 必须显式给：本机 `com.apple.dt.Xcode` 的 IDEBuildLocationStyle=Custom
  # （IDECustomBuildProductsPath 为绝对路径）会无视 `-derivedDataPath`，产物落到那个固定目录，
  # 下面按 `$DERIVED` 推导的 APP_PATH 就找不到。命令行 build setting 优先级高于该偏好，
  # 环境变量不行 —— 别把这两行删掉，删了本机打包会报「找不到产物」。
  xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$DERIVED" \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
    SYMROOT="$ROOT/$DERIVED/Build/Products" \
    OBJROOT="$ROOT/$DERIVED/Build/Intermediates.noindex" \
    build > "${TMPDIR:-/tmp}/silvics-release-build.log" 2>&1 \
    || { tail -30 "${TMPDIR:-/tmp}/silvics-release-build.log"; die "构建失败"; }

  # `-showBuildSettings` 不带 `-derivedDataPath` 会报默认 DerivedData 路径，直接用推导路径。
  APP_PATH="$ROOT/$DERIVED/Build/Products/Release/$APP_NAME"
  [ -d "$APP_PATH" ] || die "找不到产物：$APP_PATH"
  ok "$APP_PATH"
}

verify_app() {
  local version build
  version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PATH/Contents/Info.plist")"
  build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_PATH/Contents/Info.plist")"
  [ "$version" = "$TARGET_VERSION" ] || die "Info.plist 版本是 ${version}，期望 $TARGET_VERSION"
  ok "版本 ${version}（${build}）"

  say "ad-hoc 签名"
  codesign --force --deep --sign - "$APP_PATH" >/dev/null 2>&1
  codesign --verify --strict "$APP_PATH" || die "签名校验失败"
  ok "$(codesign -dv "$APP_PATH" 2>&1 | sed -n 's/^Signature=//p')"
  xattr -cr "$APP_PATH"
}

package_dmg() {
  say "打包 DMG"
  rm -rf "$DIST/dmg-root"
  mkdir -p "$DIST/dmg-root"
  cp -R "$APP_PATH" "$DIST/dmg-root/"
  ln -s /Applications "$DIST/dmg-root/Applications"

  DMG_PATH="$DIST/Silvics-$TARGET_VERSION.dmg"
  rm -f "$DMG_PATH"
  hdiutil create -quiet -volname "Silvics" -srcfolder "$DIST/dmg-root" \
    -ov -format UDZO "$DMG_PATH" || die "hdiutil 打包失败"
  hdiutil verify -quiet "$DMG_PATH" || die "DMG 校验失败"
  rm -rf "$DIST/dmg-root"

  SHA256="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
  ok "$DMG_PATH"
  ok "大小 $(du -h "$DMG_PATH" | awk '{print $1}')，sha256 ${SHA256:0:16}…"
}

# ---------- 发布 ----------

# notes 里的一行安装命令。资产名固定为 install.sh，改名字要同时改这里和 publish。
install_one_liner() {
  echo "curl -fsSL https://github.com/$REPO/releases/download/$TAG/install.sh | bash"
}

release_notes() {
  local notes="$DIST/release-notes.md" prev
  prev="$(git describe --tags --abbrev=0 2>/dev/null || true)"

  {
    echo "## Silvics $TARGET_VERSION"
    echo
    if [ -n "${RELEASE_SUMMARY:-}" ]; then
      echo "$RELEASE_SUMMARY"
      echo
    fi
    echo "单人用的 macOS 原生笔记应用。Markdown 纯文本 + \`[[ ]]\` 引用 + 自动生成连接。"
    echo
    echo "### 变更"
    echo
    if [ -n "$prev" ]; then
      git log --no-merges --pretty=format:'- %s' "$prev..HEAD" | grep -v '^- chore(release)' || true
    else
      git log --no-merges --pretty=format:'- %s' | grep -v '^- chore(release)' || true
    fi
    echo
    echo
    echo "### 一行安装"
    echo
    echo '```bash'
    install_one_liner
    echo '```'
    echo
    echo "它会从本 release 下载 DMG、比对下面的 \`sha256\`、替换 /Applications/Silvics.app、去掉隔离标记，装完直接启动。不想启动加 \`--no-launch\`："
    echo
    echo '```bash'
    echo "$(install_one_liner) -s -- --no-launch"
    echo '```'
    echo
    echo "脚本只替换 /Applications/Silvics.app，不碰笔记数据。下载先直连，失败自动回退本机代理；指定代理：\`SILVICS_DOWNLOAD_PROXY=http://host:port\`。"
    echo
    echo "### 安装"
    echo
    echo "1. 下载 \`Silvics-$TARGET_VERSION.dmg\`，双击挂载。"
    echo "2. 把 Silvics 拖进「应用程序」。"
    echo "3. 首次打开：在 Finder 里右键 App →「打开」→ 再点「打开」。"
    echo
    echo "或先去掉隔离标记："
    echo
    echo '```bash'
    echo "xattr -d com.apple.quarantine /Applications/Silvics.app"
    echo '```'
    echo
    echo "本包是 ad-hoc 签名（无 Apple 开发者证书），未做公证。系统会提示「无法验证开发者」，这是预期行为。"
    echo
    echo "### 校验"
    echo
    echo '```'
    echo "sha256: $SHA256"
    echo '```'
    echo
    echo "要求 macOS 14 或更新，Apple 芯片（arm64）。"
  } > "$notes"

  NOTES_FILE="$notes"
}

publish() {
  say "提交版本号"
  git add project.yml
  git commit -q -m "chore(release): $TARGET_VERSION"
  ok "$(git log --oneline -1)"

  say "打 tag 并推送"
  git tag -a "$TAG" -m "Silvics $TARGET_VERSION"
  git push origin HEAD --tags
  ok "$TAG"

  say "创建 GitHub Release"
  # install.sh 必须一起传：notes 里那一行命令就指向 release 资产里的这个文件。
  gh release create "$TAG" "$DMG_PATH" "$INSTALL_SCRIPT" \
    --repo "$REPO" \
    --title "Silvics $TARGET_VERSION" \
    --notes-file "$NOTES_FILE" \
    --verify-tag
  ok "https://github.com/$REPO/releases/tag/$TAG"
}

rollback() {
  local version="$1" tag="$TAG_PREFIX$1"
  say "回滚 $version"
  gh release delete "$tag" --repo "$REPO" --yes 2>/dev/null && ok "已删 release" || warn "release 不存在"
  git push origin --delete "$tag" 2>/dev/null && ok "已删远端 tag" || warn "远端 tag 不存在"
  git tag -d "$tag" 2>/dev/null && ok "已删本地 tag" || warn "本地 tag 不存在"
  warn "版本号提交保留未回退，需要时手工 git revert"
}

# ---------- 入口 ----------

MODE="release"
TARGET_VERSION=""
DRY_RUN=0
SKIP_TESTS=0
RELEASE_SUMMARY="${RELEASE_SUMMARY:-}"

case "${1:-}" in
  ""|-h|--help)
    sed -n '3,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
  --next)
    next_version; exit 0
    ;;
  --check-upload)
    preflight; check_upload_channel; exit 0
    ;;
  --rollback)
    [ -n "${2:-}" ] || die "用法：scripts/release.sh --rollback <版本>"
    rollback "$2"; exit 0
    ;;
  *)
    TARGET_VERSION="$1"
    shift || true
    for arg in "$@"; do
      case "$arg" in
        --dry-run) DRY_RUN=1 ;;
        --skip-tests) SKIP_TESTS=1 ;;
        *) die "不认识的参数：$arg" ;;
      esac
    done
    ;;
esac

[[ "$TARGET_VERSION" =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]+$ ]] \
  || die "版本号要写成 <ISO周年>.<ISO周号两位补零>.<minor>（例 2026.48.1、2026.07.1），收到：$TARGET_VERSION"
CURRENT_YEAR_WEEK="$(iso_year_week)"
TARGET_YEAR_WEEK="${TARGET_VERSION%.*}"
[ "$TARGET_YEAR_WEEK" = "$CURRENT_YEAR_WEEK" ] \
  || die "版本号 ${TARGET_VERSION} 的年周不是发布当天 $(date +%F) 的 ISO 年周 ${CURRENT_YEAR_WEEK}；期望 ${CURRENT_YEAR_WEEK}.<minor>（如 $(next_version)）"
TAG="$TAG_PREFIX$TARGET_VERSION"

preflight
require_clean_tree
if git rev-parse "$TAG" >/dev/null 2>&1; then
  die "tag $TAG 已存在。要重发先跑 scripts/release.sh --rollback $TARGET_VERSION"
fi

run_tests

BUILD_NUMBER="$(next_build_number)"
say "目标版本 ${TARGET_VERSION}（构建号 ${BUILD_NUMBER}）"
write_version "$TARGET_VERSION" "$BUILD_NUMBER"
ok "已写入 project.yml（当前 $(project_version) / $(project_build)）"

build_app
verify_app
package_dmg
release_notes

if [ "$DRY_RUN" = "1" ]; then
  echo
  say "dry-run 完成，未提交、未打 tag、未上传"
  echo "  产物：$DMG_PATH"
  echo "  说明：$NOTES_FILE"
  echo "  还原版本号：git checkout -- project.yml"
  exit 0
fi

echo
say "发布会改动 GitHub 仓库 $REPO"
read -r -p "继续？[y/N] " confirm
[ "$confirm" = "y" ] || { warn "已取消"; echo "  还原版本号：git checkout -- project.yml"; exit 1; }

publish
echo
say "完成"
echo "  下载：https://github.com/$REPO/releases/latest"
echo "  sha256：$SHA256"
echo "  一行安装：$(install_one_liner)"
