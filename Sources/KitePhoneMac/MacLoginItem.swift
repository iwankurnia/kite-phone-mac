// Open in the menu bar at login (KiteOS: the XDG autostart entry org.kiteos.Phone.agent.desktop running
// `phonectl start`; Windows Win/Autostart.cs: HKCU Run). The Mac: SMAppService.mainApp, the app itself as a
// login item. It works only from the bundled KitePhone.app; run without a bundle (swift run, tests) it is
// off and does nothing but log.
import Foundation
import ServiceManagement
import KitePhoneCore

@MainActor
public final class MacLoginItem: LoginItem {
    public init() {}

    /// Running from a .app bundle (SMAppService and notifications need one).
    nonisolated static var bundled: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app")
    }

    public var isOn: Bool {
        guard Self.bundled else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    public func set(_ on: Bool) {
        guard Self.bundled else {
            Log.write("mac", "login item: not running from KitePhone.app; open at login left \(on ? "off" : "as it is")")
            return
        }
        let service = SMAppService.mainApp
        do {
            if on {
                if service.status != .enabled { try service.register() }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            Log.write("mac", "login item: \(on ? "register" : "unregister") failed: \(error.localizedDescription)")
        }
    }
}
