// The Apps tab (KiteOS kite-phone build_apps' right side, fill_apps; Windows UI/AppsPage.cs): "Apps" stays at
// the top while the grid scrolls (a line under it once the grid has moved under it), a search field, the
// rescan (turning while the agent reads the apps), and 48 pt tiles; a click opens the app in its own window.
import AppKit
import SwiftUI
import KitePhoneCore

private struct ScrolledKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct AppsPage: View {
    @ObservedObject var model: PhoneModel
    private let under = State(initialValue: false)

    private var connected: Bool { model.phone?.connected == true }

    private var shown: [AppEntry] {
        // no apps while the phone is away (KiteOS, owner 2026-12-07)
        guard connected else { return [] }
        let term = model.appSearch.lowercased()
        guard !term.isEmpty else { return model.apps }
        return model.apps.filter { $0.label.localizedCaseInsensitiveContains(term) || $0.package.contains(term) }
    }

    private var empty: String {
        if !connected { return "The phone is not connected. Its apps show here when it is." }
        if model.apps.isEmpty {
            return model.phone?.refreshing == true ? "Reading the phone's apps..."
                : "The phone's apps show here once it is connected."
        }
        return shown.isEmpty ? "No app is called that." : ""
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHead {
                PageTitle(text: "Apps")
            } right: {
                SearchField(text: $model.appSearch, prompt: "Search apps", width: 200)
                RefreshButton(spinning: model.phone?.refreshing == true, help: "Read the phone's apps again") {
                    model.refreshApps()
                }
                .disabled(model.phone == nil)
            }
            Divider().opacity(under.wrappedValue ? 1 : 0)
            ScrollView {
                VStack(spacing: 0) {
                    GeometryReader { g in
                        Color.clear.preference(key: ScrolledKey.self, value: -g.frame(in: .named("apps")).minY)
                    }
                    .frame(height: 0)
                    if !empty.isEmpty {
                        Text(empty)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 520)
                            .padding(.horizontal, 24)
                            .padding(.top, 24)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 92), spacing: 4, alignment: .top)],
                              alignment: .leading, spacing: 4) {
                        ForEach(shown, id: \.package) { a in
                            AppTile(app: a, notes: model.noteCounts[a.package] ?? 0) { model.launch(a.package) }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 20)
                }
            }
            .coordinateSpace(name: "apps")
            .onPreferenceChange(ScrolledKey.self) { y in
                let now = y > 0.5
                if now != under.wrappedValue { under.wrappedValue = now }
            }
        }
    }
}

/// One app: its icon and name, and how many of its notifications are on this Mac (a red badge on the icon's top
/// right, as KiteOS Start); a click opens it in its own window.
struct AppTile: View {
    let app: AppEntry
    var notes = 0
    let open: () -> Void
    private let hover = State(initialValue: false)

    var body: some View {
        Button(action: open) {
            VStack(spacing: 6) {
                AppIcon(path: app.icon, size: 48)
                    .overlay(alignment: .topTrailing) {
                        if notes > 0 {
                            NoteBadgeView(text: NoteBadge.text(notes))
                                .offset(x: 7, y: -5)        // it stands half out past the icon's corner
                        }
                    }
                Text(app.label)
                    .font(.system(size: 12))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(width: 84)
            }
            .padding(.vertical, 8)
            .frame(width: 92)
            .frame(minHeight: 96, alignment: .top)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(hover.wrappedValue ? 0.07 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { hover.wrappedValue = $0 }
        .help(app.label)
        .accessibilityLabel(notes > 0 ? "\(app.label), \(notes) notification\(notes == 1 ? "" : "s")" : app.label)
    }
}

/// The red notification badge (KiteOS .kite-phone-badge: #e0323b, white bold text, round).
struct NoteBadgeView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 4)
            .frame(minWidth: 17, minHeight: 17)
            .background(Capsule().fill(Color(red: 0xe0 / 255.0, green: 0x32 / 255.0, blue: 0x3b / 255.0)))
            .accessibilityHidden(true)
    }
}
