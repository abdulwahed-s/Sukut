import AVFoundation
import Photos
import SwiftUI

/// The engine owns the player and its audio mix for the entire presentation, including full screen and PiP.
@MainActor @Observable final class VideoModel {
    enum Source { case photos(PHAsset), file(URL) }

    @ObservationIgnored let video = SukutVideo(engineFolder: Bundle.main.resourceURL!.appendingPathComponent("engine").path)
    let title: String
    private(set) var state = SoundState.waiting
    private(set) var problem: String?
    private(set) var fetching: Double?
    private(set) var ready = false
    private(set) var saving: Double?
    private(set) var cancelling = false
    /// The finished copy, until the person has saved it or closes the video.
    private(set) var copy: URL?
    /// The sound the copy was made with.
    private var made: [Int32] = []
    private var sound: [Int32] { let levels = Sukut.shared.levels; return [levels.voice, levels.music, levels.background] }
    /// It still sounds like the video does now.
    var copyFits: Bool { copy != nil && made == sound }
    private(set) var saveProblem: String?
    private(set) var completed = false
    @ObservationIgnored var onSaved: (() -> Void)?
    @ObservationIgnored private let source: Source
    @ObservationIgnored private var request: PHImageRequestID?
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var autoplay = true
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var playback: NSKeyValueObservation?
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var awake = false

    init(source: Source) {
        self.source = source
        switch source {
        case .file(let url): title = url.deletingPathExtension().lastPathComponent
        case .photos(let asset):
            title = asset.creationDate?.formatted(.dateTime.day().month(.abbreviated).year().locale(shownLocale)) ?? L("Video", "فيديو")
        }
        video.onState = { [weak self] _ in self?.show() }
        follow()
        Sukut.shared.listen(self) { [weak self] in self?.follow() }
    }

    private func follow() {
        let sukut = Sukut.shared, levels = sukut.levels
        video.setLevels(voice: levels.voice, music: levels.music, background: levels.background)
        if video.isOn != sukut.isOn { video.isOn = sukut.isOn }
        show()
    }

    private func show() {
        guard !closed, problem == nil else { return }
        let next: SoundState
        if video.state == .silent { next = .silent }
        else if !video.isOn { next = .off }
        else if !ready { next = .waiting }
        else if video.state == .failed { next = .unfiltered }
        else if video.player.timeControlStatus == .paused { next = .idle }
        else if video.player.timeControlStatus != .playing || settling != nil || video.state == .ready { next = .waiting }
        else { next = SoundState(video.state) }
        if state != next { state = next }
    }

    /// The engine samples the tap every 200 ms. Its last reading belongs to the old playhead.
    private func jumped() {
        settling?.cancel()
        settling = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            self?.settling = nil
            self?.show()
        }
        show()
    }

    private func observe(_ name: Notification.Name, object: AnyObject? = nil,
                         action: @escaping @MainActor (VideoModel, Notification) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { if let self, !self.closed { action(self, note) } }
        })
    }

    func load() {
        observe(AVAudioSession.interruptionNotification) { model, note in
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                model.pause()
            }
        }
        observe(AVAudioSession.routeChangeNotification) { model, note in
            if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                model.pause()
            }
        }
        // Never start a late iCloud download playing behind another app. AVKit manages ongoing PiP.
        observe(UIApplication.didEnterBackgroundNotification) { model, _ in model.autoplay = false }
        observe(UIApplication.didBecomeActiveNotification) { model, _ in model.show() }
        switch source {
        case .file(let url):
            open(AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]))
        case .photos(let asset):
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.progressHandler = { [weak self] part, _, _, _ in
                DispatchQueue.main.async { if self?.request != nil { self?.fetching = part } }
            }
            request = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { [weak self] found, _, _ in
                nonisolated(unsafe) let found = found
                DispatchQueue.main.async {
                    guard let self, !self.closed else { return }
                    self.request = nil
                    self.fetching = nil
                    if let found { self.open(found) }
                    else {
                        self.problem = L("Couldn’t load this video. If it’s in iCloud, check your connection and try again.",
                                         "تعذّر تحميل الفيديو. إذا كان في iCloud، فتحقّق من اتصالك وحاول مجددًا.")
                    }
                }
            }
        }
    }

    private func pause() {
        autoplay = false
        video.player.pause()
        show()
    }

    private func open(_ asset: AVAsset) {
        video.open(asset) { [weak self] error in
            guard let self, !self.closed else { return }
            if let error { self.problem = Self.reason(error); return }
            let player = self.video.player
            self.observe(AVPlayerItem.timeJumpedNotification, object: player.currentItem) { model, _ in model.jumped() }
            self.observe(AVPlayerItem.failedToPlayToEndTimeNotification, object: player.currentItem) { model, _ in
                model.pause()
                model.problem = L("Playback stopped. Try opening the file again.", "توقّف التشغيل. حاول فتح الملف مجددًا.")
            }
            self.playback = player.observe(\.timeControlStatus) { [weak self] _, _ in
                DispatchQueue.main.async { self?.show() }
            }
            self.ready = true
            if self.autoplay { player.play() }
            self.show()
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        Sukut.shared.listen(self, nil)
        settling?.cancel()
        playback = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        if let request { PHImageManager.default().cancelImageRequest(request); self.request = nil }
        cancelSave()
        restoreIdleTimer()
        discardCopy()
        video.close()
        // The Files picker uses asCopy. Never delete a URL outside our temporary directory.
        let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        if case .file(let url) = source, url.resolvingSymlinksInPath().path.hasPrefix(temp + "/") {
            try? FileManager.default.removeItem(at: url)
        }
    }

    var canSave: Bool { ready && problem == nil && state != .silent && !state.staysMuted && !copyFits && saving == nil }

    /// The engine snapshots the mix on entry. Only an explicit request creates a file.
    func save() {
        guard canSave, !closed else { return }
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("Sukut-\(UUID().uuidString.prefix(8))").appendingPathExtension(video.saveExtension)
        let sound = sound
        saving = 0
        completed = false
        saveProblem = nil
        awake = true
        Awake.begin()
        video.save(to: place, progress: { [weak self] part in
            if let self, !self.closed, !self.cancelling { self.saving = part }
        }) { [weak self] error in
            guard let self, !self.closed else { try? FileManager.default.removeItem(at: place); return }
            self.restoreIdleTimer()
            self.saving = nil
            defer { self.cancelling = false }
            if self.cancelling || error != nil {
                try? FileManager.default.removeItem(at: place)
                if let error, !self.cancelling { self.saveProblem = Self.saveReason(error) }
            } else {
                self.discardCopy()  // an earlier one goes only now
                self.copy = place
                self.made = sound
                self.onSaved?()
            }
        }
    }

    private func restoreIdleTimer() {
        if awake { Awake.end() }
        awake = false
    }

    func cancelSave() {
        guard saving != nil else { return }
        cancelling = true
        video.cancelSave()
    }

    func discardCopy() {
        if let copy { try? FileManager.default.removeItem(at: copy) }
        copy = nil
    }
    /// After the share sheet. A copy that isn't certainly saved stays.
    func shared(_ type: UIActivity.ActivityType?, done: Bool, error: Error?) {
        if let error { saveProblem = Self.saveReason(error) }
        guard done, error == nil, type?.savesFiles == true else { return }
        discardCopy()
        completed = true
    }

    func forgetSaveProblem() { saveProblem = nil }

    private static func saveReason(_ error: Error) -> String {
        let cause = error as NSError
        if cause.domain == AVFoundationErrorDomain && cause.code == AVError.diskFull.rawValue ||
           cause.domain == NSCocoaErrorDomain && cause.code == NSFileWriteOutOfSpaceError ||
           cause.domain == NSPOSIXErrorDomain && cause.code == ENOSPC {
            return L("There isn’t enough space. Free up some storage and try again.", "لا توجد مساحة كافية. أفرغ بعض مساحة التخزين وحاول مجددًا.")
        }
        if let nested = cause.userInfo[NSUnderlyingErrorKey] as? NSError { return saveReason(nested) }
        return L("Check the available storage and try again. The original is unchanged.", "تحقّق من مساحة التخزين المتاحة وحاول مجددًا. لم يتغيّر الملف الأصلي.")
    }

    private static func reason(_ error: Error) -> String {
        switch (error as? SukutVideoError)?.code {
        case .protected: return L("This file is copy-protected, so Sukut can’t filter it or play it here.", "هذا الملف محمي من النسخ، فلا يستطيع سُكوت ترشيحه أو تشغيله هنا.")
        case .engine: return L("Sukut couldn’t prepare the sound. Try opening the file again.", "تعذّر على سُكوت تجهيز الصوت. حاول فتح الملف مجددًا.")
        default: return L("Sukut can’t open this file. Try an MP4, MOV, M4A or MP3 file.", "لا يستطيع سُكوت فتح هذا الملف. جرّب ملف \(isolated("MP4")) أو \(isolated("MOV")) أو \(isolated("M4A")) أو \(isolated("MP3")).")
        }
    }
}
