import AppKit
import Foundation
import UniformTypeIdentifiers

/// 批注 Markdown 汇总导出的用户触发入口与系统保存面板（issue #121 / R06）。
@MainActor
enum AnnotationExportAction {
    enum Outcome: Equatable {
        case cancelled
        case exported(URL)
        case failed(String)
    }

    /// 跑一次导出。`chooseDestination` 返回 nil 表示用户取消；取消不写任何文件。
    ///
    /// - Parameter confirmReplace: 目标文件已存在时的替换确认。真实入口用系统保存面板的
    ///   「替换」确认；测试注入 false 可验证未确认时不覆盖。
    @discardableResult
    static func run(
        annotations: [Note],
        existingSources: [String: String],
        chooseDestination: (String) -> URL?,
        confirmReplace: (URL) -> Bool = { _ in false },
        notify: (String, StatusLevel) -> Void = { _, _ in }
    ) -> Outcome {
        guard !annotations.isEmpty else {
            notify("还没有批注可导出。", .warning)
            return .failed("还没有批注可导出。")
        }
        guard let url = chooseDestination(AnnotationExport.defaultFileName) else {
            return .cancelled
        }
        let exists = FileManager.default.fileExists(atPath: url.path)
        if exists, !confirmReplace(url) {
            return .cancelled
        }
        do {
            let markdown = AnnotationExport.markdown(
                annotations: annotations,
                existingSources: existingSources
            )
            let written = try AnnotationExport.write(markdown, to: url, overwrite: exists)
            notify("已导出批注到 \(written.lastPathComponent)", .success)
            return .exported(written)
        } catch {
            let message = "导出失败：\(error.localizedDescription)"
            notify(message, .error)
            return .failed(message)
        }
    }

    /// 从批注模块底部按钮进入：读取当前库里的全部批注，走系统保存面板导出。
    static func exportUsingPanel(app: AppState) {
        let annotations = (try? app.repo.annotations()) ?? []
        let existingSources = Dictionary(
            uniqueKeysWithValues: ((try? app.repo.summaries()) ?? []).map { ($0.id, $0.title) }
        )
        _ = run(
            annotations: annotations,
            existingSources: existingSources,
            chooseDestination: { chooseDestination(suggestedName: $0) },
            // 系统保存面板在返回 OK 前已经问过「替换」；这里只把确认结果传进去。
            confirmReplace: { _ in true },
            notify: { text, level in app.notify(text, level: level) }
        )
    }

    private static func chooseDestination(suggestedName: String) -> URL? {
        let panel = NSSavePanel()
        panel.title = "导出批注 Markdown"
        panel.prompt = "导出"
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }
}
