import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The search bar alone until you type, then it grows to fit the results. The window takes its size.
struct SearchView: View {
    @ObservedObject var model: SearchModel
    @FocusState private var typing: Bool

    private var words: [String] {
        model.query.split(whereSeparator: { $0 == " " || $0 == "/" }).map(String.init)
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            if !words.isEmpty {
                Divider()
                if model.results.isEmpty {
                    Text("No matches")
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
        .padding(40)  // room for the system shadow, which the window edge would otherwise cut off
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in typing = true }
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search files", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 24, weight: .light))
                .focused($typing)
            if words.isEmpty {
                Text(model.status).font(.callout).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 60)
    }

    private var resultList: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(model.results.enumerated()), id: \.offset) { index, path in
                        ResultRow(path: path, words: words, isSelected: index == model.selected)
                            .id(index)
                            .onContinuousHover { if case .active = $0 { model.hover(index) } }
                            .onTapGesture { model.selected = index; model.open(inFinder: false) }
                    }
                }
                .padding(8)
            }
            .frame(height: min(CGFloat(model.results.count) * 50 + 14, 9 * 50 + 14))
            .onChange(of: model.selected) { _, index in scroller.scrollTo(index) }
        }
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
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}

private struct ResultRow: View {
    let path: String
    let words: [String]
    let isSelected: Bool

    var body: some View {
        let url = URL(fileURLWithPath: path)
        HStack(spacing: 12) {
            Image(nsImage: icon(for: url))
                .resizable()
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(highlighted(url.lastPathComponent))
                    .font(.system(size: 14))
                    .lineLimit(1)
                Text(highlighted((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath))
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(isSelected ? .white : .primary)
        .padding(.horizontal, 10)
        .frame(height: 48)
        .background(isSelected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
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
