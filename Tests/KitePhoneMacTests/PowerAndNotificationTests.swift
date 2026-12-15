// Power mode mapping (KiteOS /run/kite/power values; Windows Win/PowerInfo.cs) and notification building
// (Windows Win/Notifier.cs; KiteOS extras.py show_note), without a notification centre.
import Testing
import UserNotifications
import KitePhoneCore
@testable import KitePhoneMac

@Test func powerModes() {
    #expect(PowerMode.mode(lowPower: true, providing: "AC Power", hasBattery: true) == "saving")
    #expect(PowerMode.mode(lowPower: true, providing: nil, hasBattery: false) == "saving")
    #expect(PowerMode.mode(lowPower: false, providing: "AC Power", hasBattery: true) == "ac")
    #expect(PowerMode.mode(lowPower: false, providing: "Battery Power", hasBattery: true) == "balanced")
    #expect(PowerMode.mode(lowPower: false, providing: "UPS Power", hasBattery: true) == "balanced")
    #expect(PowerMode.mode(lowPower: false, providing: nil, hasBattery: false) == "ac")   // a desktop Mac
}

@MainActor @Test func powerReadsThisMac() {
    TestHome.ensure()
    let p = MacPower()
    #expect(["ac", "balanced", "saving"].contains(p.mode))
}

@Test func noteWords() {
    let n = PhoneNoteText.make(app: "WhatsApp", title: "Ana", text: "See you at 7")
    #expect(n == PhoneNoteText(title: "Ana", subtitle: "WhatsApp", body: "See you at 7"))
    // no title: the app's name is the title (KiteOS summary)
    let plain = PhoneNoteText.make(app: "Gmail", title: "", text: "3 new messages")
    #expect(plain == PhoneNoteText(title: "Gmail", subtitle: "", body: "3 new messages"))
    let long = PhoneNoteText.make(app: "A", title: "T", text: String(repeating: "x", count: 1500))
    #expect(long.body.count == 1000 && long.body.hasSuffix("…"))
}

@Test func categoriesPerButtonSet() {
    var c = NotificationCategories()
    let (none, newNone) = c.category(for: [])
    #expect(none.identifier == "phone" && newNone)
    #expect(none.actions.isEmpty)
    #expect(none.options.contains(.customDismissAction))      // dismissed → DISMISS on the phone

    let buttons: [(index: Int, title: String)] = [(0, "Reply"), (1, "Mark as read")]
    let (a, newA) = c.category(for: buttons)
    #expect(newA)
    #expect(a.identifier.hasPrefix("phone.") && a.identifier.count == 6 + 16)
    #expect(a.actions.map(\.identifier) == ["press-0", "press-1"])
    #expect(a.actions.map(\.title) == ["Reply", "Mark as read"])
    #expect(a.options.contains(.customDismissAction))
    // the same buttons: the same category, not new
    let (again, newAgain) = c.category(for: [(0, "Reply"), (1, "Mark as read")])
    #expect(again.identifier == a.identifier && !newAgain)
    // another order or index: another category
    let (b, _) = c.category(for: [(1, "Reply"), (0, "Mark as read")])
    #expect(b.identifier != a.identifier)
    // blank titles skipped, at most 3
    let (d, _) = c.category(for: [(0, " "), (1, "One"), (2, "Two"), (3, "Three"), (4, "Four")])
    #expect(d.actions.map(\.identifier) == ["press-1", "press-2", "press-3"])
    #expect(NotificationCategories.identifier([(0, "  ")]) == "phone")
    // the whole set the centre is given: every phone category and the agent's
    #expect(c.all.count == 5)
    #expect(c.all.contains { $0.identifier == NotificationCategories.agent })
}

@Test func buttonIndexFromTheAction() {
    #expect(NotificationCategories.index(ofAction: "press-2") == 2)
    #expect(NotificationCategories.index(ofAction: "press-x") == nil)
    #expect(NotificationCategories.index(ofAction: UNNotificationDefaultActionIdentifier) == nil)
}

@MainActor @Test func responsesReachTheAgent() {
    // no bundle here: the notifier shows nothing, but its answers are routed by category and action
    TestHome.ensure()
    let n = MacNotifier()
    var log: [String] = []
    n.onActivated = { log.append("open \($0)") }
    n.onButton = { log.append("press \($0) \($1)") }
    n.onDismissed = { log.append("dismissed \($0)") }
    n.handle(key: "0|com.whatsapp|1", category: "phone", action: UNNotificationDefaultActionIdentifier)
    n.handle(key: "0|com.whatsapp|1", category: "phone.0123456789abcdef", action: "press-1")
    n.handle(key: "0|com.whatsapp|1", category: "phone", action: UNNotificationDismissActionIdentifier)
    n.handle(key: "kite.agent.0", category: NotificationCategories.agent, action: UNNotificationDefaultActionIdentifier)
    #expect(log == ["open 0|com.whatsapp|1", "press 0|com.whatsapp|1 1", "dismissed 0|com.whatsapp|1"])
    // and showing does nothing without a bundle (no crash, no centre)
    n.notify("Pixel 8 is connected")
    n.showPhoneNotification(key: "k", phoneId: "p1", package: "com.whatsapp", app: "WhatsApp", title: "Ana",
                            text: "Hi", iconPng: "", picturePng: "", buttons: [(0, "Reply")], quiet: false)
    // one already in the phone's tray when it connected (companion 1.0.44): quiet, under the same key
    n.showPhoneNotification(key: "k", phoneId: "p1", package: "com.whatsapp", app: "WhatsApp", title: "Ana",
                            text: "Hi", iconPng: "", picturePng: "", buttons: [], quiet: true)
    #expect(NotificationCategories.quietKey == "kite.quiet")
    n.removePhoneNotification(key: "k")
    n.removeAllPhoneNotifications()
}

@MainActor @Test func loginItemOffWithoutABundle() {
    TestHome.ensure()
    let l = MacLoginItem()
    #expect(!l.isOn)
    l.set(true)                                   // logs, registers nothing
    #expect(!l.isOn)
}
