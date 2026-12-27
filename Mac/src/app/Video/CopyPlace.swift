import Foundation

// Read fresh metadata rather than cached URL resource values after a long export.
struct VideoFileStamp: Equatable {
    let device: dev_t
    let inode: ino_t
    let seconds: Int
    let nanoseconds: Int

    init?(_ url: URL) {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        device = info.st_dev
        inode = info.st_ino
        seconds = info.st_ctimespec.tv_sec
        nanoseconds = info.st_ctimespec.tv_nsec
    }

    func sameFile(as other: Self?) -> Bool {
        device == other?.device && inode == other?.inode
    }
}

/// Tells whether it is still the same file with the same content. Opening, tagging or moving it changes nothing here.
struct FileMark: Codable, Equatable {
    let inode: UInt64
    let size: Int64
    let seconds: Int
    let nanoseconds: Int

    init?(_ url: URL) {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        inode = info.st_ino
        size = info.st_size
        seconds = info.st_mtimespec.tv_sec
        nanoseconds = info.st_mtimespec.tv_nsec
    }

    /// Some disks number their files anew when they are connected again.
    func sameContent(as other: Self?) -> Bool {
        size == other?.size && seconds == other?.seconds && nanoseconds == other?.nanoseconds
    }
}

/// Where filtered copies are made and how they get their name. Shared by the player and the file list.
enum CopyPlace {
    /// "Lecture.mp4" becomes "Lecture – Sukut".
    static func name(for original: URL) -> String {
        let ending = " – " + L("Core", "Sukut")
        var stem = original.deletingPathExtension().lastPathComponent
        if stem.hasSuffix(ending) { stem.removeLast(ending.count) }
        return (stem.isEmpty ? L("Core", "Sukut") : stem) + ending
    }

    /// A name in the folder that nothing uses yet: "Lecture – Sukut.mov", then "Lecture – Sukut (2).mov".
    static func free(in folder: URL, for original: URL, ending: String) -> URL {
        let stem = name(for: original)
        var number = 1
        while true {
            let file = folder.appendingPathComponent(stem + (number == 1 ? "" : " (\(number))") + "." + ending)
            var info = stat()
            if lstat(file.path, &info) != 0 { return file }
            number += 1
        }
    }

    /// The place and the file behind it. Two files are the same when they share one of them.
    static func identities(_ url: URL) -> [String] {
        let place = url.resolvingSymlinksInPath().standardizedFileURL.path
        return VideoFileStamp(url).map { [place, "\($0.device):\($0.inode)"] } ?? [place]
    }

    static func same(_ a: URL, _ b: URL) -> Bool {
        if a.resolvingSymlinksInPath().standardizedFileURL == b.resolvingSymlinksInPath().standardizedFileURL { return true }
        // Also hard links, and names that differ only in case.
        guard let stamp = VideoFileStamp(a) else { return false }
        return stamp.sameFile(as: VideoFileStamp(b))
    }

    /// A private folder on the target's volume, so publishing the finished copy is one step.
    static func stage(for target: URL) throws -> URL {
        let folder = target.deletingLastPathComponent().appendingPathComponent(".sukut-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        note { $0[folder.path] = VideoFileStamp(folder).map { String($0.inode) } }
        return folder
    }

    static func discard(_ folder: URL) {
        note {
            if let made = $0.removeValue(forKey: folder.path) { sweep(folder, made) }
        }
    }

    /// Removes what a crash or a forced quit left behind. Only folders that `stage` made.
    static func cleanUp() {
        note {
            for (path, made) in $0 {
                let folder = URL(fileURLWithPath: path), name = folder.lastPathComponent
                guard name.hasPrefix(".sukut-"), UUID(uuidString: String(name.dropFirst(7))) != nil else { continue }
                sweep(folder, made)
            }
            $0 = [:]
        }
    }

    /// Removes the unfinished copy and its folder, and never anything else that may be there by now.
    private static func sweep(_ folder: URL, _ made: String) {
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, String(info.st_ino) == made else { return }
        for name in ["copy.mov", "copy.m4a"] {
            unlink(folder.appendingPathComponent(name).path)
            unlink(folder.appendingPathComponent("._" + name).path)
        }
        rmdir(folder.path)
    }

    // Each folder with its number on the disk, so another one with the same name is left alone.
    private static func note(_ change: (inout [String: String]) -> Void) {
        var paths = UserDefaults.standard.dictionary(forKey: "unfinishedCopies") as? [String: String] ?? [:]
        change(&paths)
        if paths.isEmpty { UserDefaults.standard.removeObject(forKey: "unfinishedCopies") }
        else { UserDefaults.standard.set(paths, forKey: "unfinishedCopies") }
    }

    // A new name must never replace a file that appeared meanwhile. exFAT, common
    // on USB drives, has no exclusive rename. Claim the name with an empty file
    // first, which fails if it exists, then replace only that file.
    static func publish(_ staged: URL, to target: URL, replacing: Bool) -> Bool {
        if replacing { return rename(staged.path, target.path) == 0 }
        if renamex_np(staged.path, target.path, UInt32(RENAME_EXCL)) == 0 { return true }
        guard errno == ENOTSUP else { return false }
        let claim = Darwin.open(target.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0o644)
        guard claim >= 0 else { return false }
        defer { Darwin.close(claim) }
        if rename(staged.path, target.path) == 0 { return true }
        // Remove only our own empty file, never one that took its place.
        var ours = stat(), now = stat()
        if fstat(claim, &ours) == 0, lstat(target.path, &now) == 0,
           ours.st_dev == now.st_dev, ours.st_ino == now.st_ino, now.st_size == 0 { unlink(target.path) }
        return false
    }
}
