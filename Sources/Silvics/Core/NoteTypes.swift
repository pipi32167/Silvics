import Foundation

/// 一种笔记类型的描述符。
///
/// 加类型 = 加一个描述符 + 一条迁移（如果需要新列），不改判断逻辑。
/// 界面上所有「日记要不要进 ⌘P / 算不算孤儿 / 跑不跑提及」都从这里读，不要写 `if type == "journal"`。
struct NoteType: Equatable, Sendable {
    let id: String
    /// vault 里的目录名。空串表示放 `notes/`。
    let fileDir: String
    /// 用户能否改标题。日记日期即身份，不能改。
    let titleEditable: Bool
    /// 是否套 `TextNormalizer.validateTitle`。
    let validatesTitle: Bool
    /// 能否被 `[[ ]]` 指向。
    let linkable: Bool
    /// 正文是否解析 `[[ ]]` 产生出边。剪藏是单向的，不产出边。
    let emitsLinks: Bool
    /// 标题是否进提及自动机。剪藏不是提及目标，避免每条笔记都被建议链到它。
    let isMentionTarget: Bool
    /// 是否进「全部」列表与计数。
    let inMainList: Bool
    /// 是否进 `⌘P` 按标题打开。
    let inQuickOpen: Bool
    /// 是否计入孤儿统计。
    let countsAsOrphan: Bool
    /// 是否跑未链接提及扫描。
    let scanMentions: Bool
    /// 标签是否来自正文。为 false 时读 `note.tags`（剪藏标签由 AI 生成，不写进正文）。
    let tagsInBody: Bool
    /// frontmatter 里的类型段名，例如 `journal:`。`nil` 表示没有类型段。
    let metaNamespace: String?
    /// 类型段里被识别的键。其余键按「未知」原样保留。
    let metaFields: [String]

    /// 文件名是否由日期派生（跨设备必须确定）。
    var idIsDateDerived: Bool { id == NoteTypes.journalID }

    /// 全库搜索（不走模块范围）默认包含这个类型。
    ///
    /// 批注不在主列表（`inMainList = false`），但要能被全局搜索与 Agent 搜到。
    var inGlobalSearch: Bool { inMainList || id == NoteTypes.annotationID }

    /// 正文为空时是否仍进搜索结果。
    ///
    /// 批注的纯高亮（只有引文、没有正文）默认不混入普通搜索结果。
    var searchableWhenBodyEmpty: Bool { id != NoteTypes.annotationID }

    /// 类型段里也进全文索引的键。
    ///
    /// 剪藏的摘要、批注的引文与来源标题不在正文里，不补进 FTS 就搜不到。
    var searchableMetaFields: [String] {
        switch id {
        case NoteTypes.clipID: return [ClipFields.summary]
        case NoteTypes.annotationID: return [AnnotationFields.quote, AnnotationFields.sourceTitle]
        default: return []
        }
    }
}

enum NoteTypes {

    static let noteID = "note"
    static let journalID = "journal"
    static let clipID = "clip"
    static let taskID = "task"
    static let otherID = "other"
    static let annotationID = "annotation"

    static let note = NoteType(
        id: noteID,
        fileDir: "notes",
        titleEditable: true,
        validatesTitle: true,
        linkable: true,
        emitsLinks: true,
        isMentionTarget: true,
        inMainList: true,
        inQuickOpen: true,
        countsAsOrphan: true,
        scanMentions: true,
        tagsInBody: true,
        metaNamespace: nil,
        metaFields: []
    )

    static let journal = NoteType(
        id: journalID,
        fileDir: "journal",
        titleEditable: false,
        validatesTitle: false,
        linkable: false,
        emitsLinks: true,
        isMentionTarget: false,
        inMainList: false,
        inQuickOpen: false,
        countsAsOrphan: false,
        scanMentions: false,
        tagsInBody: true,
        metaNamespace: "journal",
        metaFields: ["date", "carryFrom"]
    )

    /// 剪藏：单向引用。别的类型能指向它，它自己不产出边、不跑提及、不进主列表。
    ///
    /// 标题不走概念笔记的断言校验：原文标题是一篇文章的名字，不是一句断言。
    /// 清洗规则在 `ClipTitle`（见 `docs/需求-剪藏.md` §7）。
    static let clip = NoteType(
        id: clipID,
        fileDir: "clips",
        titleEditable: true,
        validatesTitle: false,
        linkable: true,
        emitsLinks: false,
        isMentionTarget: false,
        inMainList: false,
        inQuickOpen: false,
        countsAsOrphan: false,
        scanMentions: false,
        tagsInBody: false,
        metaNamespace: "clip",
        metaFields: ClipFields.allKeys
    )

    /// 任务：状态存在任务自己的 frontmatter 里（`task.status`），日记里只放
    /// `- [ ] [[标题]]` 链接。标题会改，id 随机生成，不由标题派生。
    ///
    /// 任务数量多又常不被引用：不进提及、不进「全部」与孤儿统计，但 `⌘P` 要能按标题打开。
    /// 正文里的 `[[ ]]` 是普通双链（任务之间没有层级），所以 `emitsLinks` 为真。
    static let task = NoteType(
        id: taskID,
        fileDir: "tasks",
        titleEditable: true,
        validatesTitle: true,
        linkable: true,
        emitsLinks: true,
        isMentionTarget: false,
        inMainList: false,
        inQuickOpen: true,
        countsAsOrphan: false,
        scanMentions: false,
        tagsInBody: true,
        metaNamespace: "task",
        metaFields: TaskFields.allKeys
    )

    /// 其他：收纳无法归入「笔记」「日记」「剪藏」「待办」的内容。文件仍写 `notes/<id>.md`，
    /// 与笔记靠 `type:` 一行区分，移动只改类型、不移动文件。
    ///
    /// 标签分类、不再单开模块：不进「笔记」的「全部」与计数、不跑提及、不计孤儿，
    /// 但 `⌘P` 要能按标题打开，正文里的 `[[ ]]` 照常解析。
    static let other = NoteType(
        id: otherID,
        fileDir: "",
        titleEditable: true,
        validatesTitle: true,
        linkable: true,
        emitsLinks: true,
        isMentionTarget: false,
        inMainList: false,
        inQuickOpen: true,
        countsAsOrphan: false,
        scanMentions: false,
        tagsInBody: true,
        metaNamespace: nil,
        metaFields: []
    )

    /// 批注：阅读时对原文一段文字写的批注，一个批注一篇独立笔记，落 `annotations/<id>.md`。
    ///
    /// 指向原文只靠类型段里的 `sourceId` 与选区锚点，不在原文插任何标记；原文改名跟着 id，
    /// 原文删除后批注独立保留。标题自动从正文首句生成、之后可手改，所以不套断言校验。
    /// 批注自己可以写 `[[ ]]` 与 `#标签`，也进 `⌘P`；但数量多又不该被提及，
    /// 所以不进提及、不进「全部」主列表、不计孤儿。
    static let annotation = NoteType(
        id: annotationID,
        fileDir: "annotations",
        titleEditable: true,
        validatesTitle: false,
        linkable: true,
        emitsLinks: true,
        isMentionTarget: false,
        inMainList: false,
        inQuickOpen: true,
        countsAsOrphan: false,
        scanMentions: false,
        tagsInBody: true,
        metaNamespace: AnnotationFields.namespace,
        metaFields: AnnotationFields.allKeys
    )

    static let all: [String: NoteType] = [
        note.id: note,
        journal.id: journal,
        clip.id: clip,
        task.id: task,
        other.id: other,
        annotation.id: annotation,
    ]

    /// 允许互相改类型的类型：「笔记」与「其他」共用 `notes/`，移动不改文件位置。
    ///
    /// 批注转笔记另走 `GRDBNoteRepository.convertAnnotationToNote(id:)`：要校验标题、
    /// 保留出处段，并接受文件从 `annotations/` 移到 `notes/`。
    static let movableTypeIDs: Set<String> = [noteID, otherID]

    /// 两种类型能不能互转。只有「笔记」与「其他」可以，其余一律拒绝。
    static func canConvert(from: String, to: String) -> Bool {
        movableTypeIDs.contains(from) && movableTypeIDs.contains(to)
    }

    /// 未注册的类型按普通笔记处理，不报错 —— 旧版本读到新类型时不能崩。
    ///
    /// 日记的提及开关是运行时设置，不在这里读：`GRDBNoteRepository.journalScanMentions`
    /// 带着它进入保存链路，避免静态描述符随全局状态变化。
    static func descriptor(for id: String) -> NoteType {
        all[id] ?? note
    }

    static func isKnown(_ id: String) -> Bool {
        all[id] != nil
    }

    /// 日记的确定性 id：`j` + 无分隔符日期。两台设备同一天必须算出同一个 id。
    static func journalID(for date: String) -> String {
        "j" + date.filter { $0.isNumber }
    }
}
