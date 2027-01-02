import Foundation

enum VideoPlaybackURL {
    static func parse(_ link: String) -> URL? {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }
}

/// 解析源列表：设置页直接显示具体服务名
enum VideoParseSource: String, CaseIterable, Identifiable {
    case official
    case officialHTML5
    case kipfel
    case bugpk
    case mir6

    var id: String { rawValue }

    /// 兼容旧版本保存的 "injahow"（它实际走的就是 Kipfel）
    static func resolve(_ storedValue: String) -> VideoParseSource {
        if let source = VideoParseSource(rawValue: storedValue) {
            return source
        }
        if storedValue == "injahow" {
            return .kipfel
        }
        return .official
    }

    var displayName: String {
        switch self {
        case .official:
            return NSLocalizedString("Player.analyzying-source.offical", comment: "Official analysis source")
        case .officialHTML5:
            return "官方 HTML5"
        case .kipfel:
            return "Kipfel"
        case .bugpk:
            return "BugPk"
        case .mir6:
            return "米人API"
        }
    }

    var isOfficial: Bool {
        self == .official || self == .officialHTML5
    }

    var isThirdParty: Bool {
        !isOfficial
    }
}
