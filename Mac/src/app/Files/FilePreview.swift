#if SUKUT_PREVIEW
import Foundation

@MainActor enum FilePreview {
    static let paths = UserDefaults.standard.string(forKey: "filesPreview")

    static func load(_ paths: String, into files: FileModel) {
        files.add(paths.split(separator: "|").map { URL(fileURLWithPath: String($0)) })
        guard let item = files.current, let state = UserDefaults.standard.string(forKey: "filesState") else { return }
        Task {
            while files.opening && files.current === item { try? await Task.sleep(for: .milliseconds(20)) }
            guard files.current === item, files.ready else { return }
            switch state {
            case "waiting":
                item.state = .waiting
                files.lined = 1
            case "saving":
                item.state = .saving
                item.progress = 0.43
                for other in files.items.dropFirst().prefix(2) where !other.unreadable { other.state = .waiting }
                files.lined = files.items.filter(\.busy).count
            case "saved": item.state = .saved
            case "failed":
                item.fail(FileProblem.saveFailed.text)
                files.folder = item.url.deletingLastPathComponent()
            case "trim": files.trim(start: 1, end: max(2, floor(item.length) - 1))
            case "original": files.hear(original: true)
            case "custom", "advanced":
                files.choose {
                    $0.mode = .customMix
                    $0.advanced = state == "advanced"
                    $0.louder = true
                }
            default: break
            }
        }
    }
}
#endif
