# Silvics · feat/issue-71-editor-mask-tab-history 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 00ff7b9 |
| 验收时间 | 2026-12-04 13:59 CST |
| 环境 | macOS 27 / Apple 芯片 / 默认主题苔绿浅色 / Debug 构建 / 1920x1050 与 900x620 两种窗口 |
| 数据 | 沙箱演示数据：SILVICS_SHOW=issue71-demo、SILVICS_SELFTEST=issue71-tab|issue71-history |
| 缓存版本 | 待确认 |
| 验收人 | subagent 取证 + 主 agent 复核 |

## 结论

通过 7 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 空列表项按 Tab 不再变成标题 | 第 2 行仍是正文字号 16.5 pt；第 3 行是二级空心圆；插入点紧贴空心圆；大纲无二级标题 | 通过 | `artifacts/01-tab.png` |
| 02 | 与原报障截图对照 | 原现象消失：上一行不再放大、不再多出第二个短划线 | 通过 | `artifacts/01b-symptom.png` |
| 03 | 分隔符渲染成通栏细线 | ---/***/___/- - - 都画成列宽细线；「甲标题」+「---」仍是二级标题不画线；围栏里的 --- 留在代码块 | 通过 | `artifacts/02-separator.png` |
| 04 | 正文列两侧蒙板 | 正文列（561 pt）两侧各出现一块蒙板；正文列本身底色不变；差异只落在两侧留白 | 通过 | `artifacts/03-veil.png` |
| 05 | 蒙板的两种窗口宽度 | 窄窗不留窄灰边；宽窗两侧都有蒙板 | 通过 | `artifacts/03b-veil-states.png` |
| 06 | 笔记返回 / 前进 | 后退回上一页；后退后前进可用；前进回原页；返回时长文滚动位置还原（1200 → 1200） | 通过 | `artifacts/04-history.png` |
| 07 | 侧边栏藏了之后能叫回来 | 点击后模块栏回到屏幕（窄窗为 46 pt 图标栏），再点才在图标栏 / 展开之间切换 | 通过 | `artifacts/05-nav.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 深色外观的蒙板 | 只由单测断言 Theme.sideVeil 两档 alpha 解析不同，未出深色截图；本轮按项目约定只出默认主题。 |
| 宽表格被截断 | 已拆到 #78 单独排，不在本轮范围。 |
| 触控板手势 / 跨模块回退 / 历史持久化 | v1 明确不做：手势未接，历史只在内存里（重启清空），回退不切模块。 |

## 复现命令

```bash
SANDBOX=/tmp/silvics-sandbox-tab; open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=$SANDBOX/silvics.sqlite --env SILVICS_VAULT=$SANDBOX/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=issue71-demo --env SILVICS_SELECT=空列表 --env SILVICS_SELFTEST=issue71-tab --env SILVICS_CAPTURE=/tmp/agents/shots2/tab.png
SANDBOX=/tmp/silvics-sandbox-hist; open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=$SANDBOX/silvics.sqlite --env SILVICS_VAULT=$SANDBOX/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SELFTEST=issue71-history --env SILVICS_CAPTURE=/tmp/agents/shots2/history.png
SANDBOX=/tmp/silvics-sandbox-veil; open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=$SANDBOX/silvics.sqlite --env SILVICS_VAULT=$SANDBOX/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=issue71-demo --env SILVICS_SELECT=分隔线 --env SILVICS_CAPTURE=/tmp/agents/shots2/veil-on.png
SANDBOX=/tmp/silvics-sandbox-nav; open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=$SANDBOX/silvics.sqlite --env SILVICS_VAULT=$SANDBOX/vault --env SILVICS_NO_SYNC=1 --env SILVICS_NAV_HIDDEN=1 --env SILVICS_SELFTEST=nav-toggle --env SILVICS_CAPTURE=/tmp/agents/shots2/nav.png
```

## 证据图

### 01 空列表项按 Tab 不再变成标题

<img src="artifacts/01-tab.png" alt="01-空列表项按-Tab-不再变成标题" width="720">

[原图](artifacts/01-tab.png) · 通过 · 判据 第 2 行仍是正文字号 16.5 pt；第 3 行是二级空心圆；插入点紧贴空心圆；大纲无二级标题

同一份正文、同一次 drill。左：插入点停在空列表项末尾。右：按一次 Tab 后末行缩进成二级空列表项，上一行字号不变。

### 02 与原报障截图对照

<img src="artifacts/01b-symptom.png" alt="02-与原报障截图对照" width="640">

[原图](artifacts/01b-symptom.png) · 通过 · 判据 原现象消失：上一行不再放大、不再多出第二个短划线

上：用户提供的附件（471x115 局部）。下：改后同一段正文的整列截图。

### 03 分隔符渲染成通栏细线

<img src="artifacts/02-separator.png" alt="03-分隔符渲染成通栏细线" width="720">

[原图](artifacts/02-separator.png) · 通过 · 判据 ---/***/___/- - - 都画成列宽细线；「甲标题」+「---」仍是二级标题不画线；围栏里的 --- 留在代码块

同一篇笔记里六种写法加两个负例。细线用 Theme.divider（浅色 black 14%），行高 16 pt，上下段距各 10 pt。

### 04 正文列两侧蒙板

<img src="artifacts/03-veil.png" alt="04-正文列两侧蒙板" width="720">

[原图](artifacts/03-veil.png) · 通过 · 差异 589875 px (29.260%) 区块 2 · 判据 正文列（561 pt）两侧各出现一块蒙板；正文列本身底色不变；差异只落在两侧留白

同一份二进制、同一条命令，只用 SILVICS_NO_SIDE_VEIL=1 关掉蒙板做对照。逐列比对差异只落在两侧留白。颜色 Theme.sideVeil：浅色 black 6%、深色 white 7%。

### 05 蒙板的两种窗口宽度

<img src="artifacts/03b-veil-states.png" alt="05-蒙板的两种窗口宽度" width="720">

[原图](artifacts/03b-veil-states.png) · 通过 · 判据 窄窗不留窄灰边；宽窗两侧都有蒙板

判据是「留白是否明显宽于基础 28 pt」：窄窗只剩基础留白，不画。

### 06 笔记返回 / 前进

<img src="artifacts/04-history.png" alt="06-笔记返回-前进" width="640">

[原图](artifacts/04-history.png) · 通过 · 判据 后退回上一页；后退后前进可用；前进回原页；返回时长文滚动位置还原（1200 → 1200）

drill 打印：A→B→C 后 canGoBack=true；goBack 回 B（canGoForward=true）；再 goBack 回 A（canGoBack=false）；goForward 回 B。滚动恢复按 ±80 判定通过。

### 07 侧边栏藏了之后能叫回来

<img src="artifacts/05-nav.png" alt="07-侧边栏藏了之后能叫回来" width="720">

[原图](artifacts/05-nav.png) · 通过 · 判据 点击后模块栏回到屏幕（窄窗为 46 pt 图标栏），再点才在图标栏 / 展开之间切换

SILVICS_NAV_HIDDEN=1 复现整栏不可见。第一次点击只负责把栏叫回来，不动用户原来的图标态；窄窗同时收成图标栏，避免 140 pt 放不下又被系统折一次。

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-tab.png` | 同一份正文、同一次 drill。左：插入点停在空列表项末尾。右：按一次 Tab 后末行缩进成二级空列表项，上一行字号不变。 | — |
| `artifacts/01b-symptom.png` | 上：用户提供的附件（471x115 局部）。下：改后同一段正文的整列截图。 | — |
| `artifacts/02-separator.png` | 同一篇笔记里六种写法加两个负例。细线用 Theme.divider（浅色 black 14%），行高 16 pt，上下段距各 10 pt。 | — |
| `artifacts/03-veil.png` | 同一份二进制、同一条命令，只用 SILVICS_NO_SIDE_VEIL=1 关掉蒙板做对照。逐列比对差异只落在两侧留白。颜色 Theme.sideVeil：浅色 black 6%、深色 white 7%。 | 差异 589875 px (29.260%) 区块 2 |
| `artifacts/03b-veil-states.png` | 判据是「留白是否明显宽于基础 28 pt」：窄窗只剩基础留白，不画。 | — |
| `artifacts/04-history.png` | drill 打印：A→B→C 后 canGoBack=true；goBack 回 B（canGoForward=true）；再 goBack 回 A（canGoBack=false）；goForward 回 B。滚动恢复按 ±80 判定通过。 | — |
| `artifacts/05-nav.png` | SILVICS_NAV_HIDDEN=1 复现整栏不可见。第一次点击只负责把栏叫回来，不动用户原来的图标态；窄窗同时收成图标栏，避免 140 pt 放不下又被系统折一次。 | — |
