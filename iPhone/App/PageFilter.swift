import AVFoundation
import WebKit

/// Removes music from the sound of web pages. This is the whole connection between a WKWebView and the Sukut engine.
///
///     let filter = PageFilter()
///     filter.attach(to: configuration)      // before creating the web view
///     let web = WKWebView(frame: .zero, configuration: configuration)
///     filter.web = web
///     filter.onState = { state in ... }     // show it to the person
///     filter.setMode(.strict)
///     filter.setOn(false)                   // the page's own sound returns
///
/// Filtering starts by itself on every page. `filter.js` does the work inside the page.
/// Sound stays on the phone. Nothing is logged or kept.
final class PageFilter: NSObject, WKScriptMessageHandlerWithReply {
    enum Mode: Int { case music = 1, custom, strict }
    enum State: String {
        case off, idle, waiting, filtering
        /// These sounds cannot be filtered, so they stay muted.
        case protected, format, unreadable, silent, engine
        var staysMuted: Bool { [.protected, .format, .unreadable, .engine].contains(self) }
    }

    weak var web: WKWebView?
    var onState: ((State) -> Void)?
    private(set) var isOn = true
    private(set) var mode = Mode.music
    /// Background level for Custom Mix, from -20 to +10 dB.
    private(set) var background = 0
    private let engine = FilterEngine()
    private var frames: [WKFrameInfo] = []

    func attach(to configuration: WKWebViewConfiguration) {
        guard let url = Bundle.main.url(forResource: "filter", withExtension: "js"), let script = try? String(contentsOf: url, encoding: .utf8) else {
            fatalError("filter.js is missing from the app")
        }
        configuration.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "sukut")
        configuration.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        try? AVAudioSession.sharedInstance().setCategory(.playback)
    }

    func setOn(_ on: Bool) {
        isOn = on
        runEverywhere("window.__sukut && __sukut.set(\(on))")
        onState?(on ? .idle : .off)
    }

    func setMode(_ mode: Mode, background: Int = 0) {
        self.mode = mode
        self.background = max(-20, min(10, background))
        engine.setLevels(voice: levels.voice, music: levels.music, background: levels.background)
        runEverywhere("window.__sukut && __sukut.refresh()")
    }

    /// The current mode as engine levels in decibels, for `SukutVideo`.
    var levels: (voice: Int, music: Int, background: Int) { (0, -100, mode == .strict ? -100 : mode == .custom ? background : 0) }

    /// Average work for 20 ms of sound, in milliseconds. Above 20 the phone cannot keep up.
    var workPer20ms: Double { engine.average }

    private func runEverywhere(_ script: String) {
        for frame in frames { web?.evaluateJavaScript(script, in: frame, in: .page, completionHandler: nil) }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any], let op = body["op"] as? String else { return replyHandler(nil, "bad message") }
        let id = body["id"] as? String ?? ""
        let answer: @Sendable (Result<[String: Any], Error>) -> Void = { result in
            // Only plain JSON values are inside.
            nonisolated(unsafe) let result = result
            DispatchQueue.main.async {
                switch result {
                case .success(let value): replyHandler(value, nil)
                case .failure(let error): replyHandler(nil, error.localizedDescription)
                }
            }
        }
        switch op {
        case "hello":
            if message.frameInfo.isMainFrame { frames.removeAll() }
            frames.append(message.frameInfo)
            replyHandler(["on": isOn], nil)
        case "state":
            if let state = State(rawValue: body["state"] as? String ?? ""), message.frameInfo.isMainFrame || state != .idle { onState?(isOn ? state : .off) }
            replyHandler([:], nil)
        case "filter":
            guard let text = body["audio"] as? String, let audio = Data(base64Encoded: text) else { return replyHandler(nil, "bad audio") }
            engine.filter(id: id, audio: audio, end: body["end"] as? Bool ?? false) { answer($0.map { ["audio": $0.base64EncodedString()] }) }
        case "open":
            if let text = body["data"] as? String, let data = Data(base64Encoded: text) {
                engine.open(id: id, data: data) { answer($0.map { ["duration": $0] }) }
            } else if let url = URL(string: body["url"] as? String ?? ""), ["http", "https"].contains(url.scheme ?? "") {
                let page = message.frameInfo.request.url
                Task { @MainActor in
                    let cookies = await self.web?.configuration.websiteDataStore.httpCookieStore.allCookies() ?? []
                    let agent = (try? await self.web?.evaluateJavaScript("navigator.userAgent")) as? String
                    self.engine.open(id: id, url: url, page: page, cookies: cookies, agent: agent) { answer($0.map { ["duration": $0] }) }
                }
            } else { replyHandler(nil, "bad address") }
        case "read":
            engine.read(id: id, from: body["from"] as? Double ?? 0, seconds: min(4, body["seconds"] as? Double ?? 1)) {
                answer($0.map { ["audio": $0.audio.base64EncodedString(), "end": $0.end] })
            }
        case "close":
            engine.close(id: id)
            replyHandler([:], nil)
        default: replyHandler(nil, "unknown message")
        }
    }
}

struct FilterProblem: LocalizedError { let errorDescription: String?; init(_ text: String) { errorDescription = text } }

/// Runs the engine and reads media files, away from the interface.
final class FilterEngine: @unchecked Sendable {
    private final class Job { let filter: OpaquePointer; var used = 0; init(_ filter: OpaquePointer) { self.filter = filter } }
    private final class File: @unchecked Sendable {  // used only on the queue
        let url: URL, asset: AVURLAsset, duration: Double, track: AVAssetTrack
        var reader: AVAssetReader?, output: AVAssetReaderTrackOutput?, filter: OpaquePointer?
        var ready = [Int16](), position = 0, skip = 0, begin = 0, first = true, ended = false  // position: next frame to hand out
        init(url: URL, asset: AVURLAsset, duration: Double, track: AVAssetTrack) { self.url = url; self.asset = asset; self.duration = duration; self.track = track }
    }
    private let queue = DispatchQueue(label: "sukut.engine", qos: .userInitiated)
    private let folder = Bundle.main.resourceURL!.appendingPathComponent("engine").path
    private let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("sound", isDirectory: true)
    private var jobs: [String: Job] = [:], files: [String: File] = [:], spare: [OpaquePointer] = []
    private var closed = Set<String>()
    private var levels = (voice: Int32(0), music: Int32(-100), background: Int32(0)), saving: Int32 = 0, turn = 0
    private let lock = NSLock()
    private var measured = 0.0
    var average: Double { lock.withLock { measured } }
    private static let rate = 48000.0, limit = 6

    init() { try? FileManager.default.removeItem(at: temporary) }  // left over after a crash

    func setLevels(voice: Int, music: Int, background: Int) {
        queue.async {
            self.levels = (Int32(voice), Int32(music), Int32(background))
            for filter in self.jobs.values.map(\.filter) + self.files.values.compactMap(\.filter) { self.prepare(filter) }
        }
    }
    private func prepare(_ filter: OpaquePointer) {
        sukut_filter_set_mix(filter, levels.voice, levels.music, levels.background)
        sukut_filter_set_cpu_saving(filter, saving)
    }
    private func take() throws -> OpaquePointer {
        if let filter = spare.popLast() { sukut_filter_reset(filter); prepare(filter); return filter }
        var text = [CChar](repeating: 0, count: 256)
        guard let filter = sukut_filter_create(folder, &text, text.count) else { throw FilterProblem("engine: " + String(cString: text)) }
        prepare(filter)
        return filter
    }
    private func give(_ filter: OpaquePointer) { if spare.count < 2 { spare.append(filter) } else { sukut_filter_destroy(filter) } }

    private func run(_ filter: OpaquePointer, _ input: [Int16], end: Bool) throws -> [Int16] {
        let frames = input.count / 2, start = DispatchTime.now().uptimeNanoseconds
        var output = [Int16](repeating: 0, count: (Int(sukut_filter_room(Int32(frames))) + (end ? Int(sukut_filter_room(0)) : 0)) * 2)
        let room = output.count / 2
        let total: Int = try output.withUnsafeMutableBufferPointer { out in
            var got = Int(input.withUnsafeBufferPointer { frames == 0 ? 0 : sukut_filter_process(filter, $0.baseAddress, Int32(frames), out.baseAddress, Int32(room)) })
            if got >= 0, end { let more = Int(sukut_filter_finish(filter, out.baseAddress! + got * 2, Int32(room - got))); got = more < 0 ? more : got + more }
            guard got >= 0 else { throw FilterProblem("the engine stopped") }
            return got
        }
        if frames > 4800 {
            let work = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6 / (Double(frames) / 960)
            let mean = lock.withLock { () -> Double in measured = measured == 0 ? work : measured * 0.9 + work * 0.1; return measured }
            // A slow phone reuses some decisions instead of falling behind.
            let wanted: Int32 = mean > 16 ? 3 : mean > 13 ? 2 : mean > 10 ? 1 : mean < 7 ? 0 : saving
            if wanted != saving { saving = wanted; for f in jobs.values.map(\.filter) { sukut_filter_set_cpu_saving(f, saving) } }
        }
        return Array(output.prefix(total * 2))
    }

    func filter(id: String, audio: Data, end: Bool, done: @escaping @Sendable (Result<Data, Error>) -> Void) {
        queue.async {
            done(Result {
                guard !self.closed.contains(id) else { throw FilterProblem("closed") }
                self.turn += 1
                let job: Job
                if let known = self.jobs[id] { job = known } else {
                    if self.jobs.count >= Self.limit, let oldest = self.jobs.min(by: { $0.value.used < $1.value.used }) { self.drop(oldest.key) }
                    job = Job(try self.take()); self.jobs[id] = job
                }
                job.used = self.turn
                let input = audio.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
                let result = try self.run(job.filter, input, end: end)
                if end { self.drop(id) }
                return result.withUnsafeBytes { Data($0) }
            })
        }
    }
    private func drop(_ id: String) {
        if let job = jobs.removeValue(forKey: id) { give(job.filter) }
        if closed.count > 500 { closed.removeAll() }
        closed.insert(id)
    }
    func close(id: String) {
        queue.async {
            self.drop(id)
            if let file = self.files.removeValue(forKey: id) { file.reader?.cancelReading(); if let f = file.filter { self.give(f) }; try? FileManager.default.removeItem(at: file.url) }
        }
    }

    // MARK: Media files. They wait in the temporary folder only while the page uses them.

    func open(id: String, data: Data, done: @escaping @Sendable (Result<Double, Error>) -> Void) {
        do {
            let place = try newPlace(for: data.prefix(16), hint: nil)
            try data.write(to: place)
            add(id: id, place: place, done: done)
        } catch { done(.failure(error)) }
    }

    func open(id: String, url: URL, page: URL?, cookies: [HTTPCookie], agent: String?, done: @escaping @Sendable (Result<Double, Error>) -> Void) {
        let settings = URLSessionConfiguration.ephemeral
        for cookie in cookies { settings.httpCookieStorage?.setCookie(cookie) }
        settings.timeoutIntervalForRequest = 20
        var request = URLRequest(url: url)
        if let agent { request.setValue(agent, forHTTPHeaderField: "User-Agent") }
        if let page, let scheme = page.scheme, let host = page.host { request.setValue("\(scheme)://\(host)/", forHTTPHeaderField: "Referer") }
        let session = URLSession(configuration: settings)
        session.downloadTask(with: request) { place, response, error in
            defer { session.finishTasksAndInvalidate() }
            do {
                if let error { throw error }
                guard let place, let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else { throw FilterProblem("the file could not be read") }
                let start = try FileHandle(forReadingFrom: place).read(upToCount: 16) ?? Data()
                let kept = try self.newPlace(for: start, hint: response?.suggestedFilename)
                try FileManager.default.moveItem(at: place, to: kept)
                self.add(id: id, place: kept, done: done)
            } catch { done(.failure(error)) }
        }.resume()
    }

    /// AVFoundation chooses a decoder by the file's extension, so the name follows the contents.
    private func newPlace(for start: Data, hint: String?) throws -> URL {
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let b = [UInt8](start) + [UInt8](repeating: 0, count: 16), text = String(decoding: b.prefix(12), as: UTF8.self)
        let kind = text.dropFirst(4).hasPrefix("ftyp") ? "mp4" : text.hasPrefix("RIFF") ? "wav" : text.hasPrefix("ID3") || (b[0] == 0xFF && b[1] & 0xE0 == 0xE0 && b[1] & 6 != 0) ? "mp3"
            : text.hasPrefix("fLaC") ? "flac" : text.hasPrefix("caff") ? "caf" : text.hasPrefix("OggS") ? "ogg" : b[0] == 0x1A && b[1] == 0x45 ? "webm" : b[0] == 0xFF ? "aac" : ((hint ?? "") as NSString).pathExtension
        return temporary.appendingPathComponent(UUID().uuidString).appendingPathExtension(kind.isEmpty ? "mp4" : kind)
    }

    private func add(id: String, place: URL, done: @escaping @Sendable (Result<Double, Error>) -> Void) {
        Task {
            do {
                let asset = AVURLAsset(url: place, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw FilterProblem("the file has no sound") }
                let duration = try await asset.load(.duration).seconds
                let file = File(url: place, asset: asset, duration: duration, track: track)
                queue.async {
                    if self.closed.contains(id) { try? FileManager.default.removeItem(at: place); return done(.failure(FilterProblem("closed"))) }
                    self.files[id] = file
                    done(.success(duration))
                }
            } catch { try? FileManager.default.removeItem(at: place); done(.failure(error)) }
        }
    }

    func read(id: String, from: Double, seconds: Double, done: @escaping @Sendable (Result<(audio: Data, end: Bool), Error>) -> Void) {
        queue.async {
            done(Result {
                guard let file = self.files[id] else { throw FilterProblem("closed") }
                let wanted = Int((max(0, from) * Self.rate).rounded()), count = Int(seconds * Self.rate)
                if file.reader == nil || abs(file.position - wanted) > 24 { try self.start(file, at: wanted) }
                while !file.ended, file.ready.count / 2 < file.skip + count { try self.advance(file) }
                if file.skip > 0 { let n = min(file.skip, file.ready.count / 2); file.ready.removeFirst(n * 2); file.skip -= n }
                let n = min(count, file.ready.count / 2), part = Array(file.ready.prefix(n * 2))
                file.ready.removeFirst(n * 2)
                file.position += n
                return (part.withUnsafeBytes { Data($0) }, file.ended && file.ready.isEmpty)
            })
        }
    }
    private func start(_ file: File, at frame: Int) throws {
        file.reader?.cancelReading()
        let begin = max(0, frame - 24000)  // the engine hears half a second first
        let reader = try AVAssetReader(asset: file.asset)
        let output = AVAssetReaderTrackOutput(track: file.track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Self.rate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(value: CMTimeValue(begin), timescale: CMTimeScale(Self.rate)), duration: .positiveInfinity)
        guard reader.startReading() else { throw reader.error ?? FilterProblem("the file could not be decoded") }
        if let filter = file.filter { sukut_filter_reset(filter) } else { file.filter = try take() }
        file.reader = reader; file.output = output; file.ready = []; file.ended = false; file.position = frame; file.skip = frame - begin; file.first = true; file.begin = begin
    }
    private func advance(_ file: File) throws {
        guard let filter = file.filter, let output = file.output else { throw FilterProblem("closed") }
        var input = [Int16]()
        while input.count < 9600 * 2, let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let bytes = CMBlockBufferGetDataLength(block)
            var part = [Int16](repeating: 0, count: bytes / 2)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: part.count * 2, destination: &part)
            if file.first {  // line up with the requested start
                file.first = false
                let time = CMSampleBufferGetPresentationTimeStamp(sample), shift = time.isNumeric ? Int((time.seconds * Self.rate).rounded()) - file.begin : 0
                if shift > 0 { part.insert(contentsOf: [Int16](repeating: 0, count: min(shift, 480_000) * 2), at: 0) } else if shift < 0 { part.removeFirst(min(part.count, -shift * 2)) }
            }
            input += part
        }
        if input.isEmpty, file.reader?.status == .failed { throw file.reader?.error ?? FilterProblem("the file could not be decoded") }
        file.ended = input.isEmpty || file.reader?.status == .completed
        file.ready += try run(filter, input, end: file.ended)
    }
}
