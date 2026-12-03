import Foundation
import GRDB

/// 数据库句柄与迁移。
final class AppDatabase {
    let writer: any DatabaseWriter
    /// 磁盘库的文件位置。内存库为 `nil`。
    let fileURL: URL?

    init(_ writer: any DatabaseWriter, fileURL: URL? = nil) throws {
        self.writer = writer
        self.fileURL = fileURL
        try Self.migrator.migrate(writer)
    }

    var reader: any DatabaseReader { writer }

    // MARK: - 位置

    /// `~/Library/Application Support/Silvics/silvics.sqlite`
    static func defaultDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = base.appendingPathComponent("Silvics", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func makeOnDisk() throws -> AppDatabase {
        #if DEBUG
        // 仅 DEBUG：`SILVICS_DB=<路径>` 换库。离屏取证要一份不掺本机真库的数据，
        // 也不该把演示笔记写进用户库。不设这个变量时行为与原来一致。
        if let raw = ProcessInfo.processInfo.environment["SILVICS_DB"],
           !raw.trimmingCharacters(in: .whitespaces).isEmpty {
            let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            return try makeOnDisk(at: url)
        }
        #endif
        let url = try defaultDirectory().appendingPathComponent("silvics.sqlite")
        return try makeOnDisk(at: url)
    }

    /// 指定路径打开磁盘库。演练用，避免碰用户目录。
    static func makeOnDisk(at url: URL) throws -> AppDatabase {
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.journalMode = .wal
        config.busyMode = .timeout(5)
        let queue = try DatabaseQueue(path: url.path, configuration: config)
        return try AppDatabase(queue, fileURL: url)
    }

    static func makeInMemory() throws -> AppDatabase {
        var config = Configuration()
        config.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: config)
        return try AppDatabase(queue)
    }

    // MARK: - 迁移

    private static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()

        m.registerMigration("v1") { db in
            // 笔记本体。正文 = 唯一真相。
            try db.execute(sql: """
                CREATE TABLE note (
                  id        TEXT PRIMARY KEY,
                  title     TEXT NOT NULL,
                  titleKey  TEXT NOT NULL,
                  body      TEXT NOT NULL,
                  status    TEXT NOT NULL DEFAULT 'seedling',
                  createdAt INTEGER NOT NULL,
                  updatedAt INTEGER NOT NULL,
                  bodyHash  TEXT NOT NULL
                )
                """)
            try db.execute(sql: "CREATE UNIQUE INDEX idx_note_titleKey ON note(titleKey)")
            try db.execute(sql: "CREATE INDEX idx_note_updatedAt ON note(updatedAt DESC)")

            // 别名。P2 使用，P1 建表占位。
            try db.execute(sql: """
                CREATE TABLE alias (
                  noteId TEXT NOT NULL REFERENCES note(id) ON DELETE CASCADE,
                  name   TEXT NOT NULL,
                  nameKey TEXT NOT NULL,
                  PRIMARY KEY (noteId, name)
                )
                """)
            try db.execute(sql: "CREATE INDEX idx_alias_nameKey ON alias(nameKey)")

            // 标签。
            try db.execute(sql: """
                CREATE TABLE tag (
                  noteId TEXT NOT NULL REFERENCES note(id) ON DELETE CASCADE,
                  name   TEXT NOT NULL,
                  PRIMARY KEY (noteId, name)
                )
                """)

            // 引用边。索引，可从正文全量重建。
            try db.execute(sql: """
                CREATE TABLE link (
                  id          INTEGER PRIMARY KEY AUTOINCREMENT,
                  fromId      TEXT NOT NULL REFERENCES note(id) ON DELETE CASCADE,
                  toId        TEXT REFERENCES note(id) ON DELETE SET NULL,
                  rawTarget   TEXT NOT NULL,
                  displayText TEXT NOT NULL,
                  anchor      TEXT,
                  location    INTEGER NOT NULL,
                  length      INTEGER NOT NULL,
                  status      TEXT NOT NULL
                )
                """)
            try db.execute(sql: "CREATE INDEX idx_link_fromId ON link(fromId)")
            try db.execute(sql: "CREATE INDEX idx_link_toId ON link(toId)")

            // 未链接提及。P2 使用。
            try db.execute(sql: """
                CREATE TABLE mention (
                  id        INTEGER PRIMARY KEY AUTOINCREMENT,
                  noteId    TEXT NOT NULL REFERENCES note(id) ON DELETE CASCADE,
                  targetId  TEXT NOT NULL REFERENCES note(id) ON DELETE CASCADE,
                  location  INTEGER NOT NULL,
                  length    INTEGER NOT NULL,
                  kind      TEXT NOT NULL,
                  dismissed INTEGER NOT NULL DEFAULT 0
                )
                """)
            try db.execute(sql: "CREATE INDEX idx_mention_noteId ON mention(noteId)")

            // 全文搜索。trigram 分词器支持中文子串，已实测。
            try db.execute(sql: """
                CREATE VIRTUAL TABLE note_fts USING fts5(
                  title,
                  body,
                  tokenize='trigram'
                )
                """)

            // 元信息：上次重建索引时间等。
            try db.execute(sql: """
                CREATE TABLE meta (
                  key   TEXT PRIMARY KEY,
                  value TEXT NOT NULL
                )
                """)
        }

        // v2：笔记类型与类型段。老库直接补默认值，旧 vault 读进来 type 缺省为 note。
        m.registerMigration("v2") { db in
            try db.execute(sql: "ALTER TABLE note ADD COLUMN type TEXT NOT NULL DEFAULT 'note'")
            try db.execute(sql: "ALTER TABLE note ADD COLUMN meta TEXT NOT NULL DEFAULT '{}'")
            try db.execute(sql: "ALTER TABLE note ADD COLUMN extra TEXT NOT NULL DEFAULT '{}'")
            try db.execute(sql: "CREATE INDEX idx_note_type ON note(type)")
        }

        // v3：标签独立存储。剪藏的标签来自 AI，不写进正文，所以需要单独一列。
        // 其他类型的标签仍从正文扫，这一列留空。
        m.registerMigration("v3") { db in
            try db.execute(sql: "ALTER TABLE note ADD COLUMN tags TEXT NOT NULL DEFAULT '[]'")
            try db.execute(sql: "CREATE INDEX idx_note_tags ON note(tags)")
        }

        return m
    }
}
