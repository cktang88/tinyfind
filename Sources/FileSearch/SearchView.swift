import AppKit
import SwiftUI

struct SearchView: View {
    @ObservedObject var model: SearchModel
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            TextField("Search files", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 22))
                .focused($typing)
                .padding(16)
            Divider()
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(model.results.enumerated()), id: \.offset) { index, path in
                            ResultRow(path: path, isSelected: index == model.selected)
                                .id(index)
                                .onTapGesture { model.selected = index; model.open(inFinder: false) }
                        }
                    }
                    .padding(6)
                }
                .onChange(of: model.selected) { _, index in scroller.scrollTo(index) }
            }
            Divider()
            Text("\(model.status)    ⏎ open    ⌘⏎ show in Finder")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(8)
        }
        .frame(width: 640, height: 420)
        .onAppear { typing = true }
    }
}

private struct ResultRow: View {
    let path: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(URL(fileURLWithPath: path).lastPathComponent)
                    .lineLimit(1)
                Text((URL(fileURLWithPath: path).deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(isSelected ? Color.accentColor.opacity(0.3) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }
}
