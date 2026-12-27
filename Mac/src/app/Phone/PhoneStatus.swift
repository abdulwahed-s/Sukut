import SwiftUI

struct PhoneStatus: View {
    @Environment(PhoneModel.self) private var phone
    @Environment(\.colorScheme) private var scheme
    @Environment(Preferences.self) private var preferences

    var body: some View {
        Card(padding: preferences.compact ? 12 : 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: symbol).font(.system(size: 24))
                        .foregroundStyle(phone.ready ? AudioMode.customMix.color(scheme) : .secondary)
                        .frame(width: 30).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        if phone.devices.count > 1 || (!phone.devices.isEmpty && phone.selected.isEmpty) {
                            Picker(L("Phone", "Choose a Phone"),
                                   selection: Binding(get: { phone.selected }, set: phone.select)) {
                                if phone.selected.isEmpty { Text(L("Phone", "Choose a Phone")).tag("") }
                                ForEach(phone.devices, id: \.serial) { item in
                                    Text(verbatim: isolated(item.label)).tag(item.serial)
                                }
                            }.labelsHidden()
                                .selectionKeys(Binding(get: { phone.selected }, set: phone.select),
                                               in: (phone.selected.isEmpty ? [""] : []) + phone.devices.map(\.serial))
                                .frame(maxWidth: 280, alignment: .leading).disabled(phone.busy || phone.confirmation != nil)
                        } else {
                            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                        }
                        if !detail.isEmpty { Text(detail).foregroundStyle(Color.detail) }
                        if let info = phone.info, !phone.busy {
                            Text(status(info)).font(.callout.weight(.medium))
                                .foregroundStyle(phone.ready ? AudioMode.customMix.color(scheme, power: true) : .primary)
                        }
                    }
                    Spacer(minLength: 0)
                    Button(action: phone.rescan) {
                        Label(L("Phone", "Rescan"), systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                    }.help(L("Phone", "Rescan")).keyboardShortcut("r")
                        .disabled(phone.busy || phone.refreshing)
                        .accessibilityValue(phone.refreshing ? L("Phone", "Checking USB…") : "")
                }
                if phone.missingADB {
                    Button(L("Phone", "Choose ADB…"), action: phone.chooseADB)
                } else if !phone.scanError.isEmpty {
                    Button(L("Audio", "Try Again"), action: phone.rescan).disabled(phone.refreshing)
                }
                if let pending = phone.confirmation {
                    Divider()
                    confirmation(pending)
                } else if let action = phone.action {
                    PhoneProgress(action: action)
                } else if !phone.message.isEmpty && phone.message != phone.scanError && !lostPhone {
                    Divider()
                    Label(phone.message, systemImage: phone.retry == nil ? "info.circle" : "exclamationmark.triangle")
                    if let retry = phone.retry, phone.info != nil {
                        Button(retry == .playStore ? L("Phone", "Open Google Play") : L("Audio", "Try Again")) {
                            phone.run(retry)
                        }
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
    }

    private var lostPhone: Bool { phone.lostConnection && phone.devices.isEmpty && phone.scanError.isEmpty }

    private var symbol: String {
        if phone.missingADB { return "wrench.and.screwdriver" }
        if phone.ready { return "checkmark.circle" }
        if phone.device?.state == "unauthorized" { return "lock" }
        return phone.device == nil ? "cable.connector" : "iphone"
    }

    private var title: String {
        if !phone.checked { return L("Phone", "Checking USB…") }
        if phone.missingADB { return L("Phone", "ADB Required") }
        if lostPhone { return L("Phone", "Phone Disconnected") }
        if let item = phone.device { return isolated(phone.info?.name ?? item.model) }
        if !phone.scanError.isEmpty { return L("Phone", "Can’t Check USB") }
        return L("Phone", "No Phone Connected")
    }

    private var detail: String {
        if !phone.checked { return "" }
        if phone.missingADB { return PhoneInstructions.adb }
        if lostPhone { return L("Phone", "Reconnect the phone, unlock it and try again.") }
        if !phone.scanError.isEmpty { return phone.scanError }
        guard let item = phone.device else {
            return phone.devices.isEmpty ? L("Phone", "Unlock your phone and connect it with a USB data cable.")
                : L("Phone", "Select the phone you want to use.")
        }
        if item.state == "unauthorized" {
            return L("Phone", "Unlock the phone and tap Allow to let this Mac use USB debugging.")
        }
        if !item.notReady.isEmpty { return item.notReady }
        guard let info = phone.info else { return L("Phone", "Checking phone…") }
        var parts = [L("Phone", "Connected")]
        if !info.android.isEmpty { parts.append(L("Phone", "Android %@", isolated(info.android))) }
        if let code = info.installedCode {
            parts.append(L("Phone", "Sukut %@", isolated(info.version.isEmpty ? code.stringValue : info.version)))
        }
        return parts.joined(separator: " · ")
    }

    private func status(_ info: SKPhoneResult) -> String {
        guard phone.installed else { return L("Phone", "Sukut isn’t installed") }
        if phone.code < 49 { return L("Phone", "Update Sukut before activation") }
        let state = info.ready ? L("Phone", "Audio worker ready") : L("Phone", "Activation needed")
        return phone.needsUpdate ? L("Phone", "%@ · Update available", state) : state
    }

    private func confirmation(_ pending: PhoneModel.Confirmation) -> some View {
        let stop = pending.action == .deactivate
        let name = isolated(phone.device?.label ?? "")
        let update = pending.action == .update
        return VStack(alignment: .leading, spacing: 10) {
            Text(stop ? L("Phone", "Deactivate Sukut on %@?", name) :
                 update ? L("Phone", "Update Sukut on %@ over USB?", name) :
                    L("Phone", "Install Sukut on %@ over USB?", name)).font(.headline)
            Text(stop ? L("Phone", "Filtering will stop on your phone. You’ll need to activate again.") :
                 L("Phone", "Google Play is unavailable. This Mac will verify the included Android APK (%@, build %@, arm64) before installing it. Sukut won’t uninstall an app or erase your data.",
                   isolated(PhoneModel.bundledVersion), isolated(String(PhoneModel.bundledCode))))
            HStack {
                Button(L("Core", "Cancel"), action: phone.cancel).keyboardShortcut(.cancelAction)
                if stop {
                    Button(L("Phone", "Deactivate"), role: .destructive, action: phone.confirm)
                } else {
                    Button(update ? L("Phone", "Update over USB") : L("Phone", "Install over USB"), action: phone.confirm)
                        .buttonStyle(KeyButtonStyle(.borderedProminent))
                }
            }
        }
    }
}

private struct PhoneProgress: View {
    @Environment(PhoneModel.self) private var phone
    let action: SKPhoneAction

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label).accessibilityHidden(true)
                Spacer()
                Text(phone.started, style: .timer).monospacedDigit().fixedSize()
                    .accessibilityLabel(L("Phone", "Elapsed time"))
                    .accessibilityValue(Text(phone.started, style: .timer))
            }
            ProgressView().progressViewStyle(.linear).accessibilityLabel(label)
        }
    }

    private var label: String {
        if phone.stage == 0 { return L("Phone", "Checking Android user, version and audio worker…") }
        if phone.stage == 2 { return L("Phone", "Checking the result on your phone…") }
        switch action {
        case .activate: return L("Phone", "Activating… Keep the phone unlocked and connected.")
        case .deactivate: return L("Phone", "Deactivating…")
        case .playStore: return L("Phone", "Opening Google Play…")
        case .install, .update: return L("Phone", "Installing… If prompted, approve Sukut’s installation on the phone.")
        default: return L("Phone", "Opening Sukut…")
        }
    }
}
