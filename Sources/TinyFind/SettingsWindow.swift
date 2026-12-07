import AppKit
import SearchCore
import SwiftUI

func makeSettingsWindow(models: ModelSetup) -> NSWindow {
    let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(models: models)))
    window.title = "TinyFind Settings"
    window.styleMask = [.titled, .closable]
    window.isReleasedWhenClosed = false
    return window
}

private struct SettingsView: View {
    @ObservedObject var models: ModelSetup
    @AppStorage(SmartSearchSetting.key) private var smartSearch = false
    @AppStorage("CommandSpace") private var commandSpace = true

    var body: some View {
        Form {
            Section {
                Toggle("Described search", isOn: $smartSearch)
                Text("Find a file by what it says. Downloads \(megabytes(ModelFiles.size)) of models from Hugging Face: blink-8M, and LiquidAI's LFM2.5-ColBERT-350M under the LFM Open License v1.0. With llama.cpp installed, it also downloads LiquidAI's d1-2B (\(megabytes(ModelFiles.d1[0].size)), same license) to pick the best of the top 5.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if smartSearch {
                    modelStatus
                } else if models.bytesOnDisk > 0 {
                    Button("Remove downloaded models (\(megabytes(models.bytesOnDisk)))") { models.remove() }
                }
            }
            Section {
                Toggle("Open with ⌘Space", isOn: $commandSpace)
                Text("When off, ⌥Space opens TinyFind. Applies the next time TinyFind starts.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize()
        .onChange(of: smartSearch) { _, on in on ? models.start() : models.cancel() }
    }

    @ViewBuilder private var modelStatus: some View {
        switch models.state {
        case .downloading(let done, let total):
            HStack {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                Text(total == 0 ? "Checking files…" : "\(megabytes(done)) of \(megabytes(total))").monospacedDigit().foregroundStyle(.secondary)
                Button("Cancel") { smartSearch = false }
            }
        case .failed(let message):
            HStack {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                Spacer()
                Button("Retry") { models.start() }
            }
        case .idle where models.ready:
            Label("Model ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .idle:
            Button("Download model") { models.start() }
        }
    }

    private func megabytes(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }
}
