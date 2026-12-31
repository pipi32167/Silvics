#!/bin/bash
#
# Silvics 本机安装脚本。下载 GitHub Release 的 DMG → 校验 sha256 → 替换 /Applications/Silvics.app
# → 去隔离标记 → 启动。全程不弹 Gatekeeper 的「仍要打开」对话框。
#
# 一行安装（脚本本身就在 release 资产里，不需要 clone）：
#   curl -fsSL https://github.com/pipi32167/Silvics/releases/latest/download/install.sh | bash
#
# 用法在下面的 usage() 里，不要改成 `sed` 读脚本自身：`curl | bash` 下 BASH_SOURCE 是空的，
# 一读就报错（issue #96）。
#
# 只替换 /Applications/Silvics.app，不碰 ~/Library/Application Support/Silvics
# 与 ~/Documents/Silvics Vault（笔记数据）。
# ---------------------------------------------------------------------------

set -euo pipefail

REPO="pipi32167/Silvics"
TAG_PREFIX="v"
API="https://api.github.com/repos/$REPO/releases"
APP_NAME="Silvics.app"
APP_DIR="/Applications"
APP_PATH="$APP_DIR/$APP_NAME"
BUNDLE_VERSION_FIELD="CFBundleShortVersionString"

# 所有 curl 都带 --connect-timeout 与 -m：卡住就失败，不要挂在那里等。
# 接口给小值（失败要尽快交给回退通道），整包给大值（慢通道下 10 MB 也要几分钟）。
CONNECT_TIMEOUT=15
API_MAX_TIME=30
DOWNLOAD_MAX_TIME=600

say()  { printf '\033[1m==>\033[0m %s\n' "$*"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '  \033[33m!\033[0m %s\n' "$*"; }
die()  { printf '\033[31m失败：\033[0m %s\n' "$*" >&2; exit 1; }
# 通道信息走 stderr：release_json 的 stdout 会被命令替换整个捕获下来当 JSON 用，
# 往 stdout 打一行字就解析不了。
note() { printf '  \033[2m%s\033[0m\n' "$*" >&2; }

usage() {
  cat <<'EOF'
Silvics 本机安装脚本。下载 GitHub Release 的 DMG → 校验 sha256 → 替换
/Applications/Silvics.app → 去隔离标记 → 启动。不弹 Gatekeeper 的「仍要打开」。

用法：
  install.sh                       装最新版并启动
  install.sh 0.17.0                装指定版本并启动
  install.sh 0.17.0 --no-launch    只装不启动
  install.sh --help                看这段用法

一行安装（脚本在 release 资产里，不需要 clone）：
  curl -fsSL https://github.com/pipi32167/Silvics/releases/latest/download/install.sh | bash

  # 装指定版本
  curl -fsSL https://github.com/pipi32167/Silvics/releases/download/v0.17.0/install.sh \
    | bash -s -- 0.17.0

下载通道：
  未配置代理时先直连，直连失败自动探测本机代理 127.0.0.1:7890 并重试一次。
  指定代理：SILVICS_DOWNLOAD_PROXY=http://127.0.0.1:7890
  也可以让它读 HTTPS_PROXY / ALL_PROXY（优先级：SILVICS_DOWNLOAD_PROXY > HTTPS_PROXY > ALL_PROXY）。

只替换 /Applications/Silvics.app，不碰 ~/Library/Application Support/Silvics
与 ~/Documents/Silvics Vault（笔记数据）。
EOF
}

# ---------- 临时目录与挂载的清理 ----------

WORK=""
MOUNT_POINT=""

# 任何退出路径都要卸挂载、删临时目录：残留挂载会让下一次安装读到旧版 App
# （hdiutil 撞名后自动挂成 /Volumes/Silvics 1，脚本却还读 /Volumes/Silvics）。
cleanup() {
  local code=$?
  trap - EXIT INT TERM HUP
  if [ -n "$MOUNT_POINT" ] && [ -d "$MOUNT_POINT" ]; then
    hdiutil detach "$MOUNT_POINT" -quiet >/dev/null 2>&1 \
      || hdiutil detach "$MOUNT_POINT" -force -quiet >/dev/null 2>&1 \
      || warn "卸载不进 ${MOUNT_POINT}，手工处理：hdiutil detach '$MOUNT_POINT' -force"
  fi
  if [ -n "$WORK" ] && [ -d "$WORK" ]; then
    rm -rf "$WORK"
  fi
  exit "$code"
}
trap cleanup EXIT INT TERM HUP

detach_mount() {
  [ -n "$MOUNT_POINT" ] || return 0
  local mp="$MOUNT_POINT"
  MOUNT_POINT=""
  hdiutil detach "$mp" -quiet >/dev/null 2>&1 \
    || hdiutil detach "$mp" -force -quiet >/dev/null 2>&1 \
    || { warn "卸载不进 $mp"; return 0; }
  rmdir "$mp" 2>/dev/null || true
}

# ---------- 参数 ----------

WANT_VERSION=""
LAUNCH=1

for arg in "$@"; do
  case "$arg" in
    -h|--help)
      usage
      exit 0
      ;;
    --no-launch)
      LAUNCH=0
      ;;
    -*)
      die "不认识的参数：${arg}（用法见 install.sh --help）"
      ;;
    *)
      [ -z "$WANT_VERSION" ] || die "只能指定一个版本号，多余的参数：$arg"
      WANT_VERSION="$arg"
      ;;
  esac
done

if [ -n "$WANT_VERSION" ]; then
  [[ "$WANT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "版本号要写成三段数字（如 2026.48.1 或 0.17.20），收到：$WANT_VERSION"
fi

# ---------- 预检 ----------

preflight() {
  say "预检"
  command -v curl >/dev/null || die "缺 curl"
  command -v hdiutil >/dev/null || die "缺 hdiutil（系统自带，不该缺）"
  command -v shasum >/dev/null || die "缺 shasum"
  command -v python3 >/dev/null || die "缺 python3（解析 release 接口用）"
  command -v ditto >/dev/null || die "缺 ditto"
  [ -w "$APP_DIR" ] || die "$APP_DIR 不可写，安装需要写入权限"
  ok "工具齐备，$APP_DIR 可写"
}

# ---------- 网络：通道选择（直连优先，失败回退本机代理）----------

# 显式配置的代理，优先级从高到低。设了就只走它 —— 用户明确指定了通道，
# 脚本不替他改主意，也不偷偷改回直连。
PROXY=""
PROXY_SOURCE=""
# 本机常用代理。没配置任何代理时，直连失败就探测这个并重试一次；
# 本机实测 github.com 的 releases 下载时通时不通，而 127.0.0.1:7890 一直可用。
LOCAL_PROXY="http://127.0.0.1:7890"
LOCAL_PROXY_STATE=""   # "" 未探测 / up / down
CHANNEL=""             # 上一次成功的通道：direct / proxy

pick_configured_proxy() {
  if [ -n "${SILVICS_DOWNLOAD_PROXY:-}" ]; then
    PROXY="$SILVICS_DOWNLOAD_PROXY"
    PROXY_SOURCE="SILVICS_DOWNLOAD_PROXY"
  elif [ -n "${HTTPS_PROXY:-}" ]; then
    PROXY="$HTTPS_PROXY"
    PROXY_SOURCE="HTTPS_PROXY"
  elif [ -n "${ALL_PROXY:-}" ]; then
    PROXY="$ALL_PROXY"
    PROXY_SOURCE="ALL_PROXY"
  fi
}

# 只做一次 TCP 连接探测，不发 HTTP 请求。用 bash 的 /dev/tcp 省掉 nc，
# 也不受 nc 版本差异影响；探测结果缓存，两个请求只探一次。
local_proxy_ready() {
  case "$LOCAL_PROXY_STATE" in
    up)   return 0 ;;
    down) return 1 ;;
  esac
  local hostport host port
  hostport="${LOCAL_PROXY#*://}"
  hostport="${hostport%%/*}"
  host="${hostport%:*}"
  port="${hostport##*:}"
  if [ -n "$host" ] && [ "$host" != "$hostport" ] && [ -n "$port" ] \
     && (exec 3<>"/dev/tcp/$host/$port") 2>/dev/null; then
    LOCAL_PROXY_STATE=up
    return 0
  fi
  LOCAL_PROXY_STATE=down
  return 1
}

# 发一次请求。$1 = direct|proxy，$2 = 输出文件，$3 = -m 上限，其余参数原样给 curl。
# -o 写在最后：调用方传的 --retry 之类不影响它。
# --location 必须有：资产地址会 302 到 objects.githubusercontent.com。
curl_request() {
  local channel="$1" out="$2" max="$3"
  shift 3
  if [ "$channel" = "proxy" ]; then
    local proxy_url="${PROXY:-$LOCAL_PROXY}"
    curl -fsSL -x "$proxy_url" --connect-timeout "$CONNECT_TIMEOUT" -m "$max" "$@" -o "$out"
  else
    # 没配代理时直连最快，而代理下大文件会拖慢甚至中断，所以显式 noproxy。
    curl -fsSL --noproxy '*' --connect-timeout "$CONNECT_TIMEOUT" -m "$max" "$@" -o "$out"
  fi
}

# 走指定通道请求一次。成功记下通道，失败只返回 1（不中止），由 fetch 决定回退。
try_channel() {
  local channel="$1" url="$2" out="$3" max="$4"
  shift 4
  local desc
  if [ "$channel" = "proxy" ]; then
    if [ -n "$PROXY" ]; then
      # 变量名必须带花括号：macOS 自带的 bash 3.2 会把紧跟的全角括号当成
      # 变量名的一部分，`$PROXY（` 直接报 "PROXY（: unbound variable"。
      desc="代理 ${PROXY}（${PROXY_SOURCE}）"
    else
      if ! local_proxy_ready; then
        note "本机代理 $LOCAL_PROXY 连不上，不回退"
        return 1
      fi
      desc="代理 ${LOCAL_PROXY}（自动探测）"
    fi
  else
    desc="直连"
  fi

  if curl_request "$channel" "$out" "$max" "$@" "$url" 2>"$WORK/curl.err"; then
    CHANNEL="$channel"
    rm -f "$WORK/curl.err"
    note "通道：$desc"
    return 0
  fi
  note "${desc}失败：$(tail -n 1 "$WORK/curl.err" 2>/dev/null)"
  rm -f "$WORK/curl.err"
  return 1
}

# 统一的取数入口：API 查询与 DMG 下载都走这里，通道策略只有这一份。
#   未配置代理：直连优先；失败再探测 127.0.0.1:7890 回退一次。
#               上一次已经落在代理上就先用代理，不再白等一轮超时。
#   配置了代理：只走配置的代理。
fetch() {
  local url="$1" out="$2" max="$3"
  shift 3
  if [ -n "$PROXY" ]; then
    try_channel proxy "$url" "$out" "$max" "$@" && return 0
    return 1
  fi
  if [ "$CHANNEL" = "proxy" ]; then
    try_channel proxy "$url" "$out" "$max" "$@" && return 0
    try_channel direct "$url" "$out" "$max" "$@" && return 0
    return 1
  fi
  try_channel direct "$url" "$out" "$max" "$@" && return 0
  try_channel proxy "$url" "$out" "$max" "$@" && return 0
  return 1
}

# ---------- 取发布的版本、资产地址、sha256 ----------

# 有 gh 且已登录就走 gh（快、走 SSH/HTTP 各通道都行），否则走 REST。
# REST 与 DMG 下载共用 fetch 的通道策略，不要在这里另写一套直连。
release_json() {
  local want="$1" url
  if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    # 无参 return：把 gh 自己的退出码往外传。包成 return 0 会把「版本不存在」
    # 变成「解析发布信息失败」的 python traceback。
    if [ -n "$want" ]; then
      gh release view "${TAG_PREFIX}${want}" --repo "$REPO" --json tagName,body,assets
    else
      gh release view --repo "$REPO" --json tagName,body,assets
    fi
    return
  fi

  if [ -n "$want" ]; then
    url="$API/tags/${TAG_PREFIX}${want}"
  else
    url="$API/latest"
  fi
  fetch "$url" "$WORK/release.json" "$API_MAX_TIME" || return 1
  cat "$WORK/release.json"
}

# 输出三行：版本号 / DMG 下载地址 / sha256。
# 校验和只认 release 说明里的 `sha256: <64 位>`，取不到就中止 —— 没有校验和的包不装。
parse_release() {
  python3 -c '
import json, re, sys

data = json.load(sys.stdin)
if isinstance(data, list):
    if not data:
        sys.exit("接口没有返回任何 release")
    data = data[0]

tag = (data.get("tag_name") or data.get("tagName") or "").strip()
version = tag[1:] if tag.startswith("v") else tag
if not version:
    sys.exit("release 里没有 tag")

body = data.get("body") or ""
name = "Silvics-%s.dmg" % version
assets = [a for a in (data.get("assets") or []) if a.get("name") == name]
if not assets:
    sys.exit("release %s 里没有资产 %s" % (tag, name))
asset = assets[0]
url = asset.get("browser_download_url") or asset.get("url") or ""
if not url:
    sys.exit("资产 %s 没有下载地址" % name)

m = re.search(r"sha256:\s*([0-9a-fA-F]{64})", body)
if not m:
    sys.exit("release 说明里没有 `sha256: <64 位>`，无法校验，不装")

print(version)
print(url)
print(m.group(1).lower())
'
}

resolve_release() {
  local want="$1" json meta
  if [ -n "$want" ]; then
    say "查询版本 $want"
  else
    say "查询最新版"
  fi

  # gh / curl 自己的报错打到 stderr（例如“release not found”、curl 的 404），留在上面当原因。
  if ! json="$(release_json "$want")"; then
    die "取不到发布信息（版本 ${want:-latest} 不存在，或网络 / gh 认证不通）"
  fi

  if ! meta="$(printf '%s' "$json" | parse_release 2>&1)"; then
    die "解析发布信息失败：$meta"
  fi

  VERSION="$(printf '%s\n' "$meta" | sed -n '1p')"
  ASSET_URL="$(printf '%s\n' "$meta" | sed -n '2p')"
  EXPECTED_SHA="$(printf '%s\n' "$meta" | sed -n '3p')"
  [ -n "$VERSION" ] && [ -n "$ASSET_URL" ] && [ -n "$EXPECTED_SHA" ] \
    || die "发布信息不完整（版本=${VERSION}）"

  if [ -n "$want" ] && [ "$VERSION" != "$want" ]; then
    die "release tag 是 ${TAG_PREFIX}${VERSION}，与要装的 $want 不符"
  fi
  ok "${VERSION}（${ASSET_URL}）"
}

# ---------- 下载与校验 ----------

download() {
  DMG="$WORK/Silvics-$VERSION.dmg"

  say "下载 Silvics $VERSION"
  # 通道：直连优先，失败回退本机代理（见 fetch）。
  # curl 下载的文件不带 com.apple.quarantine（那是浏览器打的标记），这是不弹窗的前提。
  if ! fetch "$ASSET_URL" "$DMG" "$DOWNLOAD_MAX_TIME" --retry 2 --retry-delay 2; then
    die "下载失败：${ASSET_URL}
  直连与本机代理都不通。有线可用时指定：SILVICS_DOWNLOAD_PROXY=http://host:port"
  fi
  ok "已下载 $(du -h "$DMG" | awk '{print $1}')"

  say "校验 sha256"
  local actual
  actual="$(shasum -a 256 "$DMG" | awk '{print $1}')"
  if [ "$actual" != "$EXPECTED_SHA" ]; then
    die "sha256 不符，已中止，$APP_PATH 未改动
  期望：$EXPECTED_SHA
  实际：$actual"
  fi
  ok "${actual:0:16}… 与 release 说明一致"
}

# ---------- 挂载与预检 DMG 内容 ----------

attach_dmg() {
  say "挂载 DMG"
  MOUNT_POINT="$WORK/mnt"
  mkdir -p "$MOUNT_POINT"
  # 必须给具名 mountpoint，不要靠 /Volumes/Silvics：上一次的挂载没卸干净时
  # hdiutil 会把新卷挂成 /Volumes/Silvics 1，而脚本仍然去读 /Volumes/Silvics，
  # 于是从上一版拷 App（实测把 0.17.0 装成了 0.16.2，版本号比目标低）。
  # 具名 mountpoint 由 hdiutil 独占，撞不上也不会被改名。
  hdiutil attach -nobrowse -readonly -quiet -mountpoint "$MOUNT_POINT" "$DMG" >/dev/null \
    || die "挂载 DMG 失败：$DMG"
  [ -d "$MOUNT_POINT/$APP_NAME" ] || die "DMG 里没有 $APP_NAME"

  SRC_VERSION="$(/usr/libexec/PlistBuddy -c "Print :$BUNDLE_VERSION_FIELD" \
    "$MOUNT_POINT/$APP_NAME/Contents/Info.plist" 2>/dev/null || true)"
  SRC_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \
    "$MOUNT_POINT/$APP_NAME/Contents/Info.plist" 2>/dev/null || true)"
  [ "$SRC_VERSION" = "$VERSION" ] \
    || die "DMG 里的 App 是 ${SRC_VERSION:-未知}，期望 ${VERSION}（挂到了别的卷？）"
  ok "DMG 内版本 ${SRC_VERSION}（${SRC_BUILD}）"
}

# ---------- 退出正在运行的 App ----------

# 只认可执行文件就是 /Applications/Silvics.app/Contents/MacOS/Silvics 的进程。
# 用 argv[0] 全等匹配，不做子串匹配 —— 子串会把命令行里带这个路径的 awk / bash 也匹配上
# （本机实测：自己就把自己算进了待杀进程）。用户同时开着 worktree 里的 Debug 产物、
# AppTranslocation 里的旧副本时，路径不同，也不会被误杀。
app_pids() {
  ps -ww -Ao pid=,command= \
    | awk -v exe="$APP_PATH/Contents/MacOS/Silvics" '$2 == exe { print $1 }'
}

quit_running() {
  local pids
  pids="$(app_pids)"
  if [ -z "$pids" ]; then
    ok "没有正在运行的 Silvics"
    return 0
  fi

  say "退出正在运行的 Silvics（pid $(echo $pids)）"
  # 先发标准的 quit 事件，让 App 走正常退出流程（存盘、断同步）。
  local oerr
  if ! oerr="$(osascript -e 'tell application "Silvics" to quit' 2>&1)"; then
    warn "quit 事件没发出去：${oerr}（照样轮询等，超时后改用信号）"
  fi
  # 20 秒：刚启动时索引重建、退出时后台同步扫尾都会拖住 quit。
  # 窗口给短了会误判成“卡死”直接强杀，正在编辑的输入就丢了。
  local i
  for i in $(seq 1 80); do
    if [ -z "$(app_pids)" ]; then
      ok "已退出"
      return 0
    fi
    sleep 0.25
  done

  # 20 秒仍未退出（弹着未保存提示、或同步卡死）就强制结束：
  # 不能带着一个正在跑的进程去 rm -rf 它的 bundle。
  warn "20 秒内没退出，强制结束（未保存的输入可能丢）"
  pids="$(app_pids)"
  # shellcheck disable=SC2086  # 多个 pid 要拆成多个参数
  [ -z "$pids" ] || kill $pids 2>/dev/null || true
  sleep 1
  pids="$(app_pids)"
  # shellcheck disable=SC2086
  [ -z "$pids" ] || kill -9 $pids 2>/dev/null || true
  sleep 1
  [ -z "$(app_pids)" ] || die "进程还在跑（pid $(app_pids)），不敢替换 $APP_PATH"
  ok "已强制结束"
}

# ---------- 安装 ----------

install_app() {
  say "安装到 $APP_PATH"
  rm -rf "$APP_PATH"
  ditto "$MOUNT_POINT/$APP_NAME" "$APP_PATH" || die "拷贝到 $APP_PATH 失败"
  ok "已替换"

  # 去隔离必须在拷贝之后：ditto 会把源卷上的 com.apple.quarantine 一起带过来，
  # 拷之前清源卷只清了 DMG 里那份，落到 /Applications 的这份仍旧带标记、仍旧被 Gatekeeper 拦。
  xattr -dr com.apple.quarantine "$APP_PATH" 2>/dev/null || true
  ok "已去除 com.apple.quarantine"
}

verify_install() {
  say "校验安装结果"
  local bad=0
  local installed_version installed_build
  installed_version="$(/usr/libexec/PlistBuddy -c "Print :$BUNDLE_VERSION_FIELD" \
    "$APP_PATH/Contents/Info.plist" 2>/dev/null || true)"
  installed_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \
    "$APP_PATH/Contents/Info.plist" 2>/dev/null || true)"

  if [ "$installed_version" != "$VERSION" ]; then
    warn "Info.plist 版本是 ${installed_version:-空}，期望 $VERSION"
    bad=1
  fi
  if ! codesign --verify --strict "$APP_PATH" >/dev/null 2>&1; then
    warn "codesign --verify --strict 没通过"
    bad=1
  fi
  if xattr -p com.apple.quarantine "$APP_PATH" >/dev/null 2>&1; then
    warn "仍有 com.apple.quarantine 标记"
    bad=1
  fi

  if [ "$bad" = "1" ]; then
    die "安装可能不完整（$APP_PATH 已被替换）。重装：scripts/install.sh $VERSION"
  fi
  ok "版本 ${installed_version}（${installed_build}），签名校验通过，无隔离标记"
  INSTALLED_VERSION="$installed_version"
  INSTALLED_BUILD="$installed_build"
}

launch_app() {
  if [ "$LAUNCH" != "1" ]; then
    RUNNING="未启动（--no-launch）"
    return 0
  fi
  say "启动"
  open "$APP_PATH" || die "启动失败：$APP_PATH"
  local i pid=""
  for i in $(seq 1 20); do
    pid="$(app_pids | head -1)"
    [ -n "$pid" ] && break
    sleep 0.25
  done
  if [ -z "$pid" ]; then
    warn "5 秒内没看到从 $APP_PATH 启动的进程"
    RUNNING="启动后未见进程"
    return 0
  fi
  # 从 /Applications 启动（不是 /private/var/.../AppTranslocation/...）才说明没有被隔离搬走。
  local cmd
  cmd="$(ps -ww -o args= -p "$pid")"
  ok "pid ${pid}：$cmd"
  RUNNING="已启动（pid ${pid}）"
  RUNNING_CMD="$cmd"
}

# ---------- 入口 ----------

RUNNING="未启动"
RUNNING_CMD=""

# 临时目录在预检之前建：接口请求、下载、挂载点都在里面，trap 一次清干净。
WORK="$(mktemp -d "${TMPDIR:-/tmp}/silvics-install.XXXXXX")"
pick_configured_proxy

preflight
resolve_release "$WANT_VERSION"
download
attach_dmg
quit_running
install_app
detach_mount
verify_install
launch_app

echo
say "完成"
echo "  路径：$APP_PATH"
echo "  版本：${INSTALLED_VERSION}（${INSTALLED_BUILD}）"
echo "  状态：$RUNNING"
[ -z "$RUNNING_CMD" ] || echo "  进程：$RUNNING_CMD"
