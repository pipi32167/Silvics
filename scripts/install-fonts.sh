#!/bin/bash
#
# 字体安装：检查「霞鹜文楷 / 汉仪空山楷」装没装，按需下载安装霞鹜文楷，或导入用户自己有的字体文件。
#
# 用法：
#   scripts/install-fonts.sh                              # 检查（与 --check 相同）
#   scripts/install-fonts.sh --check --json               # 检查，输出 JSON（给机器与 agent 用）
#   scripts/install-fonts.sh --wenkai                     # 下载并安装霞鹜文楷
#   scripts/install-fonts.sh --from ~/下载/HYKongShanKai.ttf
#   scripts/install-fonts.sh --check --dest /tmp/fonts     # 换安装目录（取证与测试用）
#
# 退出码：0 成功（检查模式下 = 两个字体族都已安装）；1 还缺字体或操作失败；2 用法错误。
#
# 纪律：
# - 只往用户目录装，默认 ~/Library/Fonts。不调 sudo，不写 /Library、/System。
# - 下载与安装是同一份实现：App 里点「下载并安装」也是跑这个脚本，不在 Swift 里再写一遍。
# - 代理只沿用环境里的 HTTPS_PROXY / ALL_PROXY，脚本不写死代理地址。
# - 汉仪空山楷是专有字体（个人非商用免费但需在汉仪字库注册，商用需购买授权）：
#   本脚本不下载、不附带，只支持 --from 导入用户自己合法取得的文件。
#
# 兼容 macOS 自带的 bash 3.2：不用关联数组，不用 bash 4 的变量替换。

set -euo pipefail

# 系统工具的绝对路径：调用方（App）只保证 /bin 与 /usr/bin 存在，PATH 里可能有 Xcode 的同名工具。
CURL=/usr/bin/curl
OD=/usr/bin/od
STAT=/usr/bin/stat
GREP=/usr/bin/grep
TR=/usr/bin/tr
SED=/usr/bin/sed
FIND=/usr/bin/find
MKDIR=/bin/mkdir
CP=/bin/cp
RM=/bin/rm
CMP=/usr/bin/cmp
AWK=/usr/bin/awk
DD=/bin/dd
ICONV=/usr/bin/iconv
MKTEMP=/usr/bin/mktemp
BASENAME=/usr/bin/basename
DIRNAME=/usr/bin/dirname

# 霞鹜文楷官方 release。版本号写死在这里；换版本要重新核对 URL 能下到、体积与字体名仍然对得上。
WENKAI_VERSION="v1.530"
WENKAI_URL="https://github.com/lxgw/LxgwWenKai/releases/download/${WENKAI_VERSION}/LXGWWenKai-Regular.ttf"
WENKAI_FILE="LXGWWenKai-Regular.ttf"

# 体积门槛：霞鹜文楷 Regular 约 25 MB；5 MB 以下只可能是错误页或半截文件。
MIN_FONT_BYTES=5242880

ACTION="check"
DEST=""
JSON=0
FROM_FILE=""
DOWNLOAD_URL="$WENKAI_URL"
ACTION_OK=0
MESSAGE=""

usage() {
    cat <<'EOF'
用法：scripts/install-fonts.sh [--check | --wenkai | --from <字体文件>] [--dest <目录>] [--json]

  --check              检查两个字体族装没装（默认动作）
  --wenkai             下载并安装霞鹜文楷 Regular
  --from <文件>        安装用户自己有的 .ttf / .otf / .ttc
  --dest <目录>        安装目录，默认 ~/Library/Fonts
  --json               输出 JSON（进度与错误改走 stderr）
  --url <地址>         覆盖下载地址，离线测试用

退出码：0 成功（检查模式 = 两个字体族都已安装）；1 还缺字体或操作失败；2 用法错误。
EOF
}

die_usage() {
    printf '错误：%s\n' "$1" >&2
    exit 2
}

# 人读的进度：--json 模式改走 stderr，stdout 只留 JSON。
log() {
    if [ "$JSON" = "1" ]; then
        printf '%s\n' "$*" >&2
    else
        printf '%s\n' "$*"
    fi
}

while [ $# -gt 0 ]; do
    case "${1:-}" in
        --check)
            ACTION="check"
            shift
            continue
            ;;
        --wenkai)
            ACTION="wenkai"
            shift
            continue
            ;;
        --from)
            [ $# -ge 2 ] || die_usage "--from 后面要跟字体文件路径"
            ACTION="from"
            FROM_FILE="$2"
            shift 2
            continue
            ;;
        --dest)
            [ $# -ge 2 ] || die_usage "--dest 后面要跟目录"
            DEST="$2"
            shift 2
            continue
            ;;
        --url)
            [ $# -ge 2 ] || die_usage "--url 后面要跟下载地址（覆盖官方地址，离线测试用）"
            DOWNLOAD_URL="$2"
            shift 2
            continue
            ;;
        --json)
            JSON=1
            shift
            continue
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die_usage "不认识的参数：$1"
            ;;
    esac
done

if [ -z "$DEST" ]; then
    [ -n "${HOME:-}" ] || die_usage "HOME 是空的：请用 --dest 指定安装目录"
    DEST="$HOME/Library/Fonts"
fi

# 词法检查：绝对路径直接拒掉系统目录，连 mkdir 都不试。
case "$DEST" in
    /Library|/Library/*|/System|/System/*)
        printf '错误：不往 %s 里装字体。系统目录需要管理员权限，且会影响整台机器；默认装到 ~/Library/Fonts，或用 --dest 指定其它目录。\n' "$DEST" >&2
        exit 2
        ;;
esac

# 临时目录：下载先落这里，校验通过才写进安装目录。
WORK=$("$MKTEMP" -d "${TMPDIR:-/tmp}/silvics-fonts.XXXXXX")
cleanup() { "$RM" -rf "$WORK"; }
trap cleanup EXIT INT TERM

json_escape() {
    printf '%s' "$1" | "$SED" -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

# 文件头四字节：0x00010000（TrueType）、OTTO（CFF/OpenType）、ttcf（字体集合）。
font_magic_ok() {
    local file=$1 head
    head=$("$OD" -An -tx1 -N 4 "$file" 2>/dev/null | "$TR" -d ' \n' || true)
    case "$head" in
        00010000|4f54544f|74746366) return 0 ;;
        *) return 1 ;;
    esac
}

# 大端整数（十进制字节 → 值）。macOS 的 awk 读二进制只能吃 `od` 的字节列表。
# 表目录与 name 表各用一次 `od` 整块取出来交给 awk，避免逐字段起进程（26 MB 的字体 tr 一遍要 2.5 s）。
TTC_MAGIC=$((0x74746366))

# name 表在文件里的位置，输出「偏移 长度」。找不到输出空。
#
# 按 sfnt 的偏移表逐条读表目录（tag 必须正好是 name）。字体集合（ttcf）取第一个 face。
# 读 4096 字节足够覆盖 256 张表的目录；真正的字体表目录只有十几条。
font_name_table() {
    local file=$1
    "$OD" -An -tu1 -N 4096 "$file" 2>/dev/null | TTC_MAGIC="$TTC_MAGIC" "$AWK" '
        { for (i = 1; i <= NF; i++) b[++n] = $i }
        END {
            if (n < 12) exit 1
            magic = b[1] * 16777216 + b[2] * 65536 + b[3] * 256 + b[4]
            sfnt = 0
            if (magic == ENVIRON["TTC_MAGIC"]) {
                if (n < 16) exit 1
                sfnt = b[13] * 16777216 + b[14] * 65536 + b[15] * 256 + b[16]
            }
            num = b[sfnt + 5] * 256 + b[sfnt + 6]
            if (num < 1 || num > 256) exit 1
            for (i = 0; i < num; i++) {
                o = sfnt + 12 + 16 * i
                if (o + 16 > n) exit 1
                tag = sprintf("%c%c%c%c", b[o + 1], b[o + 2], b[o + 3], b[o + 4])
                if (tag == "name") {
                    off = b[o + 9] * 16777216 + b[o + 10] * 65536 + b[o + 11] * 256 + b[o + 12]
                    len = b[o + 13] * 16777216 + b[o + 14] * 65536 + b[o + 15] * 256 + b[o + 16]
                    print off, len
                    exit 0
                }
            }
            exit 1
        }'
}

# 从 name 表里读出需要的几个名字，输出「nameID<TAB>值」。
#
# 只收 nameID 1（family）、2（subfamily / 字重）、4（全名）、6（PostScript）、16（排版族名）。
# 每个 nameID 只取一条：族名优先 ASCII 写法（拉丁名），其余优先 Windows Unicode 记录。
# 平台 3 是 UTF-16BE，平台 1 是 Mac Roman：中文族名（简体 / 繁体）都能正确解码，不用猜。
# 这一步是字体识别的唯一实现：脚本报出的 family / 字重 / PostScript 名就是 App 用的那一份。
font_name_records() {
    local file=$1 pair name_off name_len name_id platform encoding length start value
    pair=$(font_name_table "$file") || return 1
    [ -n "$pair" ] || return 1
    name_off=${pair%% *}
    name_len=${pair##* }
    [ "${name_len:-0}" -gt 0 ] || return 1
    "$OD" -An -tu1 -j "$name_off" -N "$name_len" "$file" 2>/dev/null | "$AWK" '
        function score(id, platform, start, len,    k, ascii, base) {
            base = (platform == 3) ? 3 : ((platform == 1) ? 2 : 1)
            if (id == 1 || id == 16) {
                ascii = 1
                for (k = 0; k < len; k++) if (b[start + k] > 127) { ascii = 0; break }
                if (ascii) base += 10
            }
            return base
        }
        { for (i = 1; i <= NF; i++) b[++n] = $i }
        END {
            if (n < 6) exit 1
            count = b[3] * 256 + b[4]
            stringOffset = b[5] * 256 + b[6]
            for (j = 0; j < count; j++) {
                r = 6 + 12 * j
                if (r + 12 > n) break
                platform = b[r + 1] * 256 + b[r + 2]
                nameID = b[r + 7] * 256 + b[r + 8]
                len = b[r + 9] * 256 + b[r + 10]
                off = b[r + 11] * 256 + b[r + 12]
                if (len <= 0) continue
                if (nameID != 1 && nameID != 2 && nameID != 4 && nameID != 6 && nameID != 16) continue
                start = stringOffset + off
                if (start + len > n) continue
                s = score(nameID, platform, start, len)
                if (s > best[nameID]) {
                    best[nameID] = s
                    keepPlatform[nameID] = platform
                    keepEncoding[nameID] = b[r + 3] * 256 + b[r + 4]
                    keepLength[nameID] = len
                    keepStart[nameID] = start
                }
            }
            split("1 2 4 6 16", ids, " ")
            for (k = 1; k <= 5; k++) {
                id = ids[k]
                if (best[id] > 0)
                    printf "%d\t%d\t%d\t%d\t%d\n", id, keepPlatform[id], keepEncoding[id], keepLength[id], keepStart[id]
            }
        }' | while IFS=$'\t' read -r name_id platform encoding length start; do
            case "${platform}:${encoding}" in
                3:0|3:1|3:10)
                    value=$("$DD" if="$file" bs=1 skip=$((name_off + start)) count="$length" 2>/dev/null \
                        | "$ICONV" -f UTF-16BE -t UTF-8 2>/dev/null || true)
                    ;;
                1:*)
                    value=$("$DD" if="$file" bs=1 skip=$((name_off + start)) count="$length" 2>/dev/null \
                        | "$ICONV" -f MACINTOSH -t UTF-8 2>/dev/null || true)
                    ;;
                *)
                    value=""
                    ;;
            esac
            value=$(printf '%s' "$value" | "$TR" -d '\r\n' || true)
            [ -n "$value" ] && printf '%s\t%s\n' "$name_id" "$value"
        done
    return 0
}

# 字体目录里所有候选字体文件（用户字体目录 + 安装目录）。
#
# 不扫 /System/Library/Fonts：那是只读系统卷，第三方字体进不去；扫它还要读几百 MB。
font_candidate_files() {
    local dir
    for dir in "$DEST" "${HOME:-}/Library/Fonts" "/Library/Fonts"; do
        [ -d "$dir" ] || continue
        "$FIND" "$dir" -maxdepth 1 -type f \
            \( -iname '*.ttf' -o -iname '*.otf' -o -iname '*.ttc' \) \
            -print0 2>/dev/null
    done
}

# 一个文件是不是某一族：family 命中，或 PostScript 名带这族的标记。
# 只描述「怎么算命中」；真实族名与字重从文件里读，不写死某个 PostScript 名。
family_match() {
    local family=$1 face_name=$2 postscript=$3
    case "$family" in
        wenKai)
            case "$face_name" in
                *"LXGW WenKai"*|*"霞鹜文楷"*|*"霞鶩文楷"*) return 0 ;;
            esac
            case "$postscript" in
                LXGWWenKai*) return 0 ;;
            esac
            ;;
        kongshanKai)
            case "$face_name" in
                *"汉仪空山楷"*|*"漢儀空山楷"*) return 0 ;;
            esac
            case "$postscript" in
                *KongShanKai*|*KONGSHANKAI*) return 0 ;;
            esac
            ;;
    esac
    return 1
}

# 读一个字体文件的四个关键名字，写进全局：
# FONT_FAMILY（族名，优先排版族名 16，其次拉丁写法）、FONT_WEIGHT（字重 2）、
# FONT_POSTSCRIPT（PostScript 6）、FONT_FULL_NAME（全名 4）。
FONT_FAMILY=""
FONT_TYPOGRAPHIC=""
FONT_WEIGHT=""
FONT_POSTSCRIPT=""
FONT_FULL_NAME=""
read_font_names() {
    local file=$1 records name_id value family_first="" family_latin=""
    FONT_FAMILY=""
    FONT_TYPOGRAPHIC=""
    FONT_WEIGHT=""
    FONT_POSTSCRIPT=""
    FONT_FULL_NAME=""
    records=$(font_name_records "$file") || return 1
    while IFS=$'\t' read -r name_id value; do
        case "$name_id" in
            1)
                [ -n "$family_first" ] || family_first=$value
                if [ -z "$family_latin" ]; then
                    case "$value" in
                        *[!\ -~]*) ;;
                        *) family_latin=$value ;;
                    esac
                fi
                ;;
            2) [ -n "$FONT_WEIGHT" ] || FONT_WEIGHT=$value ;;
            4) [ -n "$FONT_FULL_NAME" ] || FONT_FULL_NAME=$value ;;
            6) [ -n "$FONT_POSTSCRIPT" ] || FONT_POSTSCRIPT=$value ;;
            16) [ -n "$FONT_TYPOGRAPHIC" ] || FONT_TYPOGRAPHIC=$value ;;
        esac
    done <<< "$records"
    if [ -n "$FONT_TYPOGRAPHIC" ]; then
        FONT_FAMILY=$FONT_TYPOGRAPHIC
    elif [ -n "$family_latin" ]; then
        FONT_FAMILY=$family_latin
    else
        FONT_FAMILY=$family_first
    fi
    return 0
}

# 一个文件是不是某一族（family 命中，或 PostScript 名带这族标记）。
font_matches_family() {
    local file=$1 family=$2
    read_font_names "$file" || return 1
    family_match "$family" "${FONT_TYPOGRAPHIC:-$FONT_FAMILY}" "$FONT_POSTSCRIPT" \
        || family_match "$family" "$FONT_FAMILY" "$FONT_POSTSCRIPT"
}

# 从多行匹配里挑代表：优先 Regular / 常规一档，没有就取第一行。
pick_font_match() {
    local matches=$1 line chosen=""
    while IFS=$'\t' read -r path fam sub ps; do
        [ -n "${path:-}" ] || continue
        [ -n "$chosen" ] || chosen="$path"$'\t'"$fam"$'\t'"$sub"$'\t'"$ps"
        case "$sub" in
            Regular|regular|Normal|Book|常规|標準|标准)
                printf '%s' "$path"$'\t'"$fam"$'\t'"$sub"$'\t'"$ps"
                return 0
                ;;
        esac
    done <<< "$matches"
    [ -n "$chosen" ] && printf '%s' "$chosen"
    return 0
}

# 一行匹配里的字重清单（去重，一行一个）。
#
# 分隔符用换行而不是「、」：IFS 里放多字节分隔符时，C locale 下 bash 会按字节切，
# 一个「、」会切出两个空项（该机取证环境 `env -i` 就是这种）。
match_weights() {
    local matches=$1 seen="" line sub out=""
    while IFS=$'\t' read -r path fam sub ps; do
        [ -n "${sub:-}" ] || continue
        case "|$seen|" in
            *"|$sub|"*) continue ;;
        esac
        seen="$seen|$sub"
        if [ -n "$out" ]; then out="${out}
${sub}"; else out="$sub"; fi
    done <<< "$matches"
    printf '%s' "$out"
}

# 人读的字重清单：「Regular、Light」。
join_weights() {
    local joined=$1 line out=""
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        if [ -n "$out" ]; then out="${out}、${line}"; else out="$line"; fi
    done <<< "$joined"
    printf '%s' "$out"
}

# 清空并重算两族状态。装之前与装之后各算一次。检测结论只来自这里，不缓存。
WENKAI_INSTALLED=0
WENKAI_PATH=""
WENKAI_FAMILY=""
WENKAI_WEIGHT=""
WENKAI_WEIGHTS=""
WENKAI_POSTSCRIPT=""
KONGSHAN_INSTALLED=0
KONGSHAN_PATH=""
KONGSHAN_FAMILY=""
KONGSHAN_WEIGHT=""
KONGSHAN_WEIGHTS=""
KONGSHAN_POSTSCRIPT=""

apply_family_match() {
    local family=$1 matches=$2 line
    line=$(pick_font_match "$matches")
    [ -n "$line" ] || return 0
    local path fam sub ps
    IFS=$'\t' read -r path fam sub ps <<< "$line"
    case "$family" in
        wenKai)
            WENKAI_INSTALLED=1
            WENKAI_PATH="$path"
            WENKAI_FAMILY="$fam"
            WENKAI_WEIGHT="$sub"
            WENKAI_WEIGHTS=$(match_weights "$matches")
            WENKAI_POSTSCRIPT="$ps"
            ;;
        kongshanKai)
            KONGSHAN_INSTALLED=1
            KONGSHAN_PATH="$path"
            KONGSHAN_FAMILY="$fam"
            KONGSHAN_WEIGHT="$sub"
            KONGSHAN_WEIGHTS=$(match_weights "$matches")
            KONGSHAN_POSTSCRIPT="$ps"
            ;;
    esac
}

scan_families() {
    local file wenkai_matches="" kongshan_matches=""

    WENKAI_INSTALLED=0
    WENKAI_PATH=""
    WENKAI_FAMILY=""
    WENKAI_WEIGHT=""
    WENKAI_WEIGHTS=""
    WENKAI_POSTSCRIPT=""
    KONGSHAN_INSTALLED=0
    KONGSHAN_PATH=""
    KONGSHAN_FAMILY=""
    KONGSHAN_WEIGHT=""
    KONGSHAN_WEIGHTS=""
    KONGSHAN_POSTSCRIPT=""

    while IFS= read -r -d '' file; do
        read_font_names "$file" || continue
        if family_match wenKai "${FONT_TYPOGRAPHIC:-$FONT_FAMILY}" "$FONT_POSTSCRIPT" \
            || family_match wenKai "$FONT_FAMILY" "$FONT_POSTSCRIPT"; then
            wenkai_matches="${wenkai_matches}${file}	${FONT_FAMILY}	${FONT_WEIGHT}	${FONT_POSTSCRIPT}
"
        fi
        if family_match kongshanKai "${FONT_TYPOGRAPHIC:-$FONT_FAMILY}" "$FONT_POSTSCRIPT" \
            || family_match kongshanKai "$FONT_FAMILY" "$FONT_POSTSCRIPT"; then
            kongshan_matches="${kongshan_matches}${file}	${FONT_FAMILY}	${FONT_WEIGHT}	${FONT_POSTSCRIPT}
"
        fi
    done < <(font_candidate_files)

    apply_family_match wenKai "$wenkai_matches"
    apply_family_match kongshanKai "$kongshan_matches"
}

json_optional() {
    if [ -n "$1" ]; then
        printf '"%s"' "$(json_escape "$1")"
    else
        printf 'null'
    fi
}

json_bool() {
    if [ "$1" = "1" ]; then printf 'true'; else printf 'false'; fi
}

# 字重清单（一行一个）→ ["Regular","Light"]。
json_weights() {
    local joined=$1 item out=""
    while IFS= read -r item; do
        [ -n "$item" ] || continue
        [ -n "$out" ] && out="$out,"
        out="${out}\"$(json_escape "$item")\""
    done <<< "$joined"
    printf '[%s]' "$out"
}

print_json() {
    local ok=$1
    local action=$2
    local message=$3
    local all=0
    [ "$WENKAI_INSTALLED" = "1" ] && [ "$KONGSHAN_INSTALLED" = "1" ] && all=1
    printf '{"ok":%s,"action":"%s","dest":"%s","version":"%s","allInstalled":%s,"families":[' \
        "$(json_bool "$ok")" "$(json_escape "$action")" "$(json_escape "$DEST")" "$WENKAI_VERSION" "$(json_bool "$all")"
    printf '{"id":"wenKai","title":"霞鹜文楷","installed":%s,"family":%s,"postscript":%s,"weight":%s,"weights":%s,"path":%s}' \
        "$(json_bool "$WENKAI_INSTALLED")" \
        "$(json_optional "$WENKAI_FAMILY")" \
        "$(json_optional "$WENKAI_POSTSCRIPT")" \
        "$(json_optional "$WENKAI_WEIGHT")" \
        "$(json_weights "$WENKAI_WEIGHTS")" \
        "$(json_optional "$WENKAI_PATH")"
    printf ','
    printf '{"id":"kongshanKai","title":"汉仪空山楷","installed":%s,"family":%s,"postscript":%s,"weight":%s,"weights":%s,"path":%s}' \
        "$(json_bool "$KONGSHAN_INSTALLED")" \
        "$(json_optional "$KONGSHAN_FAMILY")" \
        "$(json_optional "$KONGSHAN_POSTSCRIPT")" \
        "$(json_optional "$KONGSHAN_WEIGHT")" \
        "$(json_weights "$KONGSHAN_WEIGHTS")" \
        "$(json_optional "$KONGSHAN_PATH")"
    printf '],"message":%s}\n' "$(json_optional "$message")"
}

print_report() {
    local missing=0
    local line

    if [ "$JSON" = "1" ]; then
        print_json "$ACTION_OK" "$ACTION" "$MESSAGE"
        return 0
    fi

    printf '字体检查（安装目录：%s）\n' "$DEST"
    if [ "$WENKAI_INSTALLED" = "1" ]; then
        printf '  霞鹜文楷   已安装   family=%s  字重=%s  PostScript=%s\n' "$WENKAI_FAMILY" "$(join_weights "$WENKAI_WEIGHTS")" "$WENKAI_POSTSCRIPT"
        printf '              文件：%s\n' "$WENKAI_PATH"
    else
        printf '  霞鹜文楷   未安装   开源（OFL），本脚本可自动下载 %s\n' "$WENKAI_VERSION"
        missing=$((missing + 1))
    fi
    if [ "$KONGSHAN_INSTALLED" = "1" ]; then
        printf '  汉仪空山楷 已安装   family=%s  字重=%s  PostScript=%s\n' "$KONGSHAN_FAMILY" "$(join_weights "$KONGSHAN_WEIGHTS")" "$KONGSHAN_POSTSCRIPT"
        printf '              文件：%s\n' "$KONGSHAN_PATH"
    else
        printf '  汉仪空山楷 未安装   专有字体，需在汉仪字库获取后用 --from 导入\n'
        missing=$((missing + 1))
    fi
    if [ -n "$MESSAGE" ]; then
        printf '%s\n' "$MESSAGE"
    fi
    if [ "$missing" = "0" ]; then
        printf '结论：两个字体族都已安装。\n'
    else
        printf '结论：还缺 %s 个字体族。\n' "$missing"
    fi
}

# 失败出口：--json 模式也要输出一份合法 JSON，调用方才能拿到失败原因。
fail() {
    MESSAGE=$1
    ACTION_OK=0
    printf '错误：%s\n' "$MESSAGE" >&2
    scan_families || true
    print_report
    if [ "$ACTION" = "check" ]; then
        exit 1
    fi
    exit 1
}

# 安装目录落盘前的第二道检查：真实路径也不能落在系统目录里（防止 --dest 是软链）。
ensure_dest() {
    local real
    "$MKDIR" -p "$DEST" || fail "建不了安装目录：$DEST"
    real=$(cd "$DEST" && pwd -P)
    case "$real" in
        /Library|/Library/*|/System|/System/*)
            fail "解析后的安装目录是 ${real}，属于系统目录，不往里装。"
            ;;
    esac
}

# 下载器：支持 http(s) 与 file://（file:// 给离线测试用，不联网）。
# 结果写进全局 DOWNLOAD_STATUS：200 / 206 之外都算失败，"curl_exit" 表示进程本身失败。
# 用全局而不是命令替换：fail 里的 exit 在 $( ) 子 shell 里只退子 shell，父脚本会丢消息。
DOWNLOAD_STATUS=""
download_to() {
    local target=$1 url=$2
    DOWNLOAD_STATUS=""
    case "$url" in
        file://*)
            "$CP" "${url#file://}" "$target" || fail "复制 $url 失败（file:// 源文件读不到）。"
            DOWNLOAD_STATUS="200"
            return 0
            ;;
    esac
    # curl 自己会读 HTTPS_PROXY / ALL_PROXY / NO_PROXY，这里不传代理参数。
    if ! DOWNLOAD_STATUS=$("$CURL" -sSL --retry 2 --max-time 600 -o "$target" -w '%{http_code}' "$url" 2>"$WORK/curl.err"); then
        DOWNLOAD_STATUS="curl_exit"
    fi
    return 0
}

# 霞鹜文楷的下载件校验：字体结构、字体名、体积。任一条不过就不写进安装目录。
# 合格时把体积写进全局 VERIFIED_SIZE。
VERIFIED_SIZE=0
verify_wenkai_file() {
    local file=$1 size
    size=$("$STAT" -f%z "$file" 2>/dev/null || echo 0)
    VERIFIED_SIZE=0
    if [ "$size" -lt "$MIN_FONT_BYTES" ]; then
        fail "下载到的文件只有 ${size} 字节（门槛 ${MIN_FONT_BYTES}），不像是霞鹜文楷。检查网络或代理后重试。"
    fi
    font_magic_ok "$file" || fail "下载到的文件不是 TTF/OTF/TTC（文件头不对）。检查网络或代理后重试。"
    font_matches_family "$file" wenKai || fail "下载到的文件里没有霞鹜文楷的字体名（LXGW WenKai / LXGWWenKai），不是霞鹜文楷。检查网络或代理后重试。"
    VERIFIED_SIZE=$size
}

install_wenkai() {
    local target temp curl_hint

    if [ "$WENKAI_INSTALLED" = "1" ]; then
        ACTION_OK=1
        MESSAGE="霞鹜文楷已经装好了：${WENKAI_PATH}（跳过下载）。"
        log "$MESSAGE"
        return 0
    fi

    ensure_dest

    temp="$WORK/$WENKAI_FILE"
    log "下载霞鹜文楷 ${WENKAI_VERSION}：$DOWNLOAD_URL"
    download_to "$temp" "$DOWNLOAD_URL"
    case "$DOWNLOAD_STATUS" in
        200|206) ;;
        curl_exit)
            curl_hint=$("$SED" -n '1,3p' "$WORK/curl.err" 2>/dev/null | "$TR" '\n' ' ' || true)
            fail "下载失败：curl 退出了（${curl_hint}）。检查网络或代理环境变量（HTTPS_PROXY / ALL_PROXY）。"
            ;;
        *)
            fail "下载失败：HTTP ${DOWNLOAD_STATUS}。检查网络或代理环境变量（HTTPS_PROXY / ALL_PROXY）。"
            ;;
    esac

    verify_wenkai_file "$temp"
    log "校验通过：TrueType 结构、字体名 LXGWWenKai、体积 ${VERIFIED_SIZE} 字节。"

    target="$DEST/$WENKAI_FILE"
    if [ -f "$target" ] && "$CMP" -s "$temp" "$target"; then
        MESSAGE="安装目录里已有同一个文件，跳过写入：$target"
    else
        "$CP" -f "$temp" "$target" || fail "写入失败：$target"
        MESSAGE="已安装到 $target"
    fi
    ACTION_OK=1
    log "$MESSAGE"
}

install_from() {
    local source=$1 target name existing

    [ -f "$source" ] || fail "找不到文件：$source"
    [ -r "$source" ] || fail "文件读不了：$source"
    font_magic_ok "$source" || fail "$source 不是字体文件（.ttf / .otf / .ttc 的文件头都不对）。请选字体文件，不要选压缩包或网页。"

    ensure_dest

    name=$("$BASENAME" "$source")
    target="$DEST/$name"
    if [ -f "$target" ]; then
        if "$CMP" -s "$source" "$target"; then
            ACTION_OK=1
            MESSAGE="安装目录里已有同一个文件，跳过写入：$target"
            log "$MESSAGE"
            return 0
        fi
        fail "$target 已经存在且内容不同。要换成这一份，先手动删除旧文件再重跑。"
    fi

    "$CP" -f "$source" "$target" || fail "写入失败：$target"
    ACTION_OK=1
    MESSAGE="已安装到 $target"
    log "$MESSAGE"
}

scan_families

case "$ACTION" in
    check)
        ACTION_OK=1
        if [ "$WENKAI_INSTALLED" = "1" ] && [ "$KONGSHAN_INSTALLED" = "1" ]; then
            MESSAGE="两个字体族都已安装。"
            print_report
            exit 0
        fi
        MESSAGE="还有字体族没装。霞鹜文楷可以自动下载（--wenkai）；汉仪空山楷需在汉仪字库获取后用 --from 导入。"
        print_report
        exit 1
        ;;
    wenkai)
        install_wenkai
        scan_families
        print_report
        [ "$WENKAI_INSTALLED" = "1" ] || exit 1
        exit 0
        ;;
    from)
        install_from "$FROM_FILE"
        scan_families
        if [ "$WENKAI_INSTALLED" = "0" ] && [ "$KONGSHAN_INSTALLED" = "0" ]; then
            MESSAGE="${MESSAGE}；但这个文件既不是霞鹜文楷也不是汉仪空山楷，App 里会继续显示未安装。"
        fi
        print_report
        exit 0
        ;;
    *)
        die_usage "未知动作：$ACTION"
        ;;
esac
