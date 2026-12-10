// KiteOS /run/kite/power (sessions.power_mode: full | ac | balanced | saving, written by kite-power) from the
// Mac's own state, told by events (no polling), as the Windows edition's Win/PowerInfo.cs: Low Power Mode on
// → "saving"; on mains, or a Mac without a battery → "ac"; on battery → "balanced". ("full" and "ac" give the
// same stream profile in KiteOS, so the Mac needs no "full".)
//
// Low Power Mode: ProcessInfo.isLowPowerModeEnabled and NSProcessInfoPowerStateDidChange. Mains or battery:
// IOKit's power sources (IOPSCopyPowerSourcesInfo) and IOPSNotificationCreateRunLoopSource, which runs a
// callback on the main run loop when a power source changes.
import Foundation
import IOKit.ps
import KitePhoneCore

public enum PowerMode {
    /// The mode from what the Mac says. providing = IOPSGetProvidingPowerSourceType ("AC Power",
    /// "Battery Power", "UPS Power"), nil when unknown.
    public static func mode(lowPower: Bool, providing: String?, hasBattery: Bool) -> String {
        if lowPower { return "saving" }
        if !hasBattery { return "ac" }                     // a desktop Mac
        return providing == kIOPMACPowerKey ? "ac" : "balanced"
    }

    /// Reads the power sources now: (providing type, has an internal battery).
    static func readSources() -> (providing: String?, hasBattery: Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return (nil, false) }
        let providing = IOPSGetProvidingPowerSourceType(blob)?.takeUnretainedValue() as String?
        var battery = false
        if let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any]
                else { continue }
                if desc[kIOPSTypeKey] as? String == kIOPSInternalBatteryType { battery = true }
            }
        }
        return (providing, battery)
    }
}

@MainActor
public final class MacPower: PowerInfo {
    public private(set) var mode: String
    public var onChanged: (@MainActor () -> Void)?

    private var source: CFRunLoopSource?
    private var observer: NSObjectProtocol?

    public init() {
        let s = PowerMode.readSources()
        mode = PowerMode.mode(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, providing: s.providing,
                              hasBattery: s.hasBattery)
        observer = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        // the callback gets this object back through its context (unretained: removed in deinit)
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let me = Unmanaged<MacPower>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { me.update() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
            source = src
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let source { CFRunLoopSourceInvalidate(source) }
    }

    private func update() {
        let s = PowerMode.readSources()
        let now = PowerMode.mode(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, providing: s.providing,
                                 hasBattery: s.hasBattery)
        guard now != mode else { return }
        Log.write("mac", "power mode \(mode) -> \(now)")
        mode = now
        onChanged?()
    }
}
