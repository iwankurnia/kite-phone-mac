// The settings file and the fit file (KiteOS sessions.DEFAULTS/load_settings/save_settings and
// kept_phone_size/keep_phone_size; Windows Agent/SettingsStore.cs).
import Foundation
import KitePhoneCore

enum SettingsStore {
    /// KiteOS sessions.load_settings: the defaults, with each stored value of the right type over them.
    static func load(_ path: String) -> PhoneSettings {
        var s = PhoneSettings()
        guard let o = JsonFiles.load(path)?.object else { return s }
        for name in PhoneSettings.boolNames {
            if let b = o[name]?.bool { s.set(name, b) }
        }
        if let a = o["active"]?.string { s.active = a }
        // KiteOS load_settings: a quality that is not a choice is Automatic
        if let q = o["quality"]?.integer, PhoneResolution.isChoice(Int(q)) { s.quality = Int(q) }
        return s
    }

    static func save(_ path: String, _ s: PhoneSettings) throws {
        var o = JSONObject()
        for name in PhoneSettings.boolNames { o[name] = .bool(s.value(name) ?? false) }
        o["active"] = .string(s.active)
        o["quality"] = .int(Int64(PhoneResolution.isChoice(s.quality) ? s.quality : 0))
        try JsonFiles.save(path, .object(o))
    }

    /// A bool setting by its KiteOS name; nil for an unknown name.
    static func with(_ s: PhoneSettings, _ name: String, _ value: Bool) -> PhoneSettings? {
        var next = s
        return next.set(name, value) ? next : nil
    }

    // ---- the fit file: the apps kept at the phone's own size, one package a line ----
    static func keptPhoneSize(_ path: String) -> Set<String> {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return Set(text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { Names.validPackage($0) })
    }

    static func keepPhoneSize(_ path: String, _ package: String, _ keep: Bool) throws {
        var kept = keptPhoneSize(path)
        if keep { kept.insert(package) } else { kept.remove(package) }
        let text = kept.sorted(by: Text.ordinalLess).map { $0 + "\n" }.joined()
        try Files.replace(path, Data(text.utf8))
    }
}
