#if DEBUG
import Foundation

/// 开发用演示数据。仅在设置了 `SILVICS_SEED=1`、库为空，且库与 vault 都在沙箱里时写入。
/// Release 构建不包含这个文件。
enum DemoSeeder {

    static var isRequested: Bool {
        ProcessInfo.processInfo.environment["SILVICS_SEED"] == "1"
    }

    struct Seed {
        var title: String
        var status: NoteStatus
        var body: String
    }

    static let seeds: [Seed] = [
        Seed(
            title: "稀疏重复优于集中突击",
            status: .evergreen,
            body: """
            集中突击可以短期记住更多，但[[遗忘曲线决定复习时机]]决定了长期留存。
            把同样的总时长摊到多天，[[间隔重复能提高长期留存]]。

            这条结论的前提是「总投入时间相同」。总时长不同时不成立。
            """
        ),
        Seed(
            title: "遗忘曲线决定复习时机",
            status: .evergreen,
            body: """
            记忆强度随时间指数衰减。衰减最快的区间是刚学完的头几小时。

            因此第一次复习要尽量贴近[[间隔重复能提高长期留存]]的关键点，
            而不是等忘干净再重学。重学的成本远高于复习。
            """
        ),
        Seed(
            title: "间隔重复能提高长期留存",
            status: .evergreen,
            body: """
            相邻两次复习的间隔应随记忆强度增长而拉长。

            这是[[稀疏重复优于集中突击]]的机制解释。
            配合[[主动回忆比重读更有效]]，效果叠加。
            """
        ),
        Seed(
            title: "主动回忆比重读更有效",
            status: .budding,
            body: """
            重读带来「熟悉感」，熟悉感会被误判为掌握。
            合上书回忆一次，暴露的是真实缺口。

            所以[[检索练习能暴露理解缺口]]，而重读不能。
            """
        ),
        Seed(
            title: "检索练习能暴露理解缺口",
            status: .budding,
            body: """
            输出比输入更能检验理解。这也解释了[[写作是最有效的思考方式]]。

            与[[理解需要费力参与]]同源：不费力就没有编码。
            """
        ),
        Seed(
            title: "写作是最有效的思考方式",
            status: .evergreen,
            body: """
            写作强迫把模糊的直觉压成可检验的句子。压不下去的地方，就是没想清楚的地方。

            因此[[理解需要费力参与]]，而[[笔记标题应当写成断言句]]是这条原则的落地形式。
            """
        ),
        Seed(
            title: "理解需要费力参与",
            status: .evergreen,
            body: """
            被动接收不产生长期记忆。费力加工才产生。 #记忆

            这条原则支撑了[[检索练习能暴露理解缺口]]与[[写作是最有效的思考方式]]。
            """
        ),
        Seed(
            title: "笔记应该原子化",
            status: .evergreen,
            body: """
            一条笔记只装一个概念。装两个概念的笔记，将来只能被引用一半。

            与[[笔记应该以概念为中心]]配套：原子化定义粒度，概念导向定义归属。
            """
        ),
        Seed(
            title: "笔记应该以概念为中心",
            status: .evergreen,
            body: """
            笔记属于概念，不属于书、作者或日期。

            「读完某本书的感想」这种归属，在半年后就失效了。
            概念归属不会失效。这也是[[笔记应该原子化]]的另一面。
            """
        ),
        Seed(
            title: "笔记应该密集链接",
            status: .evergreen,
            body: """
            建链接的成本必须接近零，链接才会真的发生。 #笔记方法

            这是本产品要做自动连接的全部理由：[[未链接提及是低成本的连接来源]]，
            [[语义近邻只能作为建议]]。

            与[[联想式组织优于层级分类]]一致。写完之后不做每日回顾能激活沉睡的笔记，图就会慢慢冷掉。
            """
        ),
        Seed(
            title: "联想式组织优于层级分类",
            status: .budding,
            body: """
            层级分类要求每条笔记属于唯一父节点。真实的概念不满足这个约束。

            用图代替树。前提是[[笔记应该密集链接]]，否则图会碎成孤岛。
            """
        ),
        Seed(
            title: "笔记标题应当写成断言句",
            status: .evergreen,
            body: """
            标题写成「稀疏重复优于集中突击」，就能在别的笔记正文里当作句子使用。 #写作
            机器因此能定位它，连接才能自动成立。

            这是[[笔记应该以概念为中心]]的可执行形式，
            也是[[未链接提及是低成本的连接来源]]的前提。
            """
        ),
        Seed(
            title: "未链接提及是低成本的连接来源",
            status: .budding,
            body: """
            正文里出现的已有标题，可以直接变成引用。用户不需要重新想一次。

            比[[语义近邻只能作为建议]]可靠得多，因为它是字符串精确匹配，不是推测。
            前提仍是[[笔记标题应当写成断言句]]。
            """
        ),
        Seed(
            title: "语义近邻只能作为建议",
            status: .seedling,
            body: """
            向量相似度会误报。本机实测中，无关句与相关句的相似度只差 0.005。

            因此这一层永远不进正文、不进主图，只出现在侧栏。
            这是[[笔记应该密集链接]]里「硬连接与软连接分离」的来源。
            """
        ),
        Seed(
            title: "常绿笔记会随时间累积价值",
            status: .evergreen,
            body: """
            临时笔记写完就死。常绿笔记每被引用一次就多一层上下文。

            前提是[[笔记应该原子化]]与[[笔记应该密集链接]]。
            """
        ),
        Seed(
            title: "反向链接需要带上下文片段",
            status: .budding,
            body: """
            只给来源标题没有用。用户需要看到「在什么语境下被引用」。

            这与[[常绿笔记会随时间累积价值]]直接相关：上下文是价值本身。
            """
        ),
        Seed(
            title: "概念重复会导致知识分裂",
            status: .budding,
            body: """
            同一条概念被写成两条笔记，引用就分散到两处，两处都不完整。

            因此新建笔记时必须查重。与[[笔记应该以概念为中心]]配套。
            """
        ),
        Seed(
            title: "编辑器的手感决定写作频率",
            status: .seedling,
            body: """
            写作工具的核心指标不是功能数量，是每次开口的摩擦。

            中文输入是这条路径上最脆弱的一环，见[[中文输入是笔记应用的关键路径]]。

            另一条会影响频率的是笔记应该密集链接：链接越少，回来查东西的动力越小。
            """
        ),
        Seed(
            title: "中文输入是笔记应用的关键路径",
            status: .seedling,
            body: """
            中文输入法有组合期。组合期内任何文本重排、光标移动、属性重写都可能出错。 #工程

            结论：不走 Web 编辑器，用原生 NSTextView。
            这也是[[编辑器的手感决定写作频率]]的具体约束。
            """
        ),
        Seed(
            title: "每日回顾能激活沉睡的笔记",
            status: .seedling,
            body: """
            库里超过一半的笔记长期不被访问。它们不是没价值，是没入口。 #回顾

            入口来自[[笔记应该密集链接]]，也来自[[反向链接需要带上下文片段]]。
            """
        ),
        Seed(
            title: "冷启动阶段先跑通写作流程再谈连接质量",
            status: .seedling,
            body: """
            前两周只有几十条笔记，自动连接的收益还不明显。

            这时候先保证每天都写。连接密度是结果，不是前提。
            """
        ),
        // 代码高亮取证用：六种语言各一个块，围栏行本身不该上色（见批次 5 的截图验收）。
        Seed(
            title: "代码高亮取证",
            status: .evergreen,
            body: #"""
            六个块，六种词法。围栏行不上色，块内按语言上色。
            ```swift
            // 计数器
            struct Counter {
                let hits = 0x1F
                func bump(_ step: Int) -> Int { return hits + step }
            }
            ```
            ```js
            const label = "step // 不是注释";
            function bump(n) { return n * 1.5e-3; } // 真注释
            ```
            ```python
            def bump(step):
                """跨行
                字符串"""
                return step + 1  # 注释
            ```
            ```bash
            #!/bin/sh
            echo $#
            total=$((1 + 2))   # 注释
            ```
            ```json
            {"hits": 31, "ok": true, "label": "x"}
            ```
            ```latex
            \frac{a}{b} + \alpha = 0 % 注释
            ```
            """#
        ),
    ]

    /// 库为空时写入演示数据。返回写入条数。
    ///
    /// `requested` 与 `sandbox` 只给测试注入，生产一律走启动环境。
    @MainActor
    static func seedIfEmpty(_ app: AppState, requested: Bool? = nil, sandbox: DebugCapture.Sandbox? = nil) -> Int {
        guard requested ?? isRequested else { return 0 }
        // 播种前先判沙箱：库、vault、`SILVICS_NO_SYNC` 三样缺一不可（AGENTS.md
        // 「开发与测试不得污染生产数据」）。被拒就只打印原因，启动照常。
        let input = sandbox ?? DebugCapture.launchSandbox(app)
        if let reason = DebugCapture.sandboxCheck(
            databasePath: input.databasePath,
            vaultPath: input.vaultPath,
            noSync: input.noSync
        ) {
            print("[Silvics] 播种已跳过：\(reason)")
            return 0
        }
        guard app.summaries.isEmpty else { return 0 }

        var count = 0
        for seed in seeds {
            if let note = app.createNote(title: seed.title) {
                app.bodyDidChange(seed.body)
                app.flushPendingSave()
                if note.status != seed.status {
                    app.updateStatus(seed.status)
                }
                count += 1
            }
        }
        app.loadAll(selectFirst: true)
        seedJournals(app)
        seedClips(app)
        seedClipTags(app)
        app.loadAll(selectFirst: true)
        return count
    }

    /// 演示剪藏：三篇，覆盖已整理、待整理、已归档三种状态。
    /// 正文里故意写了 `[[...]]`，用来验证剪藏不产出引用边。
    @MainActor
    private static func seedClips(_ app: AppState) {
        let drafts: [ClipDraft] = [
            ClipDraft(
                url: "https://sspai.com/post/example-spacing",
                title: "间隔重复为什么有效",
                sourceTitle: "间隔重复为什么有效",
                site: "少数派",
                author: "张三",
                published: "2026-11-18",
                body: """
                间隔重复的核心不是「重复」，而是「在快忘记的时候复习」。
                集中突击能在短时间内堆出熟悉感，但熟悉感不等于可提取。

                文章提到 [[稀疏重复优于集中突击]]，但剪藏正文不解析引用。

                作者给出的实验数据：同样的总时长，分散到 8 天比集中在 1 天，
                30 天后的留存率高出约 20 个百分点。
                """,
                summary: "间隔重复的关键在复习时机，不在重复次数。相同总时长下，分散到多天的长期留存明显高于集中突击。文章用一组 30 天对照实验说明差异。",
                tags: ["学习方法", "记忆"],
                status: .read,
                aiState: .done,
                aiModel: "gpt-4o-mini"
            ),
            ClipDraft(
                url: "https://example.com/writing-tools",
                title: "写作工具如何影响写作频率",
                sourceTitle: "写作工具如何影响写作频率",
                site: "少数派",
                body: """
                工具的手感决定写作频率。启动慢、光标跳、预览延迟，都会让人少写一段。
                反过来，输入即渲染、没有保存按钮的工具，会让人更愿意随手记。

                这不是审美问题，是摩擦成本问题。
                """,
                summary: "",
                tags: [],
                status: .unread,
                aiState: .pending
            ),
            ClipDraft(
                url: "https://example.com/note-graph",
                title: "双向链接笔记的真实使用率",
                sourceTitle: "双向链接笔记的真实使用率",
                site: "少数派",
                body: """
                对 200 个双向链接笔记库的抽样显示，超过一半的链接只被创建过一次，
                从未在写作时被回看。链接数量不是目标，被回看才是。
                """,
                summary: "抽样 200 个双向链接笔记库，过半链接创建后从未被回看。链接数量本身没有价值，能在写作时被调用才有。",
                tags: ["笔记方法", "学习方法"],
                status: .archived,
                aiState: .done,
                aiModel: "gpt-4o-mini"
            ),
        ]
        for draft in drafts {
            _ = try? app.repo.createClip(draft)
        }
    }

    /// 仅取证：`SILVICS_CLIP_TAGS=<n>` 再造 n 篇剪藏，每篇挂一个不同标签。
    ///
    /// 复现 issue #66 的真实触发场景：剪藏标签多到侧栏「标签」区在默认窗口高度下溢出，
    /// 整栏出现滚动条。只在 DEBUG + `SILVICS_SEED=1` + 库为空时生效（由 `seedIfEmpty` 保证）。
    static var extraClipTagCount: Int {
        guard let raw = ProcessInfo.processInfo.environment["SILVICS_CLIP_TAGS"],
              let value = Int(raw), value > 0 else { return 0 }
        return min(value, clipTagNames.count)
    }

    /// 取证用的标签名。取真实剪藏里会出现的词，不用 `tag1` / `tag2`。
    static let clipTagNames = [
        "思维模型", "读书笔记", "产品设计", "工程实践", "写作方法", "时间管理",
        "认知科学", "行为经济", "决策", "复盘", "效率工具", "开源",
        "架构", "调试", "性能", "界面", "排版", "字体",
        "访谈", "演讲", "论文", "统计", "教育", "健康",
    ]

    @MainActor
    private static func seedClipTags(_ app: AppState) {
        let count = extraClipTagCount
        guard count > 0 else { return }
        for index in 0..<count {
            let tag = clipTagNames[index]
            let draft = ClipDraft(
                url: "https://example.com/tag-fixture-\(index + 1)",
                title: "标签取证剪藏 \(index + 1)",
                sourceTitle: "标签取证剪藏 \(index + 1)",
                site: "示例站",
                body: "仅取证用的剪藏正文，挂一个标签「\(tag)」，用来把侧栏的标签区撑长。",
                tags: [tag],
                status: .unread
            )
            _ = try? app.repo.createClip(draft)
        }
        print("[Silvics] seeded \(count) clip tag fixtures")
    }

    /// 演示日记：前两天 + 今天，未完成项按标题路径并进同名段（融合结果直接写进正文）。
    /// 只给截图取证用，不写模板文件（正文里的 `##` 模块标题直接生成）。
    @MainActor
    private static func seedJournals(_ app: AppState) {
        let today = JournalDate.today()
        let day1 = JournalDate.offset(today, by: -2)
        let day2 = JournalDate.offset(today, by: -1)
        let entries: [(date: String, body: String)] = [
            (day1, """
            ## 工作
            - [ ] 把日记接到界面上
            - [x] 补类型注册表
            ## 生活
            - [ ] 跑步 20 分钟
            """),
            (day2, """
            ## 工作
            - [ ] 写批次 6 的测试
            - [ ] 把日记接到界面上
            ## 生活
            - [ ] 买咖啡豆
            - [ ] 跑步 20 分钟
            """),
            (today, """
            ## 工作
            - [ ] 截图：日记列表、待办总览
            - [ ] 把日记接到界面上
            ## 生活
            - [ ] 买咖啡豆
            - [ ] 跑步 20 分钟
            - [x] 早睡

            今天重读 稀疏重复优于集中突击 的论证，集中突击只能短期见效。
            """),
        ]
        for entry in entries {
            guard app.openJournal(on: entry.date, using: []) != nil else { continue }
            app.bodyDidChange(entry.body)
            app.flushPendingSave()
        }
    }
}
#endif
