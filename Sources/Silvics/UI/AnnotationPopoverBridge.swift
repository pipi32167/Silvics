import AppKit
import Foundation

/// 编辑器批注交互与 `AppState` 的唯一接线（issue #121）。
///
/// 新建 / 高亮 / 补写 / 草稿 / 重新关联 / 打开与 AI 引用全部走 `AppState` 的受保护入口：
/// - 高亮：`createHighlight(anchor:)`，立即保存空正文。
/// - 新建批注：`createAnnotation(anchor:body:)`，空内容拒绝、首句定标题、同一会话重复提交只建一条。
/// - 已有批注：`saveAnnotationBody(id:body:expectedBaseBody:)`，拦截外部修改并保留同一 ID。
/// - 草稿：新选区按 `key.anchor` 走 `begin/restore/stash/clearAnnotationDraft`；
///   已有批注按 `key.annotationId` 与 `baseBody` 走 `forAnnotationID` 版本。
/// - 重新关联：`relocateAnnotation(id:anchor:)`，歧义 / 失锚 / 跨来源拒绝。
///
/// 返回统一映射成 `AnnotationSaveResult`：`.saved(note)` → `.saved(id: note.id)`，
/// 其余 → `.failed(message)`，草稿与内容由浮层与存储保留，不伪造成功。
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
            return saveResult(app.createHighlight(anchor: anchor))
        }

        actions.saveAnnotation = { [weak app] target, body in
            guard let app else { return .failed(message: "应用状态已释放，批注没有保存") }
            if let id = target.annotationId {
                return saveResult(app.saveAnnotationBody(
                    id: id,
                    body: body,
                    expectedBaseBody: target.baseBody
                ))
            }
            return saveResult(app.createAnnotation(anchor: target.anchor, body: body))
        }

        actions.loadDraft = { [weak app] key in
            guard let app else { return nil }
            if let id = key.annotationId {
                guard let draft = app.restoreAnnotationDraft(forAnnotationID: id),
                      !draft.body.isEmpty else { return nil }
                return AnnotationPopoverDraftValue(body: draft.body, baseBody: draft.baseBody)
            }
            // 打开输入框就是新输入会话：清掉上次成功的提交标记，再返回可恢复草稿。
            // 不清会把「重新打开同一选区写新批注」误判成上一次重复提交。
            let body = app.beginAnnotationDraft(for: key.anchor)
            guard !body.isEmpty else { return nil }
            return AnnotationPopoverDraftValue(body: body, baseBody: nil)
        }

        actions.storeDraft = { [weak app] key, value in
            guard let app else { return }
            if let id = key.annotationId {
                _ = app.stashAnnotationDraft(value.body, forAnnotationID: id, baseBody: value.baseBody)
            } else {
                _ = app.stashAnnotationDraft(value.body, for: key.anchor)
            }
        }

        actions.clearDraft = { [weak app] key in
            guard let app else { return }
            if let id = key.annotationId {
                app.clearAnnotationDraft(forAnnotationID: id)
            } else {
                app.clearAnnotationDraft(for: key.anchor)
            }
        }

        actions.relinkAnnotation = { [weak app] id, anchor in
            guard let app else { return .failed(message: "应用状态已释放，没有重新关联") }
            return saveResult(app.relocateAnnotation(id: id, anchor: anchor))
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

        return actions
    }

    private static func saveResult(_ result: AnnotationMutationResult) -> AnnotationSaveResult {
        switch result {
        case .saved(let note):
            return .saved(id: note.id)
        case .rejected(let message), .failed(let message), .conflict(let message), .notFound(let message):
            return .failed(message: message)
        }
    }
}
