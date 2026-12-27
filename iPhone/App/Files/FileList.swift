import AVFoundation
import BackgroundTasks
import Photos
import SwiftUI

/// "Filter a file": a list of videos and recordings, each with its own settings. Copies are made one after the
/// other, also while the person does something else in Sukut. Originals are only read.
@MainActor @Observable final class FileList {
    static let shared = FileList()

    private(set) var items: [FileItem] = []
    /// The files that were put in line since saving began, and how many of them are through.
    private(set) var lined = 0
    private(set) var through = 0
    /// Called when the last copy in line is ready.
    @ObservationIgnored var onDone: (() -> Void)?
    @ObservationIgnored private var job: FileJob?
    /// One copy at a time, from the first look at the line until the copy has its place.
    @ObservationIgnored private var working = false
    @ObservationIgnored private var failures = 0
    /// iOS took back its permission while another app was in front. The next copy waits for the person.
    @ObservationIgnored private var held = false
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var awake = false
    @ObservationIgnored private let onward = CopyActivity()

    var saving: Bool { items.contains(where: \.busy) }
    /// The files a copy can be made of now.
    var open: [FileItem] { items.filter(\.open) }
    var copies: [FileItem] { items.filter { $0.state == .saved && $0.copy != nil } }
    /// Copies that would be lost with the list.
    var unshared: [FileItem] { items.filter { $0.copy != nil && !$0.shared } }
    var share: Double {
        let part = items.first { $0.state == .saving }?.progress ?? 0
        return min(1, (Double(through) + part) / Double(max(1, lined)))
    }

    private init() {
        items = CopyShelf.kept.map(FileItem.init(copy:))
        onward.ended = { [weak self] in self?.held = UIApplication.shared.applicationState == .background }
        read()
    }

    // The list

    @discardableResult func add(_ sources: [FileItem.Source]) -> [FileItem] {
        var there = Set(items.compactMap { item in if case .photos(let video) = item.source { video.localIdentifier } else { nil } })
        let new = sources.compactMap { source -> FileItem? in
            if case .photos(let video) = source, !there.insert(video.localIdentifier).inserted { return nil }
            return FileItem(source, choice: FileChoice(.shared))
        }
        items += new
        read()
        return new
    }

    func remove(_ item: FileItem) {
        guard let place = items.firstIndex(where: { $0 === item }) else { return }
        leave(item)
        items.remove(at: place)
        item.discard()
        settle()
    }

    func clear() {
        let all = items
        items = []
        all.forEach { leave($0); $0.discard() }
        settle()
    }

    func useForAll(_ choice: FileChoice) { for item in items { item.choose(choice) } }

    /// Finds the length and a small picture, one file at a time.
    private func read() {
        guard reading == nil else { return }
        reading = Task {
            while let item = items.first(where: { !$0.looked }) {
                item.looked = true
                if case .photos(let video) = item.source { item.picture = await Self.picture(of: video); continue }
                do {
                    guard let asset = item.source == nil ? item.copy.map({ AVURLAsset(url: $0) }) : try await item.recording(Fetch()) else { continue }
                    let (length, tracks, locked, playable) = try await asset.load(.duration, .tracks, .hasProtectedContent, .isPlayable)
                    if locked { throw FileProblem.protected }
                    guard playable, length.isNumeric, length.seconds > 0 else { throw FileProblem.unreadable }
                    guard tracks.contains(where: { $0.mediaType == .audio }) else { throw FileProblem.noSound }
                    let shown = tracks.contains { $0.mediaType == .video }
                    item.learn(length: length.seconds, picture: shown)
                    if shown { item.picture = await Self.picture(of: asset, length: length.seconds) }
                } catch {
                    if item.source != nil, !item.busy { item.fail((error as? FileProblem) ?? .unreadable) }
                }
            }
            reading = nil
        }
    }

    private static func picture(of asset: AVAsset, length: Double) async -> UIImage? {
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 300, height: 300)
        // The first picture is often black.
        return (try? await maker.image(at: CMTime(seconds: min(3, length / 10), preferredTimescale: 600)).image).map { UIImage(cgImage: $0) }
    }
    private static func picture(of video: PHAsset) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        return await withCheckedContinuation { go in
            PHImageManager.default().requestImage(for: video, targetSize: CGSize(width: 300, height: 300), contentMode: .aspectFill, options: options) { image, _ in go.resume(returning: image) }
        }
    }

    // Copies

    func filter(_ chosen: [FileItem]) {
        let next = chosen.filter(\.open)
        guard !next.isEmpty else { return }
        next.forEach { $0.wait() }
        lined += next.count
        if !awake {
            awake = true
            Awake.begin()
            onward.begin()
        }
        work()
    }

    private func work() {
        guard !working else { return }
        guard items.contains(where: { $0.state == .waiting }) else { return settle() }
        working = true
        Task {
            defer { working = false; work() }
            if held { await Self.inFront(); held = false }
            guard let item = items.first(where: { $0.state == .waiting }) else { return }
            item.begin()
            var made = await copy(of: item)
            // The step that iOS ended while another app was in front gets a second chance.
            if case .failure(let problem) = made.result, problem == .saveFailed || problem == .unreadable, made.left, item.state == .saving {
                await Self.inFront()
                if item.state == .saving { made = await copy(of: item) }
            }
            if case .success(let place) = made.result, item.state != .saving { try? FileManager.default.removeItem(at: place) }
            if item.state == .saving, items.contains(where: { $0 === item }) {
                switch made.result {
                case .success(let place): do { try item.finish(place) } catch { failures += 1; item.fail((error as? FileProblem) ?? .saveFailed) }
                case .failure(.cancelled): item.stop()
                case .failure(let problem): failures += 1; item.fail(problem)
                }
                through += 1
            }
            onward.show(through, of: lined, share: share)
        }
    }

    private func copy(of item: FileItem) async -> (result: Result<URL, FileProblem>, left: Bool) {
        let job = FileJob(item)
        self.job = job
        defer { self.job = nil }
        let watch = Task { while !Task.isCancelled { onward.show(through, of: lined, share: share); try? await Task.sleep(for: .seconds(1)) } }
        defer { watch.cancel() }
        do { return (.success(try await job.run()), job.leftMeanwhile) } catch { return (.failure((error as? FileProblem) ?? .saveFailed), job.leftMeanwhile) }
    }

    private static func inFront() async {
        while UIApplication.shared.applicationState != .active { try? await Task.sleep(for: .milliseconds(300)) }
    }

    func stop(_ chosen: [FileItem]) {
        chosen.forEach(leave)
        settle()
    }

    private func leave(_ item: FileItem) {
        guard item.busy else { return }
        item.stop()
        if lined > through { lined -= 1 }
        if job?.item === item { job?.stop() }
    }

    /// Nothing is in line any more.
    private func settle() {
        guard !saving, awake else { return }
        awake = false
        Awake.end()
        let finished = through > failures
        onward.end(success: finished && failures == 0)
        (lined, through, failures, held) = (0, 0, 0, false)
        if finished, !copies.isEmpty { onDone?() }
    }
}

/// Asks iOS to go on with the copies while another app is in front. iOS shows its own progress and a stop button.
/// Without its agreement the copies wait and go on when the person returns.
@MainActor final class CopyActivity {
    static let name = Bundle.main.bundleIdentifier! + ".copies"
    /// iOS or the person ended it from outside. iOS doesn't say which of them.
    var ended: () -> Void = {}
    private var task: BGContinuedProcessingTask?
    private var registered = false, wanted = false

    func begin() {
        wanted = true
        guard task == nil else { return }
        if !registered {
            registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.name, using: .main) { [weak self] task in
                MainActor.assumeIsolated { self?.start(task) }
            }
        }
        let request = BGContinuedProcessingTaskRequest(identifier: Self.name, title: Self.title, subtitle: L("Your originals are safe", "ملفاتك الأصلية محفوظة"))
        request.strategy = .fail
        try? BGTaskScheduler.shared.submit(request)  // iOS may refuse. Then copies only go on while Sukut is open
    }
    private static let title = L("Filtering your files", "جارٍ ترشيح ملفاتك")

    private func start(_ given: BGTask) {
        guard let given = given as? BGContinuedProcessingTask, wanted else { return given.setTaskCompleted(success: true) }
        task = given
        given.progress.totalUnitCount = 1000
        given.expirationHandler = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.task === given else { return }
                self.task = nil
                given.setTaskCompleted(success: false)
                self.ended()
            } }
        }
    }
    func show(_ through: Int, of lined: Int, share: Double) {
        guard let task, lined > 0 else { return }
        task.progress.completedUnitCount = Int64(min(0.99, share) * 1000)
        if lined > 1 { task.updateTitle(Self.title, subtitle: L("\(min(through + 1, lined)) of \(lined)", "\(min(through + 1, lined)) من \(lined)")) }
    }
    func end(success: Bool) {
        wanted = false
        guard let task else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.name) }
        task.progress.completedUnitCount = task.progress.totalUnitCount
        task.setTaskCompleted(success: success)
        self.task = nil
    }
}
