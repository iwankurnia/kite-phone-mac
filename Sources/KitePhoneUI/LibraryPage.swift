// What the Photos, Files and Manage pages share (KiteOS pages.Page, head_row, scanning, DragOut; Windows
// UI/LibraryPage.cs). Battery: nothing is read until a page is shown, and nothing runs while it is not; a drag
// copies only what it carries.
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import KitePhoneCore

@MainActor
class LibraryModel: ObservableObject {
    weak var host: PhoneModel?
    var lib: PhoneLibrary? { host?.agent.library }
    var window: NSWindow? { host?.window }

    /// The phone shown (its id) while it is connected, else nil (KiteOS Page.key / Page.lib).
    @Published private(set) var phoneId: String?
    @Published private(set) var loading = false
    @Published var emptyText = ""
    @Published private(set) var working = false
    @Published private(set) var progressText = ""
    /// nil while the copy has not said how far it is.
    @Published private(set) var progressValue: Double?
    @Published var dropTargeted = false
    private(set) var isShown = false
    /// Changes whenever the phone changes: answers for an earlier one are dropped.
    private(set) var generation = 0
    private var works = 0
    /// A drag out of this page is under way.
    var dragging = false
    /// Copies of several files (KiteOS Page.copy_progress; owner, 2026-12-15: "when copy many files, please show
    /// progress bar"): a bar at the page's foot counting files as each ends; copies at once add up in one bar.
    @Published private(set) var copyTotal = 0
    @Published private(set) var copyDone = 0
    @Published private(set) var copyVerb = ""

    /// KiteOS Page.set_phone: the same phone (under another adb name) carries on as it is; another phone, or
    /// the phone gone, starts again.
    func setPhone(_ phone: PhoneInfo?) {
        let key = phone?.connected == true ? phone?.id : nil
        guard key != phoneId else { return }
        phoneId = key
        generation += 1
        loading = false
        copyTotal = 0
        copyDone = 0
        reset()
        if isShown && key != nil { load() }
    }

    func showNow(_ on: Bool) {
        isShown = on
        if on && phoneId != nil { load() }
    }

    /// KiteOS pages.scanning: the rescan's arrow turns.
    func busy(_ on: Bool) { loading = on }

    func showEmpty(_ text: String) { if emptyText != text { emptyText = text } }

    func note(_ text: String, _ kind: String? = nil) { host?.note(text, kind) }

    /// A long copy: the strip under the head shows how far it is.
    func beginWork(_ words: String) -> @MainActor (Double) -> Void {
        works += 1
        progressText = words
        progressValue = nil
        working = true
        return { [weak self] p in self?.progressValue = min(max(p, 0), 1) }
    }

    func endWork() {
        works = max(0, works - 1)
        if works == 0 {
            working = false
            progressValue = nil
        }
    }

    /// KiteOS Page.copy_progress: for a copy of N files (two or more) the bar at the page's foot shows; the step
    /// returned is called as each file ends, copied or not (one file: no bar, the banner and the strip say it). A
    /// step from before the phone changed, or one called more than N times, does nothing.
    func copyProgress(_ verb: String, _ n: Int) -> @MainActor () -> Void {
        guard n >= 2 else { return {} }
        copyTotal += n
        copyVerb = verb
        let gen = generation
        var left = n
        return { [weak self] in
            guard let self, gen == self.generation, left > 0 else { return }
            left -= 1
            self.copyDone += 1
            if self.copyDone >= self.copyTotal {
                self.copyTotal = 0
                self.copyDone = 0
            }
        }
    }

    /// A cache folder (KiteOS library.cache_dir), emptied first when FRESH.
    func cacheFolder(fresh: Bool, _ parts: String...) -> String {
        var folder = Paths.cacheDir
        for p in parts { folder = Paths.join(folder, p) }
        if fresh { try? FileManager.default.removeItem(atPath: folder) }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        return folder
    }

    // the page's own
    func reset() {}
    func load() {}
    /// Read the phone again and change only what changed.
    func rescan() { load() }
    func dropped(_ paths: [String]) {}

    /// Files dropped on the page (from Finder: file URLs; our own drags carry only promises and are not taken).
    func takeDrop(_ providers: [NSItemProvider]) -> Bool {
        let wanted = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !wanted.isEmpty, !dragging else { return false }
        Task { @MainActor in
            var paths: [String] = []
            for p in wanted {
                if let url = await Self.fileURL(p) { paths.append(url.path) }
            }
            if !paths.isEmpty { self.dropped(paths) }
        }
        return true
    }

    private static func fileURL(_ p: NSItemProvider) async -> URL? {
        await withCheckedContinuation { c in
            _ = p.loadObject(ofClass: NSURL.self) { obj, _ in
                c.resume(returning: (obj as? NSURL).map { $0 as URL })
            }
        }
    }
}

/// The parts every library page has: the progress strip, the empty-state words over the body and the drop
/// highlight (Windows LibraryPage.Build).
struct LibraryFrame<Head: View, Bar: View, Body: View>: View {
    @ObservedObject var model: LibraryModel
    @ViewBuilder var head: Head
    @ViewBuilder var bar: Bar
    @ViewBuilder var content: Body

    var body: some View {
        VStack(spacing: 0) {
            head
            if model.working {
                HStack(spacing: 12) {
                    Text(model.progressText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let v = model.progressValue {
                        ProgressView(value: v).progressViewStyle(.linear)
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
            }
            bar
            ZStack(alignment: .top) {
                content
                if !model.emptyText.isEmpty {
                    Text(model.emptyText)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)
                        .padding(.horizontal, 24)
                        .padding(.top, 28)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if model.copyTotal > 0 {
                // KiteOS Page.copy_bar: counts files, not bytes
                ProgressView(value: Double(min(model.copyDone, model.copyTotal)), total: Double(model.copyTotal)) {
                    Text("\(model.copyVerb): \(model.copyDone) of \(model.copyTotal)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .progressViewStyle(.linear)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 14)
            }
        }
        .overlay {
            if model.dropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.06)))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $model.dropTargeted) { providers in
            model.takeDrop(providers)
        }
    }
}

/// A title with its count beside it (KiteOS head_row).
struct TitleAndCount: View {
    let title: String
    let count: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            PageTitle(text: title)
            if !count.isEmpty {
                Text(count).foregroundStyle(.secondary)
            }
        }
    }
}
