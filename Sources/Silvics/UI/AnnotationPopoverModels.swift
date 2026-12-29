import AppKit
import Foundation

/// 一次选区批注动作保存后的结果。失败时保留内容供直接重试。
enum AnnotationSaveResult: Equatable {
    case saved(id: String)
    case failed(message: String)
}

/// 批注保存目标：新建（锚定选区）或编辑已有批注（保留 ID）。
///
/// `baseBody` 是开始编辑既有批注时库里的正文；保存时交给
/// `AppState.saveAnnotationBody(id:body:expectedBaseBody:)` 拦住外部修改覆盖。
struct AnnotationSaveTarget: Equatable {
    var annotationId: String?
    var anchor: AnnotationAnchor
    var baseBody: String?

    static func new(_ anchor: AnnotationAnchor) -> AnnotationSaveTarget {
        AnnotationSaveTarget(annotationId: nil, anchor: anchor, baseBody: nil)
    }

    static func existing(
        id: String,
        anchor: AnnotationAnchor,
        baseBody: String? = nil
    ) -> AnnotationSaveTarget {
        AnnotationSaveTarget(annotationId: id, anchor: anchor, baseBody: baseBody)
    }
}

/// 当前原文的一批注条目（含 ID、锚点、正文与定位状态）。由 AppState 组装，交给编辑器。
struct AnnotationEditorItem: Equatable {
    let id: String
    let anchor: AnnotationAnchor
    let title: String
    let body: String
    let placement: AnnotationPlacement
}

/// 编辑器里已定位的一条批注。纯高亮（正文为空）与有文字的批注分别画。
struct EditorAnnotationMark: Equatable {
    let id: String
    let anchor: AnnotationAnchor
    let range: NSRange
    let title: String
    let body: String
    let placement: AnnotationPlacement

    var isPureHighlight: Bool {
        body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var kindLabel: String { isPureHighlight ? "纯高亮" : "批注" }

    var displayTitle: String { isPureHighlight ? "纯高亮" : title }

    var snippet: String {
        AnnotationBrowse.snippet(isPureHighlight ? anchor.quote : body, limit: 48)
    }
}

/// 选区快照：从当前正文与真实选区采出，落库前不再重读窗口或猜选区。
struct AnnotationSelection: Equatable {
    let sourceId: String
    let sourceTitle: String
    let range: NSRange
    let quote: String
    let anchor: AnnotationAnchor

    static func capture(
        text: String,
        range: NSRange,
        sourceId: String,
        sourceTitle: String
    ) -> AnnotationSelection? {
        guard !sourceId.isEmpty, range.location >= 0, range.length > 0 else { return nil }
        let ns = text as NSString
        guard NSMaxRange(range) <= ns.length else { return nil }
        let quote = ns.substring(with: range)
        guard !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard let anchor = AnnotationAnchor.capture(
            in: text, range: range, sourceId: sourceId, sourceTitle: sourceTitle
        ) else { return nil }
        return AnnotationSelection(
            sourceId: sourceId,
            sourceTitle: sourceTitle,
            range: range,
            quote: quote,
            anchor: anchor
        )
    }
}

/// UI 侧的草稿键（与 `App/AnnotationDraft.swift` 里落盘的 `AnnotationDraftKey` 区分命名）。
///
/// 带完整选区指纹（引文 + prefix / suffix + UTF-16 位置长度）与来源，已有批注带 ID；
/// `AnnotationEditorBridge` 据此调 storage 的草稿 API，跨笔记 / 改过选区都不会误恢复。
struct AnnotationPopoverDraftKey: Hashable, Equatable {
    let sourceId: String
    let sourceTitle: String
    let annotationId: String?
    let location: Int
    let length: Int
    let quote: String
    let prefix: String
    let suffix: String

    init(selection: AnnotationSelection) {
        let anchor = selection.anchor
        self.sourceId = anchor.sourceId
        self.sourceTitle = anchor.sourceTitle
        self.annotationId = nil
        self.location = anchor.location
        self.length = anchor.length
        self.quote = anchor.quote
        self.prefix = anchor.prefix
        self.suffix = anchor.suffix
    }

    init(target: AnnotationSaveTarget) {
        let anchor = target.anchor
        self.sourceId = anchor.sourceId
        self.sourceTitle = anchor.sourceTitle
        self.annotationId = target.annotationId
        self.location = anchor.location
        self.length = anchor.length
        self.quote = anchor.quote
        self.prefix = anchor.prefix
        self.suffix = anchor.suffix
    }

    /// 完整锚点（含上下文）；桥接层把它交给 storage 的草稿 / 新建 API。
    var anchor: AnnotationAnchor {
        AnnotationAnchor(
            sourceId: sourceId,
            sourceTitle: sourceTitle,
            quote: quote,
            prefix: prefix,
            suffix: suffix,
            location: location,
            length: length
        )
    }
}

/// 一条可恢复草稿：正文 + 已有批注起草时的基线正文（拦住外部修改覆盖）。
struct AnnotationPopoverDraftValue: Equatable {
    var body: String
    var baseBody: String?
}

/// 批注浮层依赖的外部动作。由 `AnnotationEditorBridge` 绑定到 `AppState` 的存储与界面动作；
/// 测试可注入替身；没绑定的动作在界面上禁用，不用假成功兜底。
struct AnnotationEditorActions {
    var saveHighlight: ((AnnotationAnchor) -> AnnotationSaveResult)?
    var saveAnnotation: ((AnnotationSaveTarget, String) -> AnnotationSaveResult)?
    var loadDraft: ((AnnotationPopoverDraftKey) -> AnnotationPopoverDraftValue?)?
    var storeDraft: ((AnnotationPopoverDraftKey, AnnotationPopoverDraftValue) -> Void)?
    var clearDraft: ((AnnotationPopoverDraftKey) -> Void)?
    var relinkAnnotation: ((String, AnnotationAnchor) -> AnnotationSaveResult)?
    var askAI: ((AnnotationAnchor) -> Void)?
    var openAnnotation: ((String) -> Void)?
    var revealAnnotation: ((String) -> Void)?
    var copyText: (String) -> Void = AnnotationClipboard.copy
}

enum AnnotationClipboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

enum AnnotationMarks {
    static func marks(
        items: [AnnotationEditorItem],
        in source: String,
        isComposing: Bool
    ) -> [EditorAnnotationMark] {
        guard !isComposing, !items.isEmpty else { return [] }
        return items.compactMap { item -> EditorAnnotationMark? in
            guard let range = item.anchor.resolvedRange(in: source) else { return nil }
            return EditorAnnotationMark(
                id: item.id,
                anchor: item.anchor,
                range: range,
                title: item.title,
                body: item.body,
                placement: item.placement
            )
        }
        .sorted { lhs, rhs in
            if lhs.range.location != rhs.range.location { return lhs.range.location < rhs.range.location }
            if lhs.range.length != rhs.range.length { return lhs.range.length < rhs.range.length }
            return lhs.id < rhs.id
        }
    }

    /// 兼容只拿到锚点的调用方（没有 ID / 正文）：纯画高亮用。
    static func marks(
        anchors: [AnnotationAnchor],
        in source: String,
        isComposing: Bool
    ) -> [EditorAnnotationMark] {
        let items = anchors.enumerated().map { index, anchor in
            AnnotationEditorItem(
                id: "anchor-\(index)",
                anchor: anchor,
                title: "",
                body: " ",
                placement: anchor.placement(in: source)
            )
        }
        return marks(items: items, in: source, isComposing: isComposing)
    }
}

enum AnnotationPopoverLayout {
    static let gap: CGFloat = 6
    static let screenMargin: CGFloat = 8
    static let toolbarSize = NSSize(width: 292, height: 40)
    static let composerWidth: CGFloat = 340
    static let composerCompactHeight: CGFloat = 154
    static let composerExpandedHeight: CGFloat = 300
    static let viewerWidth: CGFloat = 340
    static let viewerHeaderHeight: CGFloat = 38
    static let viewerRowHeight: CGFloat = 88
    static let viewerMaxHeight: CGFloat = 360

    static func width(preferred: CGFloat, viewportWidth: CGFloat, visibleFrame: NSRect) -> CGFloat {
        let screenMax = max(220, visibleFrame.width - screenMargin * 2)
        let viewportMax = viewportWidth > 0 ? max(240, viewportWidth - screenMargin * 2) : preferred
        return max(200, min(preferred, screenMax, viewportMax))
    }

    static func composerHeight(isExpanded: Bool, visibleFrame: NSRect) -> CGFloat {
        let preferred = isExpanded ? composerExpandedHeight : composerCompactHeight
        return min(preferred, max(120, visibleFrame.height - screenMargin * 2))
    }

    static func viewerHeight(rowCount: Int, visibleFrame: NSRect) -> CGFloat {
        guard rowCount > 0 else { return 0 }
        let preferred = viewerHeaderHeight + CGFloat(rowCount) * viewerRowHeight + 8
        let screenMax = max(120, visibleFrame.height - screenMargin * 2)
        return min(max(120, preferred), viewerMaxHeight, screenMax)
    }

    static func origin(
        anchor: NSRect,
        size: NSSize,
        visibleFrame: NSRect,
        preferredGap: CGFloat = gap
    ) -> NSPoint {
        let margin = screenMargin
        let minX = visibleFrame.minX + margin
        let maxX = visibleFrame.maxX - margin - size.width
        let centeredX = anchor.midX - size.width / 2
        let x = maxX >= minX ? min(max(centeredX, minX), maxX) : minX

        let minY = visibleFrame.minY + margin
        let maxY = visibleFrame.maxY - margin - size.height
        let below = anchor.minY - preferredGap - size.height
        let above = anchor.maxY + preferredGap
        let rawY: CGFloat
        if below >= minY {
            rawY = below
        } else if above <= maxY {
            rawY = above
        } else {
            rawY = below
        }
        let y = maxY >= minY ? min(max(rawY, minY), maxY) : minY
        return NSPoint(x: x, y: y)
    }
}

enum AnnotationComposerKeyAction: Equatable {
    case newline
    case save
    case escape
    case passToInputMethod
    case none
}

enum AnnotationComposerKeyPolicy {
    static func action(
        keyCode: UInt16,
        characters: String?,
        modifiers: NSEvent.ModifierFlags,
        isComposing: Bool
    ) -> AnnotationComposerKeyAction {
        guard !isComposing else { return .passToInputMethod }
        let isReturn = keyCode == 36 || keyCode == 76 || characters == "\r" || characters == "\n"
        if isReturn {
            return modifiers.contains(.command) ? .save : .newline
        }
        if keyCode == 53 || characters == "\u{1b}" {
            return .escape
        }
        return .none
    }
}
