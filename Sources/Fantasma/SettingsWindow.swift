import AppKit
import SwiftUI

/// `onSave` applies the saved file and returns what went wrong, or nil.
@MainActor
func makeSettingsWindow(onSave: @escaping () -> String?) -> NSWindow {
    let loaded = FantasmaConfigLoader.loadWithStatus()
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 470, height: 560),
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

@MainActor
private func fixedPitchFontFamilies() -> [String] {
    let names = NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []
    let families = Set(names.compactMap { NSFont(name: $0, size: 12)?.familyName })
    return families.filter { !$0.hasPrefix(".") }.sorted()
}

/// The picker lists fixed-pitch families only, but the config can name any font.
@MainActor
private func isInstalled(_ font: String) -> Bool {
    NSFont(name: font, size: 12) != nil
        || NSFontManager.shared.availableFontFamilies.contains { $0.caseInsensitiveCompare(font) == .orderedSame }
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
    private let fontFamilies = fixedPitchFontFamilies()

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
                Section("Appearance") {
                    if values.usesThemePair {
                        ThemePicker(label: "Light theme", identifier: "settings-theme-light", name: $values.themeLight)
                        ThemePicker(label: "Dark theme", identifier: "settings-theme-dark", name: $values.themeDark)
                    } else {
                        ThemePicker(label: "Theme", identifier: "settings-theme", name: $values.theme)
                    }
                    Toggle("Different themes for light and dark", isOn: $values.usesThemePair)
                        .accessibilityIdentifier("settings-theme-pair")
                    TextField("Font size (pt)", text: $values.fontSize, prompt: Text("13"))
                    Picker("Font", selection: $values.fontFamily) {
                        Text("Default").tag("")
                        if !values.fontFamily.isEmpty, !fontFamilies.contains(values.fontFamily) {
                            Text(isInstalled(values.fontFamily) ? values.fontFamily : "\(values.fontFamily) (not installed)")
                                .tag(values.fontFamily)
                        }
                        ForEach(fontFamilies, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Padding (pt)", text: $values.padding, prompt: Text("8"))
                        .accessibilityIdentifier("settings-padding")
                    Text("Themes apply to open terminals. A new font or padding applies to terminals opened later.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Desktop") {
                    Toggle("Show menu-bar icon", isOn: $values.menuBarIcon)
                        .accessibilityIdentifier("settings-show-menu-bar")
                    TextField("Command", text: $values.command, prompt: Text("Default login shell"))
                    TextField("Notify after (seconds)", text: $values.notifyAfter, prompt: Text("10"))
                    Text("Tells you when a command this long ends while you are elsewhere. 0 turns it off.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Floater") {
                    TextField("Show or hide shortcut", text: $values.hotkey, prompt: Text("cmd+grave"))
                    Text("""
                    Join cmd, ctrl, alt or shift to a key with +. Keys are letters, digits, f1 to f20, grave, space, \
                    tab, return, escape, backspace, forwarddelete, up, down, left, right, home, end, pageup, pagedown and punctuation \
                    names such as backslash. Only f1 to f20 work alone.
                    """)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
                Section("Terminal") {
                    Toggle("Copy on select", isOn: $values.copyOnSelect)
                        .accessibilityIdentifier("settings-copy-on-select")
                    Toggle("Open links on ⌘-click", isOn: $values.linkUrl)
                        .accessibilityIdentifier("settings-link-url")
                    Toggle("Shell integration (zsh)", isOn: $values.shellIntegration)
                        .accessibilityIdentifier("settings-shell-integration")
                    Text("These apply to terminals opened later. Notices for long commands need shell integration.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Tiled windows") {
                    Toggle("Show title bar", isOn: $values.normalTitleBar)
                        .accessibilityIdentifier("settings-normal-title-bar")
                    Text("Applies to windows opened later.")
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
        .frame(width: 470, height: 560)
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
