# Silvics · design/app-icon 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 7212fb4 |
| 验收时间 | 2026-12-01 11:49 CST |
| 环境 | macOS 27.2.1 · Xcode 27.2 · PNG 原始像素 |
| 数据 | 基线来自 7212fb4 的资源目录，候选图来自当前 Swift 生成器。 |
| 缓存版本 | 直接读取 PNG |
| 验收人 | Codex |

## 结论

通过 3 项，不通过 0 项，待确认 0 项，未覆盖 1 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 256 px 图标对照 | 浅底与深底均能分辨松绿底板、浅色 S 和叶页的交叠关系。 | 通过 | `artifacts/icon-comparison.png` |
| 02 | 16 px 和 32 px 原始尺寸 | 16 px 和 32 px 的原始像素均保留 S 的两个开口，深浅底均清晰。 | 通过 | `artifacts/native-sizes.png` |
| 03 | 小尺寸像素放大 | 以 4 倍最近邻放大浅底、深底的新图标。圆角有抗锯齿过渡，S 的内侧间隙保留。 | 通过 | `artifacts/pixel-crops.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 系统 Dock 与 Launchpad 显示 | 本次直接检查资源 PNG 在各像素尺寸的表现，范围为静态图标与构建产物。 |

## 复现命令

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swiftc -O -o /tmp/silvics-icongen tools/icon/draw.swift
/tmp/silvics-icongen Sources/Silvics/Resources/Assets.xcassets /tmp/reports/silvics-design-app-icon/working/previews
bash /tmp/reports/silvics-design-app-icon/working/compare.sh
assetutil --info /tmp/reports/silvics-design-app-icon/working/build/Build/Products/Debug/Silvics.app/Contents/Resources/Assets.car
```

## 证据图

### 01 256 px 图标对照

<img src="artifacts/icon-comparison.png" alt="01-256-px-图标对照" width="521">

[原图](artifacts/icon-comparison.png) · 通过 · 判据 浅底与深底均能分辨松绿底板、浅色 S 和叶页的交叠关系。

同尺寸原始 PNG。新图标的浅色 S 在两种底色下轮廓清晰，叶页在腰部交叠。

### 02 16 px 和 32 px 原始尺寸

<img src="artifacts/native-sizes.png" alt="02-16-px-和-32-px-原始尺寸" width="624">

[原图](artifacts/native-sizes.png) · 通过 · 判据 16 px 和 32 px 的原始像素均保留 S 的两个开口，深浅底均清晰。

上排浅底，下排深底。每个 PNG 按原始大小贴到背景。

### 03 小尺寸像素放大

<img src="artifacts/pixel-crops.png" alt="03-小尺寸像素放大" width="333">

[原图](artifacts/pixel-crops.png) · 通过 · 判据 以 4 倍最近邻放大浅底、深底的新图标。圆角有抗锯齿过渡，S 的内侧间隙保留。

细节放大 4 块 x4

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/icon-comparison.png` | 同尺寸原始 PNG。新图标的浅色 S 在两种底色下轮廓清晰，叶页在腰部交叠。 | — |
| `artifacts/native-sizes.png` | 上排浅底，下排深底。每个 PNG 按原始大小贴到背景。 | — |
| `artifacts/pixel-crops.png` | 细节放大 4 块 x4 | — |
