# silvics · issue-97-glyph-size 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | fix/issue-97-glyph-size（基于 v0.17.5 d7bd57f）+ 全量 1617 项测试通过 |
| 验收时间 | 2026-12-09 16:03 CST |
| 环境 | macOS 27 / Xcode 27.2 / Debug 构建 / 1800x1200 |
| 数据 | 沙箱夹具 issue97-demo（SILVICS_SELFTEST=issue97-ime 停在组字态） |
| 缓存版本 | sandbox /tmp/sb97d-* |
| 验收人 | agent |

## 结论

通过 2 项，不通过 0 项，待确认 0 项，未覆盖 1 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 01 状态 emoji 与空框对齐 | 🔄 / 🧪 / ⏳ 与 ☐ 方框视觉高度接近（实测 31px → 26px vs 方框 24px @2x），四行混排不再有明显的轻重差；行距、缩进、正文位置不变 | 通过 | `artifacts/01-emoji-size.png` |
| 02 | 02 2x 细节 | emoji 与相邻文字、方框的基线和中心对齐；缩进不变；⏳ 仍可辨认 | 通过 | `artifacts/02-emoji-zoom.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 03 深色与其它主题 | emoji 是彩色位图、自带颜色，改字号不改色；不过主题矩阵这次没重拍。 |

## 复现命令

```bash
cd ~/work/dev/Silvics-97c-glyph-size && xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test
open <改过 bundle id 的 App 拷贝> --env SILVICS_DB=/tmp/sb97d-new/silvics.sqlite --env SILVICS_VAULT=/tmp/sb97d-new/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SELFTEST=issue97-ime --env SILVICS_CAPTURE=/tmp/reports/silvics-97c/artifacts/raw/02-after-ime.png
```

## 证据图

### 01 01 状态 emoji 与空框对齐

<img src="artifacts/01-emoji-size.png" alt="01-01-状态-emoji-与空框对齐" width="720">

[原图](artifacts/01-emoji-size.png) · 通过 · 差异 1754 px (0.081%) 区块 4 · 判据 🔄 / 🧪 / ⏳ 与 ☐ 方框视觉高度接近（实测 31px → 26px vs 方框 24px @2x），四行混排不再有明显的轻重差；行距、缩进、正文位置不变

像素量法：行首 42 pt 列窗口内取非背景像素 bbox；改前 emoji 31px 比方框 24px 大 29%，改后 26px 只大 8%

### 02 02 2x 细节

<img src="artifacts/02-emoji-zoom.png" alt="02-02-2x-细节" width="720">

[原图](artifacts/02-emoji-zoom.png) · 通过 · 判据 emoji 与相邻文字、方框的基线和中心对齐；缩进不变；⏳ 仍可辨认

改前 12.5pt / 改后 10.5pt

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-emoji-size.png` | 像素量法：行首 42 pt 列窗口内取非背景像素 bbox；改前 emoji 31px 比方框 24px 大 29%，改后 26px 只大 8% | 差异 1754 px (0.081%) 区块 4 |
| `artifacts/02-emoji-zoom.png` | 改前 12.5pt / 改后 10.5pt | — |
