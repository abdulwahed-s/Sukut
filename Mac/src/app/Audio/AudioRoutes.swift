import AppKit
import CoreAudio

struct AudioRoute: Identifiable {
    let id: String
    var name: String
    var icon: NSImage?
    var symbol: String?
    var running = false
    var application = true
    var multiple = false

    // A process object ID can be reused after the original app exits.
    // Keep the PID only in memory, never in the visible name or preferences.
    var sourceObject = ""
    var pid: pid_t = 0

    @MainActor static func applications(_ items: [SKRoute], running: Set<String>) -> [AudioRoute] {
        let workspace = NSWorkspace.shared
        let owners = workspace.runningApplications.filter { $0.activationPolicy == .regular }
        var groups = [String: [AudioRoute]]()
        for item in items where item.pid > 0 {
            let app = NSRunningApplication(processIdentifier: item.pid)
            let path = (app?.executableURL ?? app?.bundleURL)?.path ?? ""
            let root = path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
            let owner = root.flatMap { file in owners.first { $0.bundleURL?.path == file } }
            let name = owner?.localizedName ?? root.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
                ?? app?.localizedName ?? item.name
            let icon = owner?.icon ?? root.map { workspace.icon(forFile: $0) } ?? app?.icon
            groups[root ?? owner?.bundleURL?.path ?? name, default: []].append(
                AudioRoute(id: item.key + ":" + String(item.pid), name: name, icon: icon,
                           running: running.contains(item.key), application: (owner ?? app)?.activationPolicy == .regular,
                           sourceObject: item.key, pid: item.pid))
        }
        // Number siblings before sorting by activity so switching playback
        // doesn't swap two streams' labels. Keep families together in Show All.
        let families = groups.values.sorted { lhs, rhs in
            let left = lhs.contains(where: \.running), right = rhs.contains(where: \.running)
            if left != right { return left }
            let a = lhs[0], b = rhs[0]
            if a.application != b.application { return a.application }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return families.flatMap { group in
            let ordered = group.sorted { $0.pid < $1.pid }
            return ordered.enumerated().map { index, item -> AudioRoute in
                var route = item
                if group.count > 1 {
                    route.multiple = true
                    route.name = L("Audio", "%@ · Stream %d", item.name, index + 1)
                }
                return route
            }.sorted { $0.running && !$1.running }
        }
    }
}

// Read-only HAL metadata. No taps or callbacks, even while searching.
enum RouteMetadata {
    static func read(processes: [String], devices: [String]) async -> (Set<String>, [String: String]) {
        let running = processes.filter {
            guard let id = AudioObjectID($0) else { return false }
            return property(id, kAudioProcessPropertyIsRunningOutput) != 0
        }
        var symbols = [String: String]()
        for uid in devices { symbols[uid] = symbol(uid) }
        return (Set(running), symbols)
    }

    // No output stream is running. This says nothing about the contents
    // of a running stream, or whether recording permission was granted.
    static func isIdle(source: String) async -> Bool {
        if let id = AudioObjectID(source) {
            // An unreadable property is not evidence of silence. Treating it
            // as idle would suppress the session's permission warning.
            return property(id, kAudioProcessPropertyIsRunningOutput, fallback: 1) == 0
        }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &bytes) == noErr, bytes > 0 else { return false }
        let stride = MemoryLayout<AudioObjectID>.stride
        guard Int(bytes).isMultiple(of: stride) else { return false }
        var ids = [AudioObjectID](repeating: 0, count: Int(bytes) / stride)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &bytes, &ids) == noErr else { return false }
        return !ids.contains {
            property($0, kAudioProcessPropertyIsRunningOutput, fallback: 1) != 0 && property($0, kAudioProcessPropertyPID) != UInt32(getpid())
        }
    }

    private static func property(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, fallback: UInt32 = 0) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var result: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr ? result : fallback
    }

    private static func symbol(_ uid: String) -> String {
        let key = uid as CFString
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafePointer(to: key) { pointer in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<CFString>.size), pointer, &size, &id)
        }
        guard status == noErr, id != kAudioObjectUnknown else { return "hifispeaker" }
        switch property(id, kAudioDevicePropertyTransportType) {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "dot.radiowaves.left.and.right"
        case kAudioDeviceTransportTypeUSB: return "cable.connector"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeBuiltIn:
            let jack = property(id, kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput)
            let stream = property(id, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
            // The built-in headphone jack uses the Core Audio four-character code hdpn.
            if jack == 0x6864706E || (stream != 0 && property(stream, kAudioStreamPropertyTerminalType) == kAudioStreamTerminalTypeHeadphones) {
                return "headphones"
            }
            return "speaker.wave.2"
        default: return "hifispeaker"
        }
    }
}

#if SUKUT_PREVIEW
extension AudioRoute {
    static var previewApps: [AudioRoute] {
        let browser = L("Audio", "Browser")
        return [
            AudioRoute(id: "1", name: L("Audio", "%@ · Stream %d", browser, 1), symbol: "safari", running: true, multiple: true),
            AudioRoute(id: "2", name: L("Audio", "%@ · Stream %d", browser, 2), symbol: "safari", running: true, multiple: true),
            AudioRoute(id: "3", name: L("Audio", "Music"), symbol: "music.note", running: true),
            AudioRoute(id: "4", name: L("Audio", "Audio Help"), symbol: "questionmark.circle")
        ]
    }
    static var previewOutputs: [AudioRoute] {
        [
            AudioRoute(id: "1", name: L("Audio", "Built-in Speakers"), symbol: "speaker.wave.2"),
            AudioRoute(id: "2", name: L("Help", "Bluetooth headphones"), symbol: "dot.radiowaves.left.and.right"),
            AudioRoute(id: "3", name: L("Audio", "Headphones"), symbol: "headphones"),
            AudioRoute(id: "4", name: L("Audio", "USB Audio Interface"), symbol: "cable.connector"),
            AudioRoute(id: "5", name: L("Audio", "Studio Display with External Stereo Speakers and Headphone Output"), symbol: "display")
        ]
    }
}
#endif
