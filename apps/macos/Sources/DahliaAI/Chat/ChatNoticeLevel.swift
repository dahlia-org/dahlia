package enum ChatNoticeLevel: String, Sendable {
    case info
    case warning
    case error

    package var symbol: String {
        switch self {
        case .info: "info.circle"
        case .warning: "exclamationmark.circle"
        case .error: "xmark.circle"
        }
    }
}
