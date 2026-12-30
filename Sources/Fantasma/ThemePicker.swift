import AppKit
import GhosttyTheme
import SwiftUI

/// A labelled button that shows the current theme and opens a searchable list.
struct ThemePicker: View {
    let label: String
    let identifier: String
    @Binding var name: String
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(label) {
                Button {
                    isOpen = true
                } label: {
                    Text(name).lineLimit(1).truncationMode(.middle)
                }
                .accessibilityLabel("\(label): \(name)")
                .accessibilityIdentifier(identifier)
                .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                    ThemeList(current: name) { picked in
                        name = picked
                        isOpen = false
                    }
                }
            }
            ThemePreview(theme: ThemeCatalog.bundled.resolve(name))
            if ThemeCatalog.bundled.theme(named: name) == nil {
                Text("“\(name)” isn’t a bundled theme, so the terminal shows \(ThemeCatalog.fallback.name).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Pure state for `ThemeList` filtering, highlight tracking, and keyboard navigation.
struct ThemeListState {
    let catalog: ThemeCatalog
    private(set) var query: String = ""
    private(set) var highlighted: String?

    init(current: String, catalog: ThemeCatalog = .bundled) {
        self.catalog = catalog
        self.highlighted = catalog.theme(named: current)?.name
    }

    var filteredThemes: [GhosttyThemeDefinition] {
        catalog.search(query)
    }

    mutating func updateQuery(_ newQuery: String) {
        query = newQuery
        highlighted = filteredThemes.first?.name
    }

    mutating func move(_ step: Int) {
        let themes = filteredThemes
        guard !themes.isEmpty else { return }
        let index = themes.firstIndex { $0.name == highlighted }
        let next = index.map { min(max($0 + step, 0), themes.count - 1) } ?? 0
        highlighted = themes[next].name
    }
}

private struct ThemeList: View {
    let pick: (String) -> Void
    @State private var state: ThemeListState

    init(current: String, pick: @escaping (String) -> Void) {
        self.pick = pick
        _state = State(initialValue: ThemeListState(current: current))
    }

    var body: some View {
        let themes = state.filteredThemes
        VStack(spacing: 0) {
            ThemeSearchField(
                text: Binding(
                    get: { state.query },
                    set: { state.updateQuery($0) }
                ),
                move: { step in state.move(step) },
                submit: { if let highlighted = state.highlighted { pick(highlighted) } }
            )
            .padding(10)
            Divider()
            if themes.isEmpty {
                Text("No themes match “\(state.query)”.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(themes) { theme in
                                ThemeRow(theme: theme, isHighlighted: theme.name == state.highlighted) {
                                    pick(theme.name)
                                }
                            }
                        }
                    }
                    .onAppear { if let highlighted = state.highlighted { proxy.scrollTo(highlighted, anchor: .center) } }
                    .onChange(of: state.highlighted) { _, name in if let name { proxy.scrollTo(name) } }
                }
            }
        }
        .frame(width: 320, height: 340)
    }
}

private struct ThemeRow: View {
    let theme: GhosttyThemeDefinition
    let isHighlighted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text("Aa")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color(themeHex: theme.foreground))
                    .frame(width: 28, height: 20)
                    .background(Color(themeHex: theme.background), in: RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.separator))
                // The form row around the picker would make it grey.
                Text(theme.name).lineLimit(1).foregroundStyle(Color.primary)
                Spacer(minLength: 8)
                HStack(spacing: 0) {
                    ForEach(1..<7) { index in
                        Color(themeHex: theme.palette[index] ?? theme.foreground).frame(width: 9, height: 12)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(isHighlighted ? Color.accentColor.opacity(0.25) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
        .accessibilityIdentifier("theme-row-\(theme.name)")
    }
}

/// Sample text and the 16 ANSI colors on the theme's background.
private struct ThemePreview: View {
    let theme: GhosttyThemeDefinition

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            (Text("~/code ").foregroundColor(color(4)) + Text("$ ").foregroundColor(color(2))
                + Text("git status").foregroundColor(Color(themeHex: theme.foreground)))
            (Text("modified: ").foregroundColor(color(1))
                + Text("README.md").foregroundColor(Color(themeHex: theme.foreground)))
            VStack(spacing: 2) {
                ForEach([0, 8], id: \.self) { row in
                    HStack(spacing: 2) {
                        ForEach(0..<8) { column in color(row + column).frame(height: 8) }
                    }
                }
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(themeHex: theme.background), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of \(theme.name)")
    }

    private func color(_ index: Int) -> Color {
        Color(themeHex: theme.palette[index] ?? theme.foreground)
    }
}

/// AppKit's search field, because its arrow keys can drive the list while it
/// keeps the keyboard.
private struct ThemeSearchField: NSViewRepresentable {
    @Binding var text: String
    let move: (Int) -> Void
    let submit: () -> Void

    func makeNSView(context: Context) -> NSSearchField {
        let field = FocusedSearchField()
        field.placeholderString = "Search themes"
        field.setAccessibilityLabel("Search themes")
        field.setAccessibilityIdentifier("theme-search")
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: ThemeSearchField
        init(_ parent: ThemeSearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.insertNewline(_:)): parent.submit()
            default: return false
            }
            return true
        }
    }

    private final class FocusedSearchField: NSSearchField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // The popover makes its window key after adding the content.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.window?.makeFirstResponder(self)
            }
        }
    }
}

extension Color {
    /// A catalog color such as "282a36".
    init(themeHex hex: String) {
        let value = UInt32(hex.drop { $0 == "#" }, radix: 16) ?? 0
        self.init(
            .sRGB,
            red: Double(value >> 16 & 0xFF) / 255,
            green: Double(value >> 8 & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
