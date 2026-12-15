// KiteOS kite-phone build_settings / show_settings / fill_phones / forget (Windows UI/SettingsPage.cs): Phone
// settings. Back (in the toolbar) returns to the phone page.
import AppKit
import SwiftUI
import KitePhoneCore

struct SettingsPage: View {
    @ObservedObject var model: PhoneModel
    private let address = State(initialValue: "")

    var body: some View {
        ScrollView {
            if let ph = model.phone {
                VStack(alignment: .leading, spacing: 0) {
                    PageTitle(text: "Phone settings").padding(.bottom, 4)

                    SectionLabel(text: "Connection")
                    connection(ph)
                    Text("The phone connects by itself when Wireless debugging is on and both are on the same Wi-Fi, "
                         + "or when it is plugged in with USB debugging on. Its apps show in the Phone window only "
                         + "while it is connected.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                        .padding(.horizontal, 2)

                    SectionLabel(text: "While its apps are open")
                    Card {
                        toggle("screen_off", "Turn off the phone's screen", "Its own screen stays dark while its apps "
                               + "are open here. The phone is kept awake either way, so the windows do not go black.")
                        RowDivider()
                        toggle("sound", "Play the phone's sound here", "Takes effect for apps opened after the change.")
                        RowDivider()
                        quality
                    }

                    SectionLabel(text: "Shared with this computer")
                    Card {
                        toggle("notifications", "Phone notifications", "The phone's notifications show here while it "
                               + "is connected. Closing one here closes it on the phone too.")
                        RowDivider()
                        toggle("clipboard", "Share the clipboard", "Text copied on the phone can be pasted here, and "
                               + "the other way round. A password manager's copies stay here.")
                        RowDivider()
                        toggle("vibrate", "Vibrate while connected", "A ringing phone vibrates instead while it is "
                               + "connected, and rings again when it goes.")
                    }

                    // On this computer (Windows' "Start at sign-in"; KiteOS starts the agent at login by XDG autostart)
                    SectionLabel(text: "On this computer")
                    Card {
                        toggle("start_at_login", "Open KiteOS Phone at login", "KiteOS Phone waits in the menu bar "
                               + "from login, so the phone's apps are in the Phone window as soon as it connects.")
                    }

                    SectionLabel(text: "This phone")
                    Card {
                        CardRow(title: "Read the app list again", subtitle: "After you install or remove apps on the phone") {
                            Button("Read") { model.refreshApps() }
                        }
                        RowDivider()
                        CardRow(title: "Forget this phone", subtitle: "It is removed from this computer with its app list and icons.") {
                            Button("Forget...", role: .destructive) { model.forget(nil) }
                        }
                    }

                    SectionLabel(text: "Phones")
                    phones
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func connection(_ ph: PhoneInfo) -> some View {
        let words: String
        if ph.connected && ph.wifi {
            words = "Connected by Wi-Fi" + (ph.address.isEmpty ? "" : " (\(ph.address))")
        } else if ph.connected {
            words = "Connected by cable"
        } else {
            words = Words.state(ph.state)
        }
        return Card {
            CardRow(symbol: "smartphone", title: ph.name, subtitle: words) {
                if ph.connected && ph.wifi {
                    Button("Disconnect") { model.agent.disconnect(phoneId: ph.id) }
                }
            }
            RowDivider()
            CardRow(title: "Connect by address", subtitle: "On the phone: Developer options > Wireless debugging > IP address & Port") {
                HStack(spacing: 8) {
                    TextField("192.168.1.20:37123", text: address.projectedValue)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                        .onSubmit { model.connectAddress(address.wrappedValue) }
                        .accessibilityLabel("IP address and port")
                    Button("Connect") { model.connectAddress(address.wrappedValue) }
                }
            }
            RowDivider()
            toggle("prefer_cable", "Use the cable when it is plugged in",
                   "Off: the phone stays on Wi-Fi with the cable in, for example while it only charges.")
            if ph.connected && !ph.wifi {
                RowDivider()
                CardRow(title: "Carry on over Wi-Fi", subtitle: "Moves the connection to Wi-Fi through the cable, "
                        + "without pairing again; then you can unplug it.") {
                    Button("Switch to Wi-Fi") { model.switchToWifi() }
                }
            }
        }
    }

    private func toggle(_ name: String, _ title: String, _ subtitle: String) -> some View {
        CardRow(title: title, subtitle: subtitle) {
            Toggle(title, isOn: Binding(get: { model.state.settings.value(name) ?? false },
                                        set: { model.setSetting(name, $0) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
        }
    }

    /// What app windows open at (KiteOS's Picture quality row; owner, 2026-12-15). Automatic is 80 % on a Retina
    /// screen and 100 % on one that is not; the quality button in a window's title bar changes that window only.
    private var quality: some View {
        CardRow(title: "Picture quality", subtitle: "What app windows open at. Lower is lighter on the battery. The "
                + "quality button in a window's title bar changes that window only.") {
            Picker("Picture quality", selection: Binding(get: { model.state.settings.quality },
                                                         set: { model.setQuality($0) })) {
                ForEach(PhoneResolution.qualityChoices, id: \.self) { q in
                    Text(q == 0 ? "Automatic" : "\(q) %").tag(q)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .controlSize(.small)
        }
    }

    /// KiteOS fill_phones: each paired phone, Use and Forget; Add a phone.
    private var phones: some View {
        Card {
            ForEach(model.phones) { ph in
                let words = ph.active ? "In use · " + Words.state(ph.state)
                    : (ph.android.isEmpty ? "Paired" : "Paired · Android \(ph.android)")
                CardRow(symbol: "smartphone", title: ph.name, subtitle: words) {
                    HStack(spacing: 6) {
                        if !ph.active {
                            Button("Use") { model.useActive(ph.id) }
                        }
                        Button("Forget...") { model.forget(ph) }
                    }
                }
                RowDivider()
            }
            CardRow(title: "Add a phone", subtitle: "Pair another phone. One phone is connected at a time: choose it "
                    + "here or from the KiteOS Phone icon in the menu bar.") {
                Button("Add a phone...") { model.addPhone() }
            }
        }
    }
}
