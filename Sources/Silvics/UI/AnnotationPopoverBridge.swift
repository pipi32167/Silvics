import AppKit
import Foundation

/// 编辑器批注交互的线上接线（基线版）。
///
/// 本分支只接**基线已有**的 AppState / Core API，让独立分支可编译、可测。集成时必须把
/// 这里的直接 repo 写入换成并行 storage 的受保护入口，不要保留绕过校验 / 防重复 / 冲突保护的写法：
/// - `saveHighlight` → `AppState.createHighlight(anchor:)`
/// - `saveAnnotation` new → `AppState.createAnnotation(anchor:body:)`
/// - `saveAnnotation` existing → `AppState.saveAnnotationBody(id:body:expectedBaseBody: target.baseBody)`
/// - `relinkAnnotation` → `AppState.relocateAnnotation(id:anchor:)`
/// - `loadDraft/storeDraft/clearDraft` → storage 的 `beginAnnotationDraft` / `restoreAnnotationDraft` /
///   `stashAnnotationDraft` / `clearAnnotationDraft`（新选区按 `key.anchor`，已有批注按 `key.annotationId`
///   与 `value.baseBody`）。草稿与重关联现在保持 nil：界面自动禁用，不伪造成功。
/// - `askAI` / `openAnnotation` / `revealAnnotation` 可直接沿用下面的现有 API。
///
/// `AppState` 的 mutation 结果统一映射成 `AnnotationSaveResult`：`.saved(note)` → `.saved(id: note.id)`，
/// 其余 `.rejected/.failed/.conflict/.notFound(message)` → `.failed(message)`（草稿与内容由控制器保留）。
@MainActor
enum AnnotationEditorBridge {

    static func items(app: AppState, sourceId: String) -> [AnnotationEditorItem] {
        guard !sourceId.isEmpty else { return [] }
        return app.annotations(forSource: sourceId).compactMap { note in
            guard let anchor = note.annotationAnchor else { return nil }
            return AnnotationEditorItem(
                id: note.id,
                anchor: anchor,
                title: note.title,
                body: note.body,
                placement: app.annotationPlacement(for: note)
            )
        }
    }

    static func actions(app: AppState) -> AnnotationEditorActions {
        var actions = AnnotationEditorActions()

        actions.saveHighlight = { [weak app] anchor in
            guard let app else { return .failed(message: "应用状态已释放，高亮没有保存") }
            app.flushPendingSave()
            do {
                let created = try app.repo.createAnnotation(anchor: anchor, body: "")
                app.refreshSummariesForAnnotation()
                app.notify("已高亮所选文字。", level: .success)
                return .saved(id: created.id)
            } catch {
                let message = "高亮保存失败：\(error.localizedDescription)"
                app.notify(message, level: .error)
                return .failed(message: message)
            }
        }

        actions.saveAnnotation = { [weak app] target, body in
            guard let app else { return .failed(message: "应用状态已释放，批注没有保存") }
            if let id = target.annotationId {
                // 已有批注走现有 AppState 入口（刷新摘要、当前批注正文与提示都由它负责）。
                // 集成时换成 `saveAnnotationBody(id:body:expectedBaseBody:)` 接住冲突保护。
                guard let saved = app.saveAnnotationBody(id: id, body: body) else {
                    return .failed(message: "批注保存失败，内容已保留，可直接重试")
                }
                return .saved(id: saved.id)
            }
            app.flushPendingSave()
            do {
                let created = try app.repo.createAnnotation(anchor: target.anchor, body: body)
                app.refreshSummariesForAnnotation()
                app.notify("批注已保存。", level: .success)
                return .saved(id: created.id)
            } catch {
                let message = "批注保存失败：\(error.localizedDescription)"
                app.notify(message, level: .error)
                return .failed(message: message)
            }
        }

        actions.askAI = { [weak app] anchor in
            guard let app else { return }
            let raw = anchor.quote
            guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            app.aiQuote = AIQuote(
                noteID: anchor.sourceId,
                noteTitle: anchor.sourceTitle,
                text: AIContextBuilder.truncateEvidence(raw),
                source: .explicit
            )
            // 只把引用带去提问输入框，不发送请求。
            app.requestReferencePanel(.ai)
            app.notify("已把选中的 \(raw.count) 字带到提问里。", level: .success)
        }

        actions.openAnnotation = { [weak app] id in
            app?.openAnnotation(id: id)
        }

        actions.revealAnnotation = { [weak app] id in
            guard let app else { return }
            app.requestReferencePanel(.annotations)
            app.requestAnnotationFocus(id)
        }

        // 草稿持久化与重新关联：由并行 storage 提供 API，集成者注入这里。
        // 未接线时界面自动禁用，不兜底假成功。
        actions.loadDraft = nil
        actions.storeDraft = nil
        actions.clearDraft = nil
        actions.relinkAnnotation = nil
        return actions
    }
}
