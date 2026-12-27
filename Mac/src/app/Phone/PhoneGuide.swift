import SwiftUI

enum PhoneInstructions {
    static let adb = L("Phone", "To connect over USB, get SDK Platform-Tools for Mac from Google’s Android Developers site. Unzip the folder, then choose the adb file inside platform-tools.")
    static let developer = L("Phone", "Open Settings → About phone. Tap Build number seven times. On Xiaomi, tap OS version. Enter your phone PIN if asked.")
    static let usb = L("Phone", "In Developer options, turn on USB debugging. Connect a USB data cable, keep the phone unlocked and tap Allow for this Mac.")
    static let again = L("Phone", "After restarting the phone, updating Sukut or turning off Developer options, you may need to enable USB debugging and activate again with this Mac.")
    static let wireless = L("Phone", "On Android 11 or later, you can also activate from Sukut on the phone using Wireless debugging.")
}

struct PhoneGuide: View {
    @Environment(PhoneModel.self) private var phone
    let focus: FocusState<PhoneFocus?>.Binding
    let step: Int
    let shortcut: Bool
    let compact: Bool
    let narrow: Bool
    let back: () -> Void
    let next: () -> Void

    var body: some View {
        let small = compact || narrow
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                Button(action: back) { Label(L("Phone", "Back"), systemImage: "chevron.backward") }
                    .disabled(phone.confirmation != nil).focused(focus, equals: .back)
                Spacer(minLength: 0)
                if !shortcut {
                    let progress = L("Phone", "Step %d of 4", step)
                    Text(progress).foregroundStyle(Color.detail).lineLimit(1).fixedSize()
                    ProgressView(value: Double(step), total: 4).frame(maxWidth: 100)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    Button(step == 4 ? L("Phone", "Close Guide") : L("Phone", "Next"), action: next)
                        .disabled(phone.confirmation != nil || phone.busy)
                        .keyboardShortcut(.defaultAction)
                }
            }
            Card(padding: small ? 14 : 22) {
                HStack(spacing: small ? 12 : 30) {
                    VStack(alignment: .leading, spacing: small ? 10 : 16) {
                        Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        instructions
                    }.fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    GuideArt(step: step, small: small)
                }
            }
            if step == 4 { Text(PhoneInstructions.again).foregroundStyle(Color.detail) }
        }
    }

    private var title: String {
        switch step {
        case 1: L("Phone", "Enable Developer Options")
        case 2: L("Phone", "Allow USB Debugging")
        case 3: L("Phone", "Install or Update Sukut")
        default: phone.ready ? L("Phone", "Start on Your Phone") : L("Phone", "Activate Sukut")
        }
    }

    @ViewBuilder private var instructions: some View {
        switch step {
        case 1:
            Text(PhoneInstructions.developer)
            Text(L("Phone", "Return to Settings and search for Developer options.")).foregroundStyle(Color.detail)
        case 2:
            Text(PhoneInstructions.usb)
            Text(L("Phone", "Sukut checks the connection automatically while this page is visible.")).foregroundStyle(Color.detail)
        case 3:
            Text(L("Phone", "On the phone, tap Install or Update in Google Play. When Open appears, return here for activation."))
            Text(L("Phone", "If Google Play isn’t available, you can confirm a USB installation here.")).foregroundStyle(Color.detail)
            Button(L("Phone", "Open Google Play")) { phone.run(.playStore) }
                .buttonStyle(KeyButtonStyle(.borderedProminent)).disabled(phone.info == nil || phone.busy || phone.confirmation != nil)
        default:
            if phone.ready {
                Text(L("Phone", "You can unplug USB. Choose a mode in Sukut and press Start on the phone."))
                Button(L("Phone", "Open on Phone")) { phone.run(.open) }.buttonStyle(KeyButtonStyle(.borderedProminent))
                    .disabled(phone.busy || phone.confirmation != nil)
            } else {
                Text(L("Phone", "Keep your phone unlocked. Activation prepares the audio worker. To start filtering, press Start in Sukut on the phone."))
                if phone.info != nil && phone.code < 49 {
                    Button(L("Phone", "Open Google Play")) { phone.run(.playStore) }
                        .disabled(phone.busy || phone.confirmation != nil)
                } else {
                    Text(L("Phone", "Activation also requests permission for the Developer options shortcut on your phone.")).foregroundStyle(Color.detail)
                    Button(L("Phone", "Activate Sukut")) { phone.run(.activate) }
                        .buttonStyle(KeyButtonStyle(.borderedProminent)).disabled(!phone.canActivate || phone.busy || phone.confirmation != nil)
                }
            }
            Text(PhoneInstructions.wireless).foregroundStyle(Color.detail)
        }
    }
}

struct USBHelp: View {
    @Environment(PhoneModel.self) private var phone
    let focus: FocusState<PhoneFocus?>.Binding
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: back) { Label(L("Phone", "Back"), systemImage: "chevron.backward") }
                .focused(focus, equals: .back)
            Text(L("Phone", "USB Connection Help")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    entry("gearshape", L("Phone", "Enable Developer Options"), PhoneInstructions.developer)
                    Divider()
                    entry("cable.connector", L("Phone", "Allow USB Debugging"), PhoneInstructions.usb)
                    Divider()
                    entry("arrow.clockwise", L("Phone", "If your phone doesn’t appear"),
                          L("Phone", "Try another port or a cable that supports data transfer. Reconnect the phone, approve this Mac and choose Rescan. If several phones appear, choose yours from the list."))
                    if !phone.missingADB {
                        Divider()
                        entry("wrench.and.screwdriver", L("Phone", "Android Debug Bridge (ADB)"), PhoneInstructions.adb)
                        Button(L("Phone", "Choose ADB…"), action: phone.chooseADB)
                            .disabled(phone.busy || phone.confirmation != nil)
                    }
                }
            }
            Text(PhoneInstructions.wireless).foregroundStyle(Color.detail)
        }
    }

    private func entry(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(text).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
