// The Phone window's content (Windows UI/PhoneWindow.xaml): the banners (the newest message, then a note for
// each other device), then the page: the phone page (its column at the left, the tabs' pages at the right),
// Phone settings, pairing, or the missing tools.
import AppKit
import SwiftUI
import KitePhoneCore

struct RootView: View {
    @ObservedObject var model: PhoneModel

    var body: some View {
        VStack(spacing: 0) {
            banners
            page
        }
        .frame(minWidth: 980, minHeight: 560)
    }

    @ViewBuilder private var banners: some View {
        let other = model.state.other
        if model.banner != nil || !other.isEmpty {
            VStack(spacing: 6) {
                if let b = model.banner {
                    BannerView(text: b.text, kind: b.kind) { model.banner = nil }
                        .id(b.id)
                }
                // KiteOS show_other: a note for each other device plugged in
                ForEach(Array(other.enumerated()), id: \.offset) { _, o in
                    BannerView(text: Words.other[o.why] ?? o.why, kind: "warning")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(nsColor: .windowBackgroundColor))
            Divider()
        }
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case "tools":
            ToolsPage()
        case "pair":
            PairPage(model: model)
        case "settings":
            SettingsPage(model: model)
        case "main":
            HStack(spacing: 0) {
                SideColumn(model: model)
                    .background(VisualEffect(material: .sidebar, blending: .behindWindow))
                Divider()
                tabPage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .controlBackgroundColor))
            }
        default:
            Color.clear
        }
    }

    @ViewBuilder private var tabPage: some View {
        switch model.tab {
        case "photos": PhotosPage(model: model.photos)
        case "files": FilesPage(model: model.files)
        case "manage": ManagePage(model: model.manage)
        default: AppsPage(model: model)
        }
    }
}
