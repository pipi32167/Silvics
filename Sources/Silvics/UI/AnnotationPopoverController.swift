import AppKit
import SwiftUI

/// 无标题浮动面板：工具栏 / 查看不抢 key，就地输入才成为 key。
final class AnnotationFloatingPanel: NSPanel {
    var acceptsKey = false

    override var canBecomeKey: Bool { acceptsKey }
    override var canBecomeMain: Bool { false }
}

/// 第一次点击就能落到浮层按钮上（面板不靠激活抢焦点）。
final class AnnotationHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 选区批注浮层控制器：工具栏（高亮/批注/问 AI/复制）、就地输入、查看与编辑入口。
///
/// 所有存储与跳转都走 `AnnotationEditorActions` 的注入闭包；没接线的动作禁用，
/// 不伪造成功。草稿在本控制器内存里保留（Esc 暂存 / 切走暂存），跨进程持久化由
/// 注入的 `loadDraft` / `storeDraft` / `clearDraft` 负责。
final class AnnotationPopoverController: NSObject {

    enum Mode: Equatable {
        case hidden
        case toolbar
        case composer
        case viewer
    }

    private(set) var mode: Mode = .hidden
    private(set) var selection: AnnotationSelection?
    private(set) var target: AnnotationSaveTarget?
    private(set) var draft: String = ""
    private(set) var isExpanded = false
    private(set) var errorMessage: String?
    private(set) var lastErrorMessage: String?
    private(set) var viewerMarks: [EditorAnnotationMark] = []
    private(set) weak var composerTextView: AnnotationComposerTextView?

    var actions: AnnotationEditorActions
    weak var returnFocusView: NSView?

    private let model = AnnotationPopoverModel()
    private var panel: AnnotationFloatingPanel?
    private var hosting: AnnotationHostingView<AnnotationPopoverRootView>?
    private var eventMonitor: Any?
    private var localDrafts: [AnnotationPopoverDraftKey: AnnotationPopoverDraftValue] = [:]
    private var currentDraftKey: AnnotationPopoverDraftKey?
    private var anchorRect: NSRect = .zero
    private var viewportWidth: CGFloat = 0
    private var visibleFrame: NSRect = NSRect(x: 0, y: 0, width: 1280, height: 800)
    private var isSubmitting = false
    private var focusSequence = 0
    private var focusRetries = 0
    private var lastQuote = ""

    var isPanelVisible: Bool { panel?.isVisible == true }
    var panelFrame: NSRect { panel?.frame ?? .zero }
    var canOpenViewerAnnotations: Bool { actions.openAnnotation != nil }
    var canRevealViewerAnnotations: Bool { actions.revealAnnotation != nil }
    var canEditViewerAnnotations: Bool { actions.saveAnnotation != nil }
    var canSaveCurrentDraft: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && actions.saveAnnotation != nil
    }

    init(actions: AnnotationEditorActions) {
        self.actions = actions
        super.init()
    }

    // MARK: - 展示

    func showToolbar(
        selection: AnnotationSelection,
        anchorRect: NSRect,
        viewportWidth: CGFloat,
        visibleFrame: NSRect,
        returnFocus: NSView?
    ) {
        // 右键 / 快捷键可以在 composer 还开着时直接换选区或弹工具栏：先暂存旧草稿再切。
        if mode == .composer { stashCurrentDraftIfNeeded() }
        self.selection = selection
        self.target = nil
        self.viewerMarks = []
        self.draft = ""
        self.isExpanded = false
        self.errorMessage = nil
        self.currentDraftKey = nil
        self.lastQuote = selection.quote
        self.returnFocusView = returnFocus
        self.mode = .toolbar
        showPanel(
            anchorRect: anchorRect,
            viewportWidth: viewportWidth,
            visibleFrame: visibleFrame,
            needsKey: false
        )
    }

    func showViewer(
        marks: [EditorAnnotationMark],
        anchorRect: NSRect,
        viewportWidth: CGFloat,
        visibleFrame: NSRect,
        returnFocus: NSView?
    ) {
        guard !marks.isEmpty else {
            if mode == .composer { stashAndHide() } else { hide() }
            return
        }
        if mode == .composer { stashCurrentDraftIfNeeded() }
        self.selection = nil
        self.target = nil
        self.viewerMarks = marks
        self.draft = ""
        self.isExpanded = false
        self.errorMessage = nil
        self.currentDraftKey = nil
        self.lastQuote = marks.first?.anchor.quote ?? ""
        self.returnFocusView = returnFocus
        self.mode = .viewer
        showPanel(
            anchorRect: anchorRect,
            viewportWidth: viewportWidth,
            visibleFrame: visibleFrame,
            needsKey: false
        )
    }

    func beginComposer(
        target: AnnotationSaveTarget,
        initialText: String,
        anchorRect: NSRect,
        viewportWidth: CGFloat,
        visibleFrame: NSRect,
        returnFocus: NSView?
    ) {
        guard actions.saveAnnotation != nil else { return }
        // 从 composer 直接重入或切到另一选区 / 另一条批注：先把当前草稿落 local + storage。
        // 同键重入会在下面从 localDrafts 恢复，不把当前文字清掉，也不串到别的键。
        if mode == .composer { stashCurrentDraftIfNeeded() }
        var resolvedTarget = target
        if resolvedTarget.annotationId != nil, resolvedTarget.baseBody == nil {
            resolvedTarget.baseBody = initialText
        }
        let key = AnnotationPopoverDraftKey(target: resolvedTarget)
        self.target = resolvedTarget
        self.selection = nil
        self.viewerMarks = []
        self.currentDraftKey = key
        self.lastQuote = resolvedTarget.anchor.quote
        self.returnFocusView = returnFocus
        self.errorMessage = nil
        self.lastErrorMessage = nil
        self.isExpanded = false
        if let local = localDrafts[key], !local.body.isEmpty {
            self.draft = local.body
            // 草稿保存着起草时的基线正文：外部改过后重开仍要按原基线拦覆盖，不能用最新 mark.body 顶掉。
            if let base = local.baseBody { resolvedTarget.baseBody = base }
        } else if let loaded = actions.loadDraft?(key), !loaded.body.isEmpty {
            self.draft = loaded.body
            if let base = loaded.baseBody { resolvedTarget.baseBody = base }
            localDrafts[key] = loaded
        } else {
            self.draft = initialText
        }
        self.target = resolvedTarget
        self.mode = .composer
        focusSequence += 1
        focusRetries = 0
        showPanel(
            anchorRect: anchorRect,
            viewportWidth: viewportWidth,
            visibleFrame: visibleFrame,
            needsKey: true
        )
        focusComposerIfReady()
    }

    func enterComposerFromToolbar() {
        guard mode == .toolbar, let selection, actions.saveAnnotation != nil else { return }
        beginComposer(
            target: .new(selection.anchor),
            initialText: "",
            anchorRect: anchorRect,
            viewportWidth: viewportWidth,
            visibleFrame: visibleFrame,
            returnFocus: returnFocusView
        )
    }

    // MARK: - 工具栏动作

    @discardableResult
    func performHighlight() -> Bool {
        guard mode == .toolbar, !isSubmitting,
              let selection, let save = actions.saveHighlight else { return false }
        isSubmitting = true
        lastErrorMessage = nil
        let result = save(selection.anchor)
        isSubmitting = false
        switch result {
        case .saved:
            lastErrorMessage = nil
            hide()
            return true
        case .failed(let message):
            lastErrorMessage = message
            return false
        }
    }

    func performAskAI() {
        guard let selection, let ask = actions.askAI else { return }
        ask(selection.anchor)
        hide()
    }

    func performCopy() {
        guard let selection else { return }
        actions.copyText(selection.quote)
        hide()
    }

    @discardableResult
    func relink(annotationId: String, to anchor: AnnotationAnchor) -> Bool {
        guard let relink = actions.relinkAnnotation else { return false }
        switch relink(annotationId, anchor) {
        case .saved:
            hide()
            return true
        case .failed(let message):
            lastErrorMessage = message
            return false
        }
    }

    // MARK: - 就地输入

    func updateDraft(_ text: String) {
        guard mode == .composer else { return }
        if draft != text {
            draft = text
            if errorMessage != nil { errorMessage = nil }
            syncModel()
        }
    }

    @discardableResult
    func performSave() -> AnnotationSaveResult? {
        guard mode == .composer, !isSubmitting,
              let target, let save = actions.saveAnnotation,
              canSaveCurrentDraft else { return nil }
        isSubmitting = true
        errorMessage = nil
        syncModel()
        let body = draft
        let result = save(target, body)
        isSubmitting = false
        switch result {
        case .saved(let id):
            let key = currentDraftKey ?? AnnotationPopoverDraftKey(target: target)
            purgeLocalDrafts(matching: key)
            // 成功保存由存储 API 清草稿（并保留提交标记挡重复提交）；这里不再调 clearDraft，
            // 否则会把存储侧的防重复标记一起清掉。
            lastErrorMessage = nil
            self.target = .existing(id: id, anchor: target.anchor, baseBody: target.baseBody)
            self.draft = ""
            self.currentDraftKey = nil
            hide()
        case .failed(let message):
            errorMessage = message
            lastErrorMessage = message
            syncModel()
        }
        return result
    }

    func cancel() {
        guard mode == .composer else {
            hide()
            return
        }
        if let key = currentDraftKey {
            purgeLocalDrafts(matching: key)
            actions.clearDraft?(key)
        }
        draft = ""
        errorMessage = nil
        currentDraftKey = nil
        hide()
    }

    /// Esc：收起，非空草稿留在本地（并写进注入的持久化闭包）。
    func escape() {
        guard mode == .composer else {
            hide()
            return
        }
        stashCurrentDraftIfNeeded()
        draft = ""
        errorMessage = nil
        currentDraftKey = nil
        hide()
    }

    /// 点正文 / 切走 / 滚动出视口：非空草稿同样不丢。
    func stashAndHide() {
        if mode == .composer { stashCurrentDraftIfNeeded() }
        draft = ""
        errorMessage = nil
        currentDraftKey = nil
        hide()
    }

    func toggleExpanded() {
        guard mode == .composer else { return }
        isExpanded.toggle()
        syncModel()
        resizePanel()
    }

    private func stashCurrentDraftIfNeeded() {
        guard let key = currentDraftKey else { return }
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let value = AnnotationPopoverDraftValue(body: draft, baseBody: target?.baseBody)
            purgeLocalDrafts(matching: key, keeping: key)
            localDrafts[key] = value
            actions.storeDraft?(key, value)
        } else {
            purgeLocalDrafts(matching: key)
            actions.clearDraft?(key)
        }
    }

    /// 同一个目标可能因为来源标题/锚点微调换过 UI 键；清缓存时把同一目标的旧键一并清掉，
    /// 否则取消或保存成功后旧本地缓存还能被重新打开的同目标命中。
    private func purgeLocalDrafts(
        matching key: AnnotationPopoverDraftKey,
        keeping kept: AnnotationPopoverDraftKey? = nil
    ) {
        for candidate in localDrafts.keys
        where candidate != kept && Self.sameTarget(candidate, key) {
            localDrafts.removeValue(forKey: candidate)
        }
    }

    private static func sameTarget(
        _ lhs: AnnotationPopoverDraftKey,
        _ rhs: AnnotationPopoverDraftKey
    ) -> Bool {
        guard lhs.sourceId == rhs.sourceId, lhs.annotationId == rhs.annotationId else { return false }
        if lhs.annotationId != nil { return true }
        return lhs.location == rhs.location
            && lhs.length == rhs.length
            && lhs.quote == rhs.quote
            && lhs.prefix == rhs.prefix
            && lhs.suffix == rhs.suffix
    }

    // MARK: - 查看与编辑入口

    func editExisting(
        _ mark: EditorAnnotationMark,
        anchorRect: NSRect? = nil,
        viewportWidth: CGFloat? = nil,
        visibleFrame: NSRect? = nil,
        returnFocus: NSView? = nil
    ) {
        guard actions.saveAnnotation != nil else { return }
        beginComposer(
            target: .existing(id: mark.id, anchor: mark.anchor, baseBody: mark.body),
            initialText: mark.body,
            anchorRect: anchorRect ?? self.anchorRect,
            viewportWidth: viewportWidth ?? self.viewportWidth,
            visibleFrame: visibleFrame ?? self.visibleFrame,
            returnFocus: returnFocus ?? returnFocusView
        )
    }

    func openStandalone(_ mark: EditorAnnotationMark) {
        guard let open = actions.openAnnotation else { return }
        open(mark.id)
        hide()
    }

    func revealInPanel(_ mark: EditorAnnotationMark) {
        guard let reveal = actions.revealAnnotation else { return }
        reveal(mark.id)
        hide()
    }

    // MARK: - 滚动 / 键盘 / 收起

    func editorDidScroll(anchorRect: NSRect?) {
        guard mode != .hidden else { return }
        guard let anchorRect else {
            if mode == .composer { stashCurrentDraftIfNeeded() }
            draft = ""
            errorMessage = nil
            currentDraftKey = nil
            hide()
            return
        }
        self.anchorRect = anchorRect
        resizePanel(keepKey: true)
    }

    func composerTextViewReady(_ textView: AnnotationComposerTextView) {
        composerTextView = textView
        if mode == .composer { focusComposerIfReady() }
    }

    func setComposerFocus(_ focused: Bool) {
        guard mode == .composer else { return }
        // 失焦（切窗口 / 点别处）先把已写内容落 storage，不等收起，也不清掉输入框里的内容。
        if !focused { stashCurrentDraftIfNeeded() }
        model.isComposerFocused = focused
    }

    func hide() {
        if mode == .composer { stashCurrentDraftIfNeeded() }
        let wasKey = panel?.isKeyWindow == true
        let wasComposer = mode == .composer
        removeEventMonitor()
        panel?.orderOut(nil)
        mode = .hidden
        selection = nil
        target = nil
        viewerMarks = []
        draft = ""
        isExpanded = false
        errorMessage = nil
        currentDraftKey = nil
        model.isComposerFocused = false
        syncModel()
        if wasKey || wasComposer, let view = returnFocusView, let window = view.window {
            window.makeFirstResponder(view)
            window.makeKey()
        }
        returnFocusView = nil
    }

    func teardown() {
        if mode == .composer { stashCurrentDraftIfNeeded() }
        removeEventMonitor()
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        hosting = nil
        composerTextView = nil
        mode = .hidden
        selection = nil
        target = nil
        viewerMarks = []
        draft = ""
        errorMessage = nil
        currentDraftKey = nil
        returnFocusView = nil
        syncModel()
    }

    // MARK: - 面板

    private func showPanel(
        anchorRect: NSRect,
        viewportWidth: CGFloat,
        visibleFrame: NSRect,
        needsKey: Bool
    ) {
        self.anchorRect = anchorRect
        self.viewportWidth = viewportWidth
        self.visibleFrame = visibleFrame
        removeEventMonitor()
        ensurePanel()
        guard let panel else { return }
        syncModel()
        let size = currentPanelSize()
        model.size = CGSize(width: size.width, height: size.height)
        hosting?.frame = NSRect(origin: .zero, size: size)
        let origin = AnnotationPopoverLayout.origin(
            anchor: anchorRect, size: size, visibleFrame: visibleFrame
        )
        panel.acceptsKey = true
        panel.becomesKeyOnlyIfNeeded = !needsKey
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
        panel.contentView?.layoutSubtreeIfNeeded()
        if needsKey {
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFront(nil)
            installOutsideClickMonitor()
        }
    }

    private func ensurePanel() {
        if panel != nil { return }
        let panel = AnnotationFloatingPanel(
            contentRect: NSRect(origin: .zero, size: AnnotationPopoverLayout.toolbarSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.transient, .ignoresCycle]

        let root = AnnotationPopoverRootView(
            model: model,
            onHighlight: { [weak self] in _ = self?.performHighlight() },
            onAnnotate: { [weak self] in self?.enterComposerFromToolbar() },
            onAskAI: { [weak self] in self?.performAskAI() },
            onCopy: { [weak self] in self?.performCopy() },
            onDraftChange: { [weak self] in self?.updateDraft($0) },
            onSave: { [weak self] in _ = self?.performSave() },
            onCancel: { [weak self] in self?.cancel() },
            onEscape: { [weak self] in self?.escape() },
            onToggleExpanded: { [weak self] in self?.toggleExpanded() },
            onFocusChange: { [weak self] in self?.setComposerFocus($0) },
            onComposerReady: { [weak self] in self?.composerTextViewReady($0) },
            onEdit: { [weak self] in self?.editExisting($0) },
            onOpen: { [weak self] in self?.openStandalone($0) },
            onReveal: { [weak self] in self?.revealInPanel($0) }
        )
        let hosting = AnnotationHostingView(rootView: root)
        hosting.autoresizingMask = []
        panel.contentView = hosting
        self.panel = panel
        self.hosting = hosting
    }

    private func currentPanelSize() -> NSSize {
        switch mode {
        case .toolbar:
            let width = AnnotationPopoverLayout.width(
                preferred: AnnotationPopoverLayout.toolbarSize.width,
                viewportWidth: viewportWidth,
                visibleFrame: visibleFrame
            )
            return NSSize(width: width, height: AnnotationPopoverLayout.toolbarSize.height)
        case .composer:
            let width = AnnotationPopoverLayout.width(
                preferred: AnnotationPopoverLayout.composerWidth,
                viewportWidth: viewportWidth,
                visibleFrame: visibleFrame
            )
            let height = AnnotationPopoverLayout.composerHeight(
                isExpanded: isExpanded, visibleFrame: visibleFrame
            )
            return NSSize(width: width, height: height)
        case .viewer:
            let width = AnnotationPopoverLayout.width(
                preferred: AnnotationPopoverLayout.viewerWidth,
                viewportWidth: viewportWidth,
                visibleFrame: visibleFrame
            )
            let height = AnnotationPopoverLayout.viewerHeight(
                rowCount: viewerMarks.count, visibleFrame: visibleFrame
            )
            return NSSize(width: width, height: height)
        case .hidden:
            return AnnotationPopoverLayout.toolbarSize
        }
    }

    private func resizePanel(keepKey: Bool = false) {
        guard let panel else { return }
        let size = currentPanelSize()
        model.size = CGSize(width: size.width, height: size.height)
        hosting?.frame = NSRect(origin: .zero, size: size)
        let origin = AnnotationPopoverLayout.origin(
            anchor: anchorRect, size: size, visibleFrame: visibleFrame
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.contentView?.layoutSubtreeIfNeeded()
        if keepKey, mode == .composer, let textView = composerTextView {
            panel.makeFirstResponder(textView)
        }
    }

    private func focusComposerIfReady() {
        guard mode == .composer, let panel else { return }
        panel.makeKey()
        guard let textView = composerTextView, let window = textView.window else {
            guard focusRetries < 12 else {
                focusRetries = 0
                return
            }
            focusRetries += 1
            DispatchQueue.main.async { [weak self] in self?.focusComposerIfReady() }
            return
        }
        focusRetries = 0
        _ = window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
    }

    // MARK: - 模型同步

    private func syncModel() {
        model.mode = mode
        model.quote = selection?.quote ?? target?.anchor.quote ?? lastQuote
        model.draft = draft
        model.isExpanded = isExpanded
        model.viewerMarks = viewerMarks
        model.errorMessage = errorMessage
        model.isSubmitting = isSubmitting
        model.focusToken = focusSequence
        model.composerKindLabel = target?.annotationId == nil ? "批注" : "编辑批注"
        model.canHighlight = actions.saveHighlight != nil
        model.canAnnotate = actions.saveAnnotation != nil
        model.canAskAI = actions.askAI != nil
        model.canSave = canSaveCurrentDraft
        model.canEditViewer = actions.saveAnnotation != nil
        model.canOpenViewer = actions.openAnnotation != nil
        model.canRevealViewer = actions.revealAnnotation != nil
    }

    // MARK: - 点击外部收起（工具栏 / 查看）

    private func installOutsideClickMonitor() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel else { return event }
            if event.window !== panel, self.mode == .toolbar || self.mode == .viewer {
                self.hide()
            }
            return event
        }
    }

    private func removeEventMonitor() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }
}
