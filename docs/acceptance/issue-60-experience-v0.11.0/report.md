# Silvics · feat/issue-60-experience 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | c72af42 + 本地工作区改动 |
| 验收时间 | 2026-12-01 14:20 CST |
| 环境 | macOS 27.2.1 · arm64 · Xcode 27.2 · 原图 2× |
| 数据 | 独立 app、偏好、SQLite 与 vault，3 篇合成笔记，本机惰性问答服务，进程范围字体 |
| 缓存版本 | 独立 Debug 构建 |
| 验收人 | 本地验收 |

## 结论

通过 16 项，不通过 0 项，待确认 0 项，未覆盖 4 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | O1 默认右侧大纲 | 工具栏「大纲」显示标题层级，默认位置为正文右侧 | 通过 | `artifacts/01-O1-default-right.png` |
| 02 | O1 显示与隐藏 | 同一按钮可以反复显示和隐藏大纲 | 通过 | `artifacts/02-O1-toggle.png` |
| 03 | O2 长大纲与标题导航 | 滚动大纲能找到末尾标题，点击后滚动正文并保留选区和原文 | 通过 | `artifacts/03-O2-scroll-jump.png` |
| 04 | O3 左右切换与重启 | 在「外观」选左侧立即生效，重启保留方向与显示状态 | 通过 | `artifacts/04-O3-side-persistence.png` |
| 05 | O4 空大纲与实时更新 | 无标题时显示空态，编辑器输入标题后立即列出 | 通过 | `artifacts/05-O4-live-empty.png` |
| 06 | O5 设置入口细节 | 外观页提供可点击的左右侧选择 | 通过 | `artifacts/06-O5-outline-settings.png` |
| 07 | L1 外部链接与维基链接指针 | 指针保持在链接文字上，按住 ⌘ 变为手型，释放回 I 型 | 通过 | `artifacts/07-L1-cursors.png` |
| 08 | L2 普通编辑与 ⌘ 点击路由 | 普通点击落插入点，⌘ 点击交给默认浏览器或打开目标笔记 | 通过 | `artifacts/08-L2-clicks.png` |
| 09 | A1 空输入与可发送状态 | 空输入禁用发送，普通 Return 换行，焦点在正文时 ⌘↩ 无法发送 AI 草稿 | 通过 | `artifacts/09-A1-composer.png` |
| 10 | A2 ⌘↩ 发送一次 | ⌘↩ 走正常发送，加载期间再次按键仍只有一次 HTTP 请求和一组问答 | 通过 | `artifacts/10-A2-once.png` |
| 11 | A3 组字期间让路 | 输入框存在 marked text 时，⌘↩ 不发请求 | 通过 | `artifacts/11-A3-ime.png` |
| 12 | F1 字体选项、预览与未安装状态 | 外观显示两种楷体选项和预览，缺字体时提示安装并显示系统衬线 | 通过 | `artifacts/12-F1-appearance.png` |
| 13 | F2 正文、标题与 AI 面板实际字体 | 同一中文样本在编辑器与 AI 输入框使用实际选中字体，缺失时两处均回退 | 通过 | `artifacts/13-F2-rendered.png` |
| 14 | F3 字体预览深浅色 | 同一字体的设置预览与选项在深浅色下可读 | 通过 | `artifacts/14-F3-font-theme.png` |
| 15 | V1 编辑器深浅色 | 同一篇笔记和 AI 会话在两种主题中展示左侧大纲和链接 | 通过 | `artifacts/15-V1-main-theme.png` |
| 16 | V2 宽窗口与窄窗口 | 同一篇笔记在窄窗口保留大纲按钮、标题列表和正文滚动 | 通过 | `artifacts/16-V2-native-width.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 首次 Debug XCTest | 验收进程与运行中的 Silvics 隔离 | 首次使用默认 bundle ID 时，Xcode 报现有撤销测试运行器提前退出，同时观察到本机 Silvics PID 变化，因果未确认。随后给测试宿主设独立 bundle ID 和临时状态，903 项通过。 | 已修复 | `test-debug.log` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 桌面默认浏览器实际窗口 | 独立应用验证 NSWorkspace 收到正确 URL 并查询系统默认处理器。拦截打开调用以避免影响用户浏览器会话。 |
| 真实硬件修饰键及系统拼音候选窗 | 隔离窗口注入 AppKit 按键与 marked text，读取实际 NSCursor 和请求次数。没有接管实际鼠标与输入源。 |
| 其他 macOS 版本、剪藏和日记专用截图 | 本机为 macOS 27.2.1。截图用笔记复验共享编辑器，其他视图由 Debug 回归套件覆盖。 |
| 设计稿与浏览器断点、导出、弱网 | 此问题为原生编辑器、设置和本机发送快捷键，未提供设计稿，未改动导出或网络重试。 |

## 复现命令

```bash
bash /tmp/reports/silvics-60-experience/fixtures/run-tests.sh # 独立 Debug 宿主与 XCTest 清理
python3 /tmp/reports/silvics-60-experience/fixtures/provider.py 39180 /tmp/reports/silvics-60-experience/ai-requests-repro.jsonl
bash /tmp/reports/silvics-60-experience/fixtures/launch.sh main SILVICS_SHOW=ai # 独立 SQLite、vault、偏好、密钥存储与 AppKit 探针
python3 /tmp/reports/silvics-60-experience/fixtures/rpc.py main '{"action":"cursor","text":"外部采样记录","cmd":true}'
bash /tmp/reports/silvics-60-experience/fixtures/make-report.sh
```

## 证据图

### 01 O1 默认右侧大纲

<img src="artifacts/01-O1-default-right.png" alt="01-O1-默认右侧大纲" width="720">

[原图](artifacts/01-O1-default-right.png) · 通过 · 判据 工具栏「大纲」显示标题层级，默认位置为正文右侧

同一篇 2,512 字合成笔记。基准为 c72af42，开启后显示 Setext 标题和缩进层级。

### 02 O1 显示与隐藏

<img src="artifacts/02-O1-toggle.png" alt="02-O1-显示与隐藏" width="720">

[原图](artifacts/02-O1-toggle.png) · 通过 · 判据 同一按钮可以反复显示和隐藏大纲

同一应用实例，使用真实「大纲」控件。

### 03 O2 长大纲与标题导航

<img src="artifacts/03-O2-scroll-jump.png" alt="03-O2-长大纲与标题导航" width="720">

[原图](artifacts/03-O2-scroll-jump.png) · 通过 · 判据 滚动大纲能找到末尾标题，点击后滚动正文并保留选区和原文

outline-jump.log 记录正文滚动 0 → 6462.5 pt，选区 {2512, 0} 和 vault 文件 SHA-256 一致。

### 04 O3 左右切换与重启

<img src="artifacts/04-O3-side-persistence.png" alt="04-O3-左右切换与重启" width="720">

[原图](artifacts/04-O3-side-persistence.png) · 通过 · 判据 在「外观」选左侧立即生效，重启保留方向与显示状态

设置通过实际分段控件修改。重启复用独立 app 偏好。

### 05 O4 空大纲与实时更新

<img src="artifacts/05-O4-live-empty.png" alt="05-O4-空大纲与实时更新" width="720">

[原图](artifacts/05-O4-live-empty.png) · 通过 · 判据 无标题时显示空态，编辑器输入标题后立即列出

使用原生编辑入口输入二级标题，同一页记录于 outline-live.json 与辅助功能树。

### 06 O5 设置入口细节

<img src="artifacts/06-O5-outline-settings.png" alt="06-O5-设置入口细节" width="720">

[原图](artifacts/06-O5-outline-settings.png) · 通过 · 判据 外观页提供可点击的左右侧选择

细节放大 1 块 x4

### 07 L1 外部链接与维基链接指针

<img src="artifacts/07-L1-cursors.png" alt="07-L1-外部链接与维基链接指针" width="640">

[原图](artifacts/07-L1-cursors.png) · 通过 · 判据 指针保持在链接文字上，按住 ⌘ 变为手型，释放回 I 型

标签记录 link-cursors.jsonl 中读取的 NSCursor 真值。鼠标图标未进入窗口 PNG。每组的按下、释放坐标完全一致。

### 08 L2 普通编辑与 ⌘ 点击路由

<img src="artifacts/08-L2-clicks.png" alt="08-L2-普通编辑与--点击路由" width="720">

[原图](artifacts/08-L2-clicks.png) · 通过 · 判据 普通点击落插入点，⌘ 点击交给默认浏览器或打开目标笔记

外链普通点击令选区成为 {56, 0}，未调用打开方法。⌘ 点击交给 NSWorkspace 的 URL 和系统解析的处理器存于 state/main/browser.log。维基链接普通点击停在原笔记，⌘ 点击打开「林间参考笔记」。

### 09 A1 空输入与可发送状态

<img src="artifacts/09-A1-composer.png" alt="09-A1-空输入与可发送状态" width="720">

[原图](artifacts/09-A1-composer.png) · 通过 · 判据 空输入禁用发送，普通 Return 换行，焦点在正文时 ⌘↩ 无法发送 AI 草稿

已配置环回地址提供者。ai-shortcut.log 记录输入与焦点，空态和焦点在正文时均无请求。

### 10 A2 ⌘↩ 发送一次

<img src="artifacts/10-A2-once.png" alt="10-A2--发送一次" width="720">

[原图](artifacts/10-A2-once.png) · 通过 · 判据 ⌘↩ 走正常发送，加载期间再次按键仍只有一次 HTTP 请求和一组问答

本机无密钥 HTTP stub 固定延迟 10 秒。ai-requests.jsonl 共一行，ai-session-evidence.jsonl 含一问一答。加载期间再次输入的草稿保留。

### 11 A3 组字期间让路

<img src="artifacts/11-A3-ime.png" alt="11-A3-组字期间让路" width="720">

[原图](artifacts/11-A3-ime.png) · 通过 · 判据 输入框存在 marked text 时，⌘↩ 不发请求

AppKit setMarkedText 产生真实 marked range，注入 ⌘↩ 后仍有 marked text，HTTP 请求总数仍为 1。未切系统拼音输入源。

### 12 F1 字体选项、预览与未安装状态

<img src="artifacts/12-F1-appearance.png" alt="12-F1-字体选项预览与未安装状态" width="720">

[原图](artifacts/12-F1-appearance.png) · 通过 · 判据 外观显示两种楷体选项和预览，缺字体时提示安装并显示系统衬线

前两张分别在独立进程注册官方字文件。第三张没有进程注册，选择汉仪空山楷仍可预览系统衬线。

### 13 F2 正文、标题与 AI 面板实际字体

<img src="artifacts/13-F2-rendered.png" alt="13-F2-正文标题与-AI-面板实际字体" width="720">

[原图](artifacts/13-F2-rendered.png) · 通过 · 判据 同一中文样本在编辑器与 AI 输入框使用实际选中字体，缺失时两处均回退

font-rendering.log 从 NSTextStorage 和 AI 输入框读出 LXGWWenKai-Regular、HYKongShanKai_W，以及回退 .NewYork-Regular。

### 14 F3 字体预览深浅色

<img src="artifacts/14-F3-font-theme.png" alt="14-F3-字体预览深浅色" width="640">

[原图](artifacts/14-F3-font-theme.png) · 通过 · 判据 同一字体的设置预览与选项在深浅色下可读

两个外观窗均为 1640×1940 px，使用官方 HYKongShanKai_W。

### 15 V1 编辑器深浅色

<img src="artifacts/15-V1-main-theme.png" alt="15-V1-编辑器深浅色" width="720">

[原图](artifacts/15-V1-main-theme.png) · 通过 · 判据 同一篇笔记和 AI 会话在两种主题中展示左侧大纲和链接

同一份隔离 vault，两次启动只改变应用外观。

### 16 V2 宽窗口与窄窗口

<img src="artifacts/16-V2-native-width.png" alt="16-V2-宽窗口与窄窗口" width="720">

[原图](artifacts/16-V2-native-width.png) · 通过 · 判据 同一篇笔记在窄窗口保留大纲按钮、标题列表和正文滚动

实测宽窗 2800×1700 px，窄窗 1880×1300 px。原图保持各自尺寸，拼接图顶部对齐。

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-O1-default-right.png` | 同一篇 2,512 字合成笔记。基准为 c72af42，开启后显示 Setext 标题和缩进层级。 | — |
| `artifacts/02-O1-toggle.png` | 同一应用实例，使用真实「大纲」控件。 | — |
| `artifacts/03-O2-scroll-jump.png` | outline-jump.log 记录正文滚动 0 → 6462.5 pt，选区 {2512, 0} 和 vault 文件 SHA-256 一致。 | — |
| `artifacts/04-O3-side-persistence.png` | 设置通过实际分段控件修改。重启复用独立 app 偏好。 | — |
| `artifacts/05-O4-live-empty.png` | 使用原生编辑入口输入二级标题，同一页记录于 outline-live.json 与辅助功能树。 | — |
| `artifacts/06-O5-outline-settings.png` | 细节放大 1 块 x4 | — |
| `artifacts/07-L1-cursors.png` | 标签记录 link-cursors.jsonl 中读取的 NSCursor 真值。鼠标图标未进入窗口 PNG。每组的按下、释放坐标完全一致。 | — |
| `artifacts/08-L2-clicks.png` | 外链普通点击令选区成为 {56, 0}，未调用打开方法。⌘ 点击交给 NSWorkspace 的 URL 和系统解析的处理器存于 state/main/browser.log。维基链接普通点击停在原笔记，⌘ 点击打开「林间参考笔记」。 | — |
| `artifacts/09-A1-composer.png` | 已配置环回地址提供者。ai-shortcut.log 记录输入与焦点，空态和焦点在正文时均无请求。 | — |
| `artifacts/10-A2-once.png` | 本机无密钥 HTTP stub 固定延迟 10 秒。ai-requests.jsonl 共一行，ai-session-evidence.jsonl 含一问一答。加载期间再次输入的草稿保留。 | — |
| `artifacts/11-A3-ime.png` | AppKit setMarkedText 产生真实 marked range，注入 ⌘↩ 后仍有 marked text，HTTP 请求总数仍为 1。未切系统拼音输入源。 | — |
| `artifacts/12-F1-appearance.png` | 前两张分别在独立进程注册官方字文件。第三张没有进程注册，选择汉仪空山楷仍可预览系统衬线。 | — |
| `artifacts/13-F2-rendered.png` | font-rendering.log 从 NSTextStorage 和 AI 输入框读出 LXGWWenKai-Regular、HYKongShanKai_W，以及回退 .NewYork-Regular。 | — |
| `artifacts/14-F3-font-theme.png` | 两个外观窗均为 1640×1940 px，使用官方 HYKongShanKai_W。 | — |
| `artifacts/15-V1-main-theme.png` | 同一份隔离 vault，两次启动只改变应用外观。 | — |
| `artifacts/16-V2-native-width.png` | 实测宽窗 2800×1700 px，窄窗 1880×1300 px。原图保持各自尺寸，拼接图顶部对齐。 | — |
