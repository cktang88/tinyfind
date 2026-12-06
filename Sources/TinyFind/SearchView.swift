import AppKit
import SearchCore
import SwiftUI
import UniformTypeIdentifiers

/// The search bar alone until you type, then it grows to fit the results.
/// The window stays as big as the panel can get, so the panel can grow and shrink smoothly inside it.
struct SearchView: View {
    static let biggest = CGSize(width: 680 + 80, height: 60 + 1 + listHeight(rows: 9) + 1 + 34 + 80)
    @ObservedObject var model: SearchModel
    @ObservedObject var models: ModelSetup
    let openSettings: () -> Void
    @FocusState private var typing: Bool

    private var mode: SearchMode { model.mode }
    private var isReading: Bool { model.notice == .reading }

    /// The typed words. A described search's "?" is not a word.
    private var words: [String] {
        (mode.description(in: model.query) ?? model.query).split(whereSeparator: { $0 == " " || $0 == "/" }).map(String.init)
    }

    /// Right after opening, the first search is still running: show the bar alone, not "No matches".
    private var waitingForFirstResults: Bool {
        model.resultsQuery.isEmpty && model.notice == nil
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            if isReading || (!words.isEmpty && !waitingForFirstResults) {
                Divider()
                if isReading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .accessibilityLabel("Reading files")
                } else if model.results.isEmpty {
                    Text(model.notice == .modelUnavailable ? "Described search needs its models. Open Settings from the menu bar." : "No matches")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 64)
                } else {
                    resultList
                    Divider()
                    footer
                }
            }
        }
        .frame(width: 680)
        .modifier(SystemBackground())
        .animation(isReading ? nil : .easeOut(duration: 0.15), value: words.isEmpty ? -1 : min(model.results.count, 9))
        .padding(40)  // room for the system shadow, which the window edge would otherwise cut off
        .frame(maxHeight: .infinity, alignment: .top)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in typing = true }
        .onChange(of: models.canDescribe) { _, _ in model.search() }
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(mode.placeholder, text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 24, weight: .light))
                .focused($typing)
            if words.isEmpty {
                Text(model.status).font(.callout).foregroundStyle(.tertiary)
            }
            modeSwitch
        }
        .padding(.horizontal, 18)
        .frame(height: 60)
    }

    private var modeSwitch: some View {
        let selection = Binding(get: { mode.canDescribe && mode.describing }, set: { describing in
            if model.selectMode(describing: describing) {
                typing = true
            } else {
                openSettings()
            }
        })
        return Picker("Search mode", selection: selection) {
            Text("Name").tag(false)
            Text("Describe").tag(true)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
        .focusable(false)
        .help(models.canDescribe ? "Press Tab to switch between Name and Describe." : "Set up described search in Settings.")
    }

    private var resultList: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(model.results.enumerated()), id: \.offset) { index, path in
                        ResultRow(path: path, dates: model.dates[path], words: words, isSelected: index == model.selected) { model.iconFrames[index] = $0 }
                            .id(index)
                            .onContinuousHover { if case .active = $0 { model.hover(index) } }
                            .onTapGesture { model.selected = index; model.open(inFinder: false) }
                            .gesture(DragGesture(minimumDistance: 4).onChanged { _ in FileDrag.start(path) })
                    }
                }
                .padding(8)
            }
            .frame(height: Self.listHeight(rows: min(model.results.count, 9)))
            .onChange(of: model.selected) { _, index in if !model.pickedByMouse { scroller.scrollTo(index) } }
        }
    }

    private static func listHeight(rows: Int) -> CGFloat {
        CGFloat(rows) * 50 + 14
    }

    private var footer: some View {
        HStack(spacing: 16) {
            Text(model.status)
            Spacer()
            KeyHint(key: "↩", label: "Open")
            KeyHint(key: "⌘↩", label: "Show in Finder")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 34)
    }
}

/// Whatever this macOS draws for floating panels: Liquid Glass on macOS 26, the frosted material before it.
private struct SystemBackground: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)  // draws its own shadow
        } else {
            content.background(.regularMaterial, in: shape).shadow(color: .black.opacity(0.25), radius: 20, y: 8)
        }
    }
}

private struct ResultRow: View {
    let path: String
    let dates: FileDates?
    let words: [String]
    let isSelected: Bool
    let iconMoved: (CGRect) -> Void  // where the icon is in the window, for Quick Look to grow out of

    var body: some View {
        let url = URL(fileURLWithPath: path)
        HStack(spacing: 12) {
            Image(nsImage: icon(for: url))
                .resizable()
                .frame(width: 32, height: 32)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { iconMoved($0) }
            VStack(alignment: .leading, spacing: 2) {
                Text(highlighted(url.lastPathComponent))
                    .font(.system(size: 14))
                    .lineLimit(1)
                Text(highlighted(folderName(of: url)))
                    .font(.system(size: 11))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                if let created = dates?.created {
                    Text("Created \(created.formatted(date: .abbreviated, time: .omitted))")
                }
                if let edited = dates?.edited {
                    Text("Edited \(editedText(edited))")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(secondary)
        }
        .foregroundStyle(isSelected ? .white : .primary)
        .padding(.horizontal, 10)
        .frame(height: 48)
        .background(isSelected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
    }

    /// "5 minutes ago" for the last week, a date before that, since "last year" says too little.
    private func editedText(_ date: Date) -> String {
        date.timeIntervalSinceNow > -7 * 24 * 3600 ? date.formatted(.relative(presentation: .named)) : date.formatted(date: .abbreviated, time: .omitted)
    }

    private var secondary: AnyShapeStyle {
        isSelected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary)
    }

    /// Where the file is, the way Finder names it: ~/Documents, or iCloud Drive/Notes.
    private func folderName(of url: URL) -> String {
        let folder = url.deletingLastPathComponent().path
        guard folder.hasPrefix(iCloudDrive) else { return (folder as NSString).abbreviatingWithTildeInPath }
        return "iCloud Drive" + folder.dropFirst(iCloudDrive.count)
    }

    /// Makes each typed word bold where it appears.
    private func highlighted(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        for word in words {
            if let range = result.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
                result[range].inlinePresentationIntent = .stronglyEmphasized
            }
        }
        return result
    }
}

private struct KeyHint: View {
    let key: String
    let label: String

    var body: some View {
        HStack(spacing: 5) {
            Text(key)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            Text(label)
        }
    }
}

/// One icon per file type, so scrolling never waits on macOS. Apps keep their own icons.
/// Each path's file-or-folder check is kept too: rows redraw often, and asking the disk each time lags.
private var iconCache: [String: NSImage] = [:]
private var isFolderCache: [String: Bool] = [:]

private func icon(for url: URL) -> NSImage {
    let ext = url.pathExtension.lowercased()
    if ext == "app" { return iconCache[url.path] ?? cache(NSWorkspace.shared.icon(forFile: url.path), as: url.path) }
    let isFolder = isFolderCache[url.path] ?? {
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        isFolderCache[url.path] = isFolder
        return isFolder
    }()
    let key = isFolder ? "/folder" : ext
    if let cached = iconCache[key] { return cached }
    let type = isFolder ? UTType.folder : (UTType(filenameExtension: ext) ?? .data)
    return cache(NSWorkspace.shared.icon(for: type), as: key)
}

private func cache(_ image: NSImage, as key: String) -> NSImage {
    iconCache[key] = image
    return image
}
