# Silvics 界面系统统一 · v0.12.1 验收索引

issue：[#67](https://github.com/pipi32167/Silvics/issues/67)。分支 `feat/issue-67-ui-system`，基线 `dbf3fac`（0.12.0）。

## 批次

| 批次 | 范围 | 结果 | 报告 |
| --- | --- | --- | --- |
| 一 | 主窗口三栏层级、右栏宽度、语义色与图标 | 23 项通过，996 项测试通过 | 临时目录已清理，结论并入后两批基线 |
| 二 | 快速打开、三模块列表、大纲、待办、剪藏阅读 | 17 项通过，1 项未覆盖 | [phase2/report.md](phase2/report.md) |
| 三 | 新建、重命名、剪藏、补记、提及、设置 | 21 项通过，3 项未覆盖 | [phase3/report.md](phase3/report.md) |

三批合计 61 项界面用例，无未修复的功能回归。Debug 全量测试 996 项零失败。

## 偏差

| 项 | 现状 | 处理 |
| --- | --- | --- |
| 系统列表键盘焦点高亮 | macOS 原生蓝底白字，浅色 4.31∶1、深色 3.58∶1 | 平台例外，应用自有配色全部达标 |
| 长正文 Esc 后视口偏移 | 仅第二阶段 169 字场景复现，短文与 180 段长文未重现 | 保留原机制，已记录复现步骤 |

## 未覆盖

- 供应商真实密钥、真实网络远端、专有字体安装。验收只使用内存密钥、本机 HTTP 与 Git、系统字体。
- 旁白逐字段播报与全部面板遍历。实际走查了新笔记与外观设置。
- Apple 自带简体拼音。本机输入源切换返回 -50，改用搜狗拼音实测。

## 复现

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test
```

界面取证脚本随各批报告留在临时目录，关键步骤与参数在各批 `report.md` 的「复现命令」一节。

## 归档说明

图片按 1100 像素长边、JPEG 质量 62 压缩，两批各 ≤ 2 MB。报告正文只把图片扩展名改为 `.jpg`，结论与判据未改。
