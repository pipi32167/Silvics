#if DEBUG
import Foundation

/// 测试进程的路径护栏：跑在 XCTest 里时，vault 与库一律落临时目录。
///
/// 测试宿主是完整 App：`AppState.init` 会 `healFromVault` 数 vault 里的笔记文件。
/// 本机 `~/Documents` 卡成 iCloud 占位目录时这一步挂在 `open()` 上，`xcodebuild test`
/// 报「test runner hung before establishing connection」，全量测试一条都跑不出来（issue #70）。
///
/// 所以测试进程里 vault 与库默认落本进程独立的临时目录，既不读也不写用户的真实 vault
/// 与真实库；显式 `SILVICS_DB` / `SILVICS_VAULT` 仍然优先（取证场景要用）。
///
/// 判定只此一处（`isRunningTests`）。仅 DEBUG：Release 下整个文件不编译。
enum TestEnvironment {

    /// 跑在 XCTest 里：测试宿主进程带 `XCTestConfigurationFilePath`。
    ///
    /// 只看变量在不在，不看值：Xcode 27 的 app 宿主测试里它是空串，带了空值的过滤就会漏判。
    static func isRunningTests(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
    }

    /// 本进程独有的临时根目录：`<临时目录>/silvics-tests-<pid>/`。
    ///
    /// `static let` 保证同一进程内每次调用都落在同一个目录；带 pid 是为了并发跑的
    /// 测试进程之间不共用库与 vault。
    static let defaultRoot = rootDirectory(processID: ProcessInfo.processInfo.processIdentifier)

    static func rootDirectory(processID: Int32) -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("silvics-tests-\(processID)", isDirectory: true)
    }

    /// vault 目录：显式 `SILVICS_VAULT` 优先，其次是测试进程的临时 vault。
    /// 都不适用时返回 `nil`，由调用方用设置里的目录（生产行为）。
    static func vaultURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        root: URL = defaultRoot
    ) -> URL? {
        if let explicit = url(environment["SILVICS_VAULT"]) { return explicit }
        guard isRunningTests(environment: environment) else { return nil }
        return root.appendingPathComponent("vault", isDirectory: true)
    }

    /// 库文件：显式 `SILVICS_DB` 优先，其次是测试进程的临时库。
    /// 都不适用时返回 `nil`，由调用方用默认位置（生产行为）。
    static func databaseURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        root: URL = defaultRoot
    ) -> URL? {
        if let explicit = url(environment["SILVICS_DB"]) { return explicit }
        guard isRunningTests(environment: environment) else { return nil }
        return root.appendingPathComponent("silvics.sqlite")
    }

    private static func url(_ raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
    }
}
#endif
