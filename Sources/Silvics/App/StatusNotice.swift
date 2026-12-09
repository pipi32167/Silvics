import Foundation

/// 底部提示的级别。决定图标、颜色，以及自动消失的时长。
///
/// 级别由产生提示的那一处显式给出（`AppState.notify(_:level:)`），不从文案反推：
/// 同一句话换个上下文含义就变了（「昨天的日记没有未完成项」是前置条件，不是成功）。
enum StatusLevel: String {
    case success
    case info
    case warning
    case error

    /// 自动消失时长（秒）。越严重留得越久：成功 3.5 s、信息 4 s、警告 6 s、错误 8 s。
    var lifetime: TimeInterval {
        switch self {
        case .success: return 3.5
        case .info: return 4
        case .warning: return 6
        case .error: return 8
        }
    }
}

/// 一条底部提示：文案加级别。
///
/// `AppState` 里存成两半（`statusMessage` + `statusLevel`）：前者是既有界面与测试的读点，
/// 后者跟着它一起换。需要一次返回「文案 + 级别」的判断走这个类型（例如批量转换的结果）。
struct StatusNotice: Equatable {
    var text: String
    var level: StatusLevel
}
