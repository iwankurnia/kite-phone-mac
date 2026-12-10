// KiteOS kite-phone build_pair / show_pairing (Windows UI/PairPage.cs): the warning, the QR code to scan, its
// status, and "Use a code or an address instead" for phones whose camera cannot scan.
import AppKit
import SwiftUI
import KitePhoneCore

struct PairPage: View {
    @ObservedObject var model: PhoneModel
    private let address = State(initialValue: "")
    private let code = State(initialValue: "")
    private let manual = State(initialValue: false)

    var body: some View {
        let pr = model.state.pairing
        let st = pr?.status ?? ""
        let active = pr != nil && ["waiting", "pairing", "connecting", "done"].contains(st)
        let showQr = active && st == "waiting" && !(pr?.payload.isEmpty ?? true)
        let statusText: String = {
            if let pr, st == "failed" { return pr.error.isEmpty ? "Pairing did not work." : pr.error }
            if active { return Words.pairing[st] ?? "" }
            return ""
        }()
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(text: "Pair a phone").padding(.bottom, 12)
                BannerView(text: "Pairing lets this computer control the phone fully: see its screen, open its apps "
                           + "and type into them. Pair only your own phone with your own computer. KiteOS Phone also "
                           + "puts a small app on the phone that lists its apps with their icons; it has no internet "
                           + "access.", kind: "warning")
                    .padding(.bottom, 16)
                VStack(spacing: 12) {
                    if showQr, let payload = pr?.payload {
                        QRCodeView(text: payload)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
                            .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                    }
                    if !statusText.isEmpty {
                        Text(statusText)
                            .font(.system(size: 13, weight: .semibold))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(st == "failed" ? Color(nsColor: .systemRed) : .primary)
                    }
                    HStack(spacing: 8) {
                        if !active {
                            Button(st == "failed" ? "Try again" : "Pair a phone") { model.startPairing() }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                                .keyboardShortcut(.defaultAction)
                        } else {
                            Button("Cancel") { model.cancelPairing() }
                                .controlSize(.large)
                                .keyboardShortcut(.cancelAction)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
                .padding(.bottom, 18)

                Text("On the phone (Android 11 or newer): Settings > About phone, tap Build number seven times. "
                     + "Then Settings > System > Developer options > Wireless debugging: switch it on, then "
                     + "Pair device with QR code, and scan this. Both must be on the same Wi-Fi.\n\n"
                     + "Or plug the phone in with a cable, switch on USB debugging in Developer options and "
                     + "allow this computer on the phone's screen.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                DisclosureGroup(isExpanded: manual.projectedValue) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Pair device with pairing code, or connect to a phone already paired, using what the "
                             + "phone shows:")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        TextField("IP address and port, like 192.168.1.20:37123", text: address.projectedValue)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("IP address and port")
                        TextField("Six-digit code (for pairing)", text: code.projectedValue)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Six-digit code")
                            .onChange(of: code.wrappedValue) { _, v in
                                if v.count > 6 { code.wrappedValue = String(v.prefix(6)) }
                            }
                        HStack(spacing: 8) {
                            Button("Pair with code") {
                                model.pairWithCode(address: address.wrappedValue, code: code.wrappedValue)
                            }
                            Button("Connect") { model.connectAddress(address.wrappedValue) }
                        }
                        .padding(.top, 2)
                    }
                    .padding(.top, 8)
                    .padding(.leading, 4)
                } label: {
                    Text("Use a code or an address instead")
                        .onTapGesture { manual.wrappedValue.toggle() }
                }
                .padding(.top, 16)
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Only seen when the tools KiteOS Phone carries are gone (a broken copy): it brings adb and scrcpy itself
/// (KiteOS kite-phone build_tools).
struct ToolsPage: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "smartphone")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)
            Text("The phone tools are missing").font(.system(size: 17, weight: .semibold))
            Text("The phone tools that come with KiteOS Phone are missing from the app. Download KiteOS Phone again "
                 + "and replace the app in your Applications folder.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}
