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
                            AppTile(app: a) { model.launch(a.package) }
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

/// One app: its icon and name; a click opens it in its own window.
struct AppTile: View {
    let app: AppEntry
    let open: () -> Void
    private let hover = State(initialValue: false)

    var body: some View {
        Button(action: open) {
            VStack(spacing: 6) {
                AppIcon(path: app.icon, size: 48)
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
        .accessibilityLabel(app.label)
    }
}
