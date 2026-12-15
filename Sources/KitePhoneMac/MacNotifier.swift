// Notifications (KiteOS extras.py show_note / on_note_signal over org.freedesktop.Notifications, and
// notify-send -a Phone for the agent's own messages; Windows Win/Notifier.cs, WinRT toasts). The Mac:
// UNUserNotificationCenter, asked for permission once, on the first notification.
//
// A phone notification: its title as the title (KiteOS summary: the title, else the app's name), the app's
// name as the subtitle, the text as the body, and as the picture (an attachment) the sender's picture when
// the phone sent one, else the app's icon. Grouped per phone app (thread identifier phone.<id>.<pkg>). A click
// on the body opens the app here (KiteOS action "default"); up to 3 buttons press the phone's (KiteOS
// "press-<index>"), through a category made per set of buttons; dismissed by the person (KiteOS reason 2,
// the category's customDismissAction) closes it on the phone. The same key replaces (identifier = key).
// Those already in the phone's tray when the events stream opens (companion 1.0.44's "earlier"; KiteOS
// x-kite-quiet, owner 2026-12-15) come quietly: interruption level passive, no sound, and no banner even while
// KiteOS Phone is in front, so they wait in Notification Centre. A reconnect sends them again under the same key,
// which replaces the one already there instead of adding a second.
//
// Notifications work only inside the bundled KitePhone.app (macOS ties them to the bundle id). Run without
// one (swift run, tests) this logs and does nothing.
import Foundation
import UserNotifications
import KitePhoneCore

/// The words of a phone notification (KiteOS show_note; Windows Notifier.ShowPhoneNotification).
public struct PhoneNoteText: Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var body: String

    public static func make(app: String, title: String, text: String) -> PhoneNoteText {
        let summary = title.isEmpty ? app : title
        return PhoneNoteText(title: clip(summary, 200), subtitle: title.isEmpty ? "" : clip(app, 100),
                             body: clip(text, 1000))
    }

    /// Short: at most N characters, the last an ellipsis when cut.
    static func clip(_ s: String, _ n: Int) -> String {
        guard s.count > n else { return s }
        return String(s.prefix(max(0, n - 1))) + "…"
    }
}

/// The notification categories, one per set of buttons (UNUserNotificationCenter takes the whole set at once,
/// so they are kept here by their buttons).
public struct NotificationCategories {
    /// Phone notifications without buttons.
    public static let plain = "phone"
    public static let agent = "kite.agent"
    /// userInfo key: true on a quiet phone notification (no banner while KiteOS Phone is in front either).
    public static let quietKey = "kite.quiet"
    static let kept = 100

    public private(set) var byKey: [String: UNNotificationCategory] = [:]
    private var order: [String] = []

    public init() {}

    /// The buttons that are shown: titled ones, at most 3 (Windows: blank titles skipped, Take(3)).
    public static func shown(_ buttons: [(index: Int, title: String)]) -> [(index: Int, title: String)] {
        Array(buttons.filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.prefix(3))
    }

    /// The action identifier of button INDEX (KiteOS "press-<index>").
    public static func actionId(_ index: Int) -> String { "press-\(index)" }

    /// The button index from an action identifier, nil for another action.
    public static func index(ofAction id: String) -> Int? {
        guard id.hasPrefix("press-") else { return nil }
        return Int(id.dropFirst(6))
    }

    /// A category's identifier: "phone" without buttons, else "phone." and a hash of the buttons.
    public static func identifier(_ buttons: [(index: Int, title: String)]) -> String {
        let list = shown(buttons)
        if list.isEmpty { return plain }
        return plain + "." + hex(fnv1a(signature(list)))
    }

    /// The category for these buttons and whether it is new (the centre must be told the set again).
    public mutating func category(for buttons: [(index: Int, title: String)]) -> (UNNotificationCategory, isNew: Bool) {
        let list = Self.shown(buttons)
        let key = Self.signature(list)
        if let c = byKey[key] { return (c, false) }
        let actions = list.map {
            UNNotificationAction(identifier: Self.actionId($0.index), title: PhoneNoteText.clip($0.title, 60), options: [])
        }
        let c = UNNotificationCategory(identifier: Self.identifier(list), actions: actions, intentIdentifiers: [],
                                       options: [.customDismissAction])
        byKey[key] = c
        order.append(key)
        while order.count > Self.kept { byKey.removeValue(forKey: order.removeFirst()) }
        return (c, true)
    }

    /// Every category, with the agent's (no actions).
    public var all: Set<UNNotificationCategory> {
        var set = Set(byKey.values)
        set.insert(UNNotificationCategory(identifier: Self.agent, actions: [], intentIdentifiers: [], options: []))
        return set
    }

    static func signature(_ list: [(index: Int, title: String)]) -> String {
        list.map { "\($0.index)\u{1F}\($0.title)" }.joined(separator: "\u{1E}")
    }

    static func fnv1a(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x0000_0100_0000_01b3 }
        return h
    }

    static func hex(_ v: UInt64) -> String {
        let s = String(v, radix: 16)
        return String(repeating: "0", count: max(0, 16 - s.count)) + s
    }
}

@MainActor
public final class MacNotifier: Notifier {
    public var onActivated: (@MainActor (String) -> Void)?
    public var onButton: (@MainActor (String, Int) -> Void)?
    public var onDismissed: (@MainActor (String) -> Void)?

    static let notesKept = 200                    // KiteOS extras.NOTES_KEPT

    private enum Permission { case unknown, asking, granted, denied }

    private var permission = Permission.unknown
    private var waiting: [@MainActor (UNUserNotificationCenter) -> Void] = []
    private var categories = NotificationCategories()
    private var delegate: NotificationDelegate?
    private var agentCount = 0
    private var keys: [String] = []               // phone notification keys shown, oldest first

    public init() {
        guard MacLoginItem.bundled else {
            Log.write("mac", "notifications: not running from KitePhone.app; none will be shown")
            return
        }
        let centre = UNUserNotificationCenter.current()
        let d = NotificationDelegate(owner: self)
        centre.delegate = d
        delegate = d
        // old ones cannot be acted on after a restart (their phone keys are gone), as on Windows
        centre.removeAllDeliveredNotifications()
    }

    /// The centre once permission is known (asked once, on the first notification); nothing without a bundle.
    private func withCentre(_ body: @escaping @MainActor (UNUserNotificationCenter) -> Void) {
        guard MacLoginItem.bundled else { return }
        let centre = UNUserNotificationCenter.current()
        switch permission {
        case .granted: body(centre)
        case .denied: return
        case .asking: waiting.append(body)
        case .unknown:
            permission = .asking
            waiting.append(body)
            centre.setNotificationCategories(categories.all)
            centre.requestAuthorization(options: [.alert, .sound]) { granted, error in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self.permissionAnswered(granted, error) }
                }
            }
        }
    }

    private func permissionAnswered(_ granted: Bool, _ error: Error?) {
        permission = granted ? .granted : .denied
        if let error { Log.write("mac", "notifications: permission: \(error.localizedDescription)") }
        if !granted { Log.write("mac", "notifications: not allowed (System Settings › Notifications)") }
        let list = waiting
        waiting = []
        guard granted else { return }
        let centre = UNUserNotificationCenter.current()
        for body in list { body(centre) }
    }

    public func notify(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = "Phone"                   // notify-send -a Phone ... Phone <text>
        content.body = PhoneNoteText.clip(text, 1000)
        content.categoryIdentifier = NotificationCategories.agent
        content.threadIdentifier = NotificationCategories.agent
        let id = "kite.agent.\(agentCount % 20)"
        agentCount += 1
        withCentre { centre in
            centre.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
                if let error { Log.write("mac", "notification: \(error.localizedDescription)") }
            }
        }
    }

    public func showPhoneNotification(key: String, phoneId: String, package: String, app: String, title: String,
                                      text: String, iconPng: String, picturePng: String,
                                      buttons: [(index: Int, title: String)], quiet: Bool) {
        guard !key.isEmpty, MacLoginItem.bundled else { return }
        let words = PhoneNoteText.make(app: app, title: title, text: text)
        let (category, isNew) = categories.category(for: buttons)
        let content = UNMutableNotificationContent()
        content.title = words.title
        content.subtitle = words.subtitle
        content.body = words.body
        content.categoryIdentifier = category.identifier
        content.threadIdentifier = PhoneWords.isPackage(package) ? Paths.appIdFor(phoneId, package) : "phone.\(phoneId)"
        if quiet {
            // already in the phone's tray: into Notification Centre only (no sound is ever set)
            content.interruptionLevel = .passive
            content.userInfo = [NotificationCategories.quietKey: true]
        }
        // the sender's picture (a contact's photo) when there is one, else the app's icon
        let fm = FileManager.default
        let logo = fm.fileExists(atPath: picturePng) ? picturePng : fm.fileExists(atPath: iconPng) ? iconPng : ""
        if !logo.isEmpty, let a = Self.attachment(logo) { content.attachments = [a] }
        remember(key)
        let all = categories.all
        withCentre { centre in
            if isNew { centre.setNotificationCategories(all) }
            centre.add(UNNotificationRequest(identifier: key, content: content, trigger: nil)) { error in
                if let error { Log.write("mac", "phone notification: \(error.localizedDescription)") }
            }
        }
    }

    public func removePhoneNotification(key: String) {
        forget(key)
        guard MacLoginItem.bundled, permission == .granted else { return }
        let centre = UNUserNotificationCenter.current()
        centre.removeDeliveredNotifications(withIdentifiers: [key])
        centre.removePendingNotificationRequests(withIdentifiers: [key])
    }

    public func removeAllPhoneNotifications() {
        let known = keys
        keys = []
        guard MacLoginItem.bundled, permission == .granted else { return }
        let centre = UNUserNotificationCenter.current()
        centre.removeDeliveredNotifications(withIdentifiers: known)
        // and any older than the ones remembered
        centre.getDeliveredNotifications { list in
            let ids = list.filter { $0.request.content.categoryIdentifier.hasPrefix(NotificationCategories.plain) }
                .map(\.request.identifier)
            if !ids.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    private func remember(_ key: String) {
        forget(key)
        keys.append(key)
        if keys.count > Self.notesKept { keys.removeFirst(keys.count - Self.notesKept) }
    }

    private func forget(_ key: String) {
        keys.removeAll { $0 == key }
    }

    /// The picture as an attachment. The centre moves the file it is given, so a copy goes (in the cache).
    static func attachment(_ png: String) -> UNNotificationAttachment? {
        let fm = FileManager.default
        let dir = Paths.join(Paths.notesDir, "attach")
        let copy = Paths.join(dir, UUID().uuidString + ".png")
        do {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try fm.copyItem(atPath: png, toPath: copy)
            return try UNNotificationAttachment(identifier: "picture", url: URL(fileURLWithPath: copy),
                                                options: [UNNotificationAttachmentOptionsTypeHintKey: "public.png"])
        } catch {
            try? fm.removeItem(atPath: copy)
            Log.write("mac", "notification picture: \(error.localizedDescription)")
            return nil
        }
    }

    /// A response from the centre (on the main actor).
    func handle(key: String, category: String, action: String) {
        guard category.hasPrefix(NotificationCategories.plain) else { return }   // the agent's: nothing to do
        if action == UNNotificationDefaultActionIdentifier {
            onActivated?(key)
        } else if action == UNNotificationDismissActionIdentifier {
            forget(key)
            onDismissed?(key)
        } else if let index = NotificationCategories.index(ofAction: action) {
            onButton?(key, index)
        }
    }
}

/// The centre's delegate: answers come on its own queue and hop to the main actor.
private final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    weak var owner: MacNotifier?

    init(owner: MacNotifier) { self.owner = owner }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // shown while KiteOS Phone is in front too (a phone window is, most of the time); a quiet one only listed
        let quiet = notification.request.content.userInfo[NotificationCategories.quietKey] as? Bool == true
        completionHandler(quiet ? [.list] : [.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let key = response.notification.request.identifier
        let category = response.notification.request.content.categoryIdentifier
        let action = response.actionIdentifier
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.owner?.handle(key: key, category: category, action: action) }
        }
        completionHandler()
    }
}
