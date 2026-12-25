import AppKit
import SwiftUI

/// `onSave` applies the saved file and returns what went wrong, or nil.
@MainActor
func makeSettingsWindow(onSave: @escaping () -> String?) -> NSWindow {
    let loaded = FantasmaConfigLoader.loadWithStatus()
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 470, height: 480),
        styleMask: [.titled, .closable],
        backing: .buffered,
        defer: false
    )
    window.title = "Fantasma Settings"
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: SettingsForm(
        config: loaded.config,
        readable: loaded.primaryReadable,
        onSave: onSave
    ))
    return window
}

private struct SettingsForm: View {
    private let readable: Bool
    private let onSave: () -> String?
    /// What the config file holds; edits are saved relative to it.
    @State private var saved: SettingsValues
    /// The file was written but not fully applied, so Save can retry.
    @State private var needsReload = false
    @State private var values: SettingsValues
    @State private var error: String?

    init(config: FantasmaConfig, readable: Bool, onSave: @escaping () -> String?) {
        let initial = SettingsValues(config)
        self.readable = readable
        self.onSave = onSave
        // A new form is created on each reopen so it reads the current config.
        _saved = State(initialValue: initial)
        _values = State(initialValue: initial)
        _error = State(initialValue: readable ? nil : "The config file could not be read.")
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Desktop") {
                    Toggle("Show menu-bar icon", isOn: $values.menuBarIcon)
                        .accessibilityIdentifier("settings-show-menu-bar")
                    TextField("Command", text: $values.command, prompt: Text("Default login shell"))
                }
                Section("Floater") {
                    TextField("Show or hide shortcut", text: $values.hotkey, prompt: Text("cmd+grave"))
                    Toggle("Keep shell when hidden", isOn: $values.keepShell)
                    Toggle("Remember size and position", isOn: $values.rememberFrame)
                    TextField("Width (pt)", text: $values.width, prompt: Text("560"))
                    TextField("Height (pt)", text: $values.height, prompt: Text("360"))
                    TextField("Left offset (pt)", text: $values.x, prompt: Text("Centered"))
                    TextField("Top offset (pt)", text: $values.y, prompt: Text("110"))
                    Text("Set both offsets for custom placement. Size and placement changes apply on relaunch.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .disabled(!readable)

            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if let error {
                    Text(error)
                        .foregroundStyle(.red)
                }
                HStack {
                    Button("Show Config in Finder", action: revealConfig)
                    Spacer()
                    Button("Save", action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!readable || (values == saved && !needsReload))
                        .accessibilityIdentifier("settings-save")
                }
            }
            .padding()
        }
        .frame(width: 470, height: 480)
    }


    private func revealConfig() {
        do {
            let url = try FantasmaConfigLoader.ensureDefaultFile()
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save() {
        guard readable else { return }
        do {
            try FantasmaConfigLoader.saveSettings(values.changes(from: saved))
            saved = values
            error = onSave()
            needsReload = error != nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
