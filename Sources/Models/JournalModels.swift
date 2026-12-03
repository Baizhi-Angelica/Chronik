import Foundation
import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case read
    case write
    case archive

    var id: String { rawValue }

    var indexLabel: String {
        switch self {
        case .read: return "01"
        case .write: return "02"
        case .archive: return "03"
        }
    }

    var title: String {
        switch self {
        case .read: return "首页"
        case .write: return "写作"
        case .archive: return "目录"
        }
    }

    var englishSubtitle: String {
        switch self {
        case .read: return "INDEX"
        case .write: return "COMPOSE"
        case .archive: return "ARCHIVE"
        }
    }
}

enum AppThemeMode: String, CaseIterable, Identifiable, Codable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "自动"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var iconName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var next: AppThemeMode {
        switch self {
        case .system: return .light
        case .light: return .dark
        case .dark: return .system
        }
    }
}

struct RepoConfig: Codable, Equatable {
    var owner: String = "Baizhi-Angelica"
    var repo: String = "Baizhi-Angelica.github.io"
    var branch: String = "main"
    var siteURLString: String = "https://baizhi-angelica.github.io/"

    var siteURL: URL {
        URL(string: siteURLString.trimmingCharacters(in: .whitespacesAndNewlines))
            ?? URL(string: "https://baizhi-angelica.github.io/")!
    }

    var repoDisplayName: String {
        "\(owner)/\(repo)"
    }

    var snapshotKey: String {
        "\(owner)/\(repo)@\(branch)"
    }
}

struct JournalImageRef: Identifiable, Equatable, Codable, Hashable {
    var id: UUID = UUID()
    var alt: String
    var url: String // e.g. /images/2026/IMG_0086.webp
}

struct JournalPostEntry: Identifiable, Equatable {
    var id: String { isoDate }
    var isoDate: String      // YYYY-MM-DD
    var year: Int
    var images: [JournalImageRef]
    var lead: String
    var body: String
    var rawSection: String   // original raw block so untouched posts remain byte-identical

    var displayDate: String {
        isoDate.replacingOccurrences(of: "-", with: "·")
    }

    var excerpt: String {
        let base = lead.isEmpty ? body : lead
        let cleaned = base.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.count <= 90 { return cleaned }
        return String(cleaned.prefix(90)) + "…"
    }
}

struct YearDocument: Equatable {
    var year: Int
    var filePath: String     // e.g. content/2026.md
    var preamble: String     // HTML comment + `# YYYY` before first `## YYYY-MM-DD`
    var posts: [JournalPostEntry]
}

struct ComposerPhoto: Identifiable, Equatable {
    enum Source: Equatable {
        case existing(remoteURL: String)
        case local(
            data: Data,
            suggestedExtension: String, // "heic" or "jpg"
            isHDRHEIC: Bool,
            pixelWidth: Int,
            pixelHeight: Int
        )
    }

    var id: UUID = UUID()
    var alt: String
    var source: Source
    var originalFileName: String?

    var isLocal: Bool {
        if case .local = source { return true }
        return false
    }

    var badgeText: String {
        switch source {
        case .existing(let remoteURL):
            let ext = (remoteURL as NSString).pathExtension.uppercased()
            return ext.isEmpty ? "已上线" : "已上线 · \(ext)"
        case .local(let data, let ext, let isHDRHEIC, let w, let h):
            let sizeText = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
            let kind = isHDRHEIC ? "HEIC · HDR" : ext.uppercased()
            if w > 0 && h > 0 {
                return "\(kind) · \(w)×\(h) · \(sizeText)"
            }
            return "\(kind) · \(sizeText)"
        }
    }
}

enum DeployState: Equatable {
    case idle
    case publishing(step: String)
    case deploying(commitSHA: String, statusLabel: String)
    case live(commitSHA: String)
    case failed(message: String)
}

struct ConnectedUser: Equatable {
    var login: String
    var name: String?
    var hasPushAccess: Bool
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}
