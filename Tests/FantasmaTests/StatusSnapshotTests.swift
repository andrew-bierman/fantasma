import CoreGraphics
import Foundation
import XCTest
@testable import Fantasma

final class StatusSnapshotTests: XCTestCase {
    private func makeSampleSnapshot() -> StatusSnapshot {
        StatusSnapshot(
            appVersion: "0.9.0",
            pid: 4242,
            uptimeSeconds: 4_984,
            socketPath: "/Users/alice/Library/Application Support/Fantasma/ipc.sock",
            hotkey: "cmd+grave",
            activeTheme: "Dracula",
            configWarningCount: 1,
            windows: [
                WindowStatusEntry(
                    id: "float",
                    kind: .float,
                    visible: true,
                    pinned: true,
                    focused: true,
                    title: "fantasma — vim",
                    workingDirectory: "/Users/alice/Code/fantasma",
                    foregroundProcess: "vim",
                    isBusy: true,
                    frame: RectSnapshot(x: 100, y: 110, width: 560, height: 360)
                ),
                WindowStatusEntry(
                    id: "tiled-1",
                    kind: .tiled,
                    visible: true,
                    pinned: false,
                    focused: false,
                    title: "fantasma — ~/Code/org/workspace/packages/fantasma",
                    workingDirectory: "/Users/alice/Code/org/workspace/packages/fantasma",
                    foregroundProcess: "zsh",
                    isBusy: false,
                    frame: RectSnapshot(x: -120, y: 80, width: 960, height: 640)
                ),
                WindowStatusEntry(
                    id: "tiled-2",
                    kind: .tiled,
                    visible: false,
                    pinned: false,
                    focused: false,
                    title: "fantasma",
                    workingDirectory: nil,
                    foregroundProcess: nil,
                    isBusy: false,
                    frame: RectSnapshot(x: 0, y: 0, width: 800, height: 600)
                ),
            ]
        )
    }

    // MARK: - Codable Round-Trip & RectSnapshot

    func testCodableRoundTripCompactAndPretty() throws {
        let snapshot = makeSampleSnapshot()

        let compactData = try StatusSnapshotFormatter.encodeJSON(snapshot, pretty: false)
        let decodedCompact = try StatusSnapshotFormatter.decodeJSON(compactData)
        XCTAssertEqual(decodedCompact, snapshot)

        let prettyText = try StatusSnapshotFormatter.encodeJSONString(snapshot, pretty: true)
        let decodedPretty = try StatusSnapshotFormatter.decodeJSON(prettyText)
        XCTAssertEqual(decodedPretty, snapshot)

        XCTAssertEqual(decodedCompact.schemaVersion, StatusSnapshot.currentSchemaVersion)
        XCTAssertEqual(decodedCompact.busyWindowCount, 1)
        XCTAssertEqual(decodedCompact.visibleWindowCount, 2)
        XCTAssertEqual(decodedCompact.floatWindow?.id, "float")
        XCTAssertEqual(decodedCompact.tiledWindows.map(\.id), ["tiled-1", "tiled-2"])
    }

    func testCodableRoundTripDecodesExplicitNullOptionals() throws {
        let rawJSON = """
        {
          "schemaVersion": 1,
          "appVersion": "0.9.0",
          "pid": 1001,
          "uptimeSeconds": 0,
          "socketPath": "/Users/alice/ipc.sock",
          "hotkey": null,
          "activeTheme": "Dracula",
          "configWarningCount": 0,
          "windows": [
            {
              "id": "float",
              "kind": "float",
              "visible": false,
              "pinned": false,
              "focused": false,
              "title": "fantasma-float",
              "workingDirectory": null,
              "foregroundProcess": null,
              "isBusy": false,
              "frame": { "x": 0, "y": 0, "width": 560, "height": 360 }
            }
          ]
        }
        """

        let decoded = try StatusSnapshotFormatter.decodeJSON(rawJSON)
        XCTAssertNil(decoded.hotkey)
        XCTAssertEqual(decoded.windows.count, 1)
        XCTAssertNil(decoded.windows[0].workingDirectory)
        XCTAssertNil(decoded.windows[0].foregroundProcess)
    }

    func testRectSnapshotRoundsCGRectAndHandlesNonFiniteValues() {
        let rounded = RectSnapshot(rect: CGRect(x: -119.6, y: 44.4, width: 559.7, height: 360.2))
        XCTAssertEqual(rounded, RectSnapshot(x: -120, y: 44, width: 560, height: 360))
        XCTAssertEqual(rounded.formatted, "560x360@-120,44")

        let negativeSize = RectSnapshot(rect: CGRect(x: 10, y: 20, width: -50, height: -10))
        XCTAssertEqual(negativeSize, RectSnapshot(x: 10, y: 20, width: 0, height: 0))

        let nonFinite = RectSnapshot(
            rect: CGRect(x: .nan, y: .infinity, width: -.infinity, height: .nan)
        )
        XCTAssertEqual(nonFinite, RectSnapshot(x: 0, y: 0, width: 0, height: 0))
    }

    // MARK: - Sorted-Key JSON Determinism

    func testSortedKeyJSONEncodingIsDeterministicAndUnescaped() throws {
        let singleWindowSnapshot = StatusSnapshot(
            appVersion: "0.9.0",
            pid: 4242,
            uptimeSeconds: 3_661,
            socketPath: "/Users/alice/Library/Application Support/Fantasma/ipc.sock",
            hotkey: "cmd+grave",
            activeTheme: "Dracula",
            configWarningCount: 0,
            windows: [
                WindowStatusEntry(
                    id: "float",
                    kind: .float,
                    visible: true,
                    pinned: true,
                    focused: true,
                    title: "fantasma",
                    workingDirectory: "/Users/alice/Code/fantasma",
                    foregroundProcess: "vim",
                    isBusy: true,
                    frame: RectSnapshot(x: 100, y: 110, width: 560, height: 360)
                ),
            ]
        )

        let firstCompact = try StatusSnapshotFormatter.encodeJSON(singleWindowSnapshot, pretty: false)
        let secondCompact = try StatusSnapshotFormatter.encodeJSON(singleWindowSnapshot, pretty: false)
        XCTAssertEqual(firstCompact, secondCompact)

        let compactText = String(decoding: firstCompact, as: UTF8.self)
        XCTAssertFalse(compactText.contains("\n"), "Compact JSON must stay single-line for IPC framing")
        XCTAssertFalse(compactText.contains("\\/"), "Paths should not escape forward slashes")
        XCTAssertTrue(compactText.contains("\"/Users/alice/Code/fantasma\""))

        let firstPretty = try StatusSnapshotFormatter.encodeJSONString(singleWindowSnapshot, pretty: true)
        let secondPretty = try StatusSnapshotFormatter.encodeJSONString(singleWindowSnapshot, pretty: true)
        XCTAssertEqual(firstPretty, secondPretty)
        XCTAssertTrue(firstPretty.contains("\n"))

        assertKeysInOrder(
            [
                "activeTheme",
                "appVersion",
                "configWarningCount",
                "hotkey",
                "pid",
                "schemaVersion",
                "socketPath",
                "uptimeSeconds",
                "windows",
            ],
            in: compactText
        )
        assertKeysInOrder(
            [
                "focused",
                "foregroundProcess",
                "frame",
                "id",
                "isBusy",
                "kind",
                "pinned",
                "title",
                "visible",
                "workingDirectory",
            ],
            in: compactText
        )
        assertKeysInOrder(["height", "width", "x", "y"], in: compactText)
    }

    // MARK: - Schema Version & Bounded Decoding

    func testDecodeJSONRejectsSchemaVersionMismatch() throws {
        // Incompatible future schema without v1 fields must still report unsupportedSchemaVersion.
        let futurePayload = #"{"schemaVersion":2,"futureField":true}"#
        XCTAssertThrowsError(try StatusSnapshotFormatter.decodeJSON(futurePayload)) { error in
            XCTAssertEqual(
                error as? StatusSnapshotError,
                .unsupportedSchemaVersion(found: 2, expected: StatusSnapshot.currentSchemaVersion)
            )
            XCTAssertTrue((error as? LocalizedError)?.errorDescription?.contains("2") ?? false)
        }

        // Legacy/zero schema version encoded from a full snapshot.
        var legacy = makeSampleSnapshot()
        legacy.schemaVersion = 0
        let legacyData = try StatusSnapshotFormatter.encodeJSON(legacy)
        XCTAssertThrowsError(try StatusSnapshotFormatter.decodeJSON(legacyData)) { error in
            XCTAssertEqual(
                error as? StatusSnapshotError,
                .unsupportedSchemaVersion(found: 0, expected: StatusSnapshot.currentSchemaVersion)
            )
        }

        // Negative schema version.
        var negative = makeSampleSnapshot()
        negative.schemaVersion = -1
        let negativeData = try StatusSnapshotFormatter.encodeJSON(negative)
        XCTAssertThrowsError(try StatusSnapshotFormatter.decodeJSON(negativeData)) { error in
            XCTAssertEqual(
                error as? StatusSnapshotError,
                .unsupportedSchemaVersion(found: -1, expected: StatusSnapshot.currentSchemaVersion)
            )
        }
    }

    func testDecodeJSONEnforcesSizeLimitAndEmptyPayload() throws {
        XCTAssertThrowsError(try StatusSnapshotFormatter.decodeJSON(Data())) { error in
            XCTAssertEqual(error as? StatusSnapshotError, .emptyPayload)
        }

        let snapshot = makeSampleSnapshot()
        let encoded = try StatusSnapshotFormatter.encodeJSON(snapshot)

        // Exact limit succeeds.
        XCTAssertEqual(
            try StatusSnapshotFormatter.decodeJSON(encoded, maxBytes: encoded.count),
            snapshot
        )

        // One byte over limit fails with payloadTooLarge.
        XCTAssertThrowsError(
            try StatusSnapshotFormatter.decodeJSON(encoded, maxBytes: encoded.count - 1)
        ) { error in
            XCTAssertEqual(
                error as? StatusSnapshotError,
                .payloadTooLarge(actualBytes: encoded.count, maxBytes: encoded.count - 1)
            )
        }

        // Oversized garbage fails on byte bound before JSON parsing.
        let hugeGarbage = Data(repeating: 0x41, count: 128)
        XCTAssertThrowsError(try StatusSnapshotFormatter.decodeJSON(hugeGarbage, maxBytes: 64)) { error in
            XCTAssertEqual(
                error as? StatusSnapshotError,
                .payloadTooLarge(actualBytes: 128, maxBytes: 64)
            )
        }
    }

    func testDecodeJSONRejectsMalformedJSONAndInvalidFields() throws {
        for invalid in ["{not-json}", #"{"schemaVersion":"1"}"#, #"{"schemaVersion":1}"#] {
            XCTAssertThrowsError(try StatusSnapshotFormatter.decodeJSON(invalid)) { error in
                guard case StatusSnapshotError.invalidJSON = error else {
                    return XCTFail("Expected .invalidJSON for \(invalid), got \(error)")
                }
            }
        }

        let invalidMutations: [(String, (inout StatusSnapshot) -> Void)] = [
            ("blank appVersion", { $0.appVersion = "   " }),
            ("non-positive pid", { $0.pid = 0 }),
            ("negative uptime", { $0.uptimeSeconds = -1 }),
            ("empty socketPath", { $0.socketPath = "" }),
            ("NUL socketPath", { $0.socketPath = "/Users/alice/ipc\0.sock" }),
            ("negative configWarningCount", { $0.configWarningCount = -1 }),
            ("blank window id", { $0.windows[0].id = "  " }),
            ("duplicate window id", { $0.windows[1].id = $0.windows[0].id }),
            ("negative frame width", { $0.windows[0].frame.width = -1 }),
            ("negative frame height", { $0.windows[0].frame.height = -1 }),
            ("NUL workingDirectory", { $0.windows[0].workingDirectory = "/Users/alice/\0bad" }),
        ]

        for (label, mutate) in invalidMutations {
            var candidate = makeSampleSnapshot()
            mutate(&candidate)
            let data = try StatusSnapshotFormatter.encodeJSON(candidate)
            XCTAssertThrowsError(try StatusSnapshotFormatter.decodeJSON(data), label) { error in
                guard case StatusSnapshotError.invalidField = error else {
                    return XCTFail("Expected .invalidField for \(label), got \(error)")
                }
            }
        }
    }

    // MARK: - Uptime Formatting Boundaries

    func testUptimeFormattingBoundaries() {
        XCTAssertEqual(StatusSnapshotFormatter.formatUptime(-10), "0s")
        XCTAssertEqual(StatusSnapshotFormatter.formatUptime(0), "0s")
        XCTAssertEqual(StatusSnapshotFormatter.formatUptime(1), "1s")
        XCTAssertEqual(StatusSnapshotFormatter.formatUptime(59), "59s")
        XCTAssertEqual(StatusSnapshotFormatter.formatUptime(60), "1m")
        XCTAssertEqual(StatusSnapshotFormatter.formatUptime(61), "1m 1s")
        XCTAssertEqual(StatusSnapshotFormatter.formatUptime(3_600), "1h")
        XCTAssertEqual(StatusSnapshotFormatter.formatUptime(3_661), "1h 1m 1s")
        XCTAssertEqual(StatusSnapshotFormatter.formatUptime(4_984), "1h 23m 4s")
        XCTAssertEqual(StatusSnapshotFormatter.formatUptime(86_400), "1d")
        XCTAssertEqual(StatusSnapshotFormatter.formatUptime(90_000), "1d 1h")
        XCTAssertEqual(StatusSnapshotFormatter.formatUptime(90_061), "1d 1h 1m 1s")
    }

    // MARK: - Path Truncation & Home Abbreviation

    func testAbbreviateHomeMatchesExactAndStrictDescendantsOnly() {
        XCTAssertEqual(
            StatusSnapshotFormatter.abbreviateHome("/Users/alice", homeDirectory: "/Users/alice"),
            "~"
        )
        XCTAssertEqual(
            StatusSnapshotFormatter.abbreviateHome("/Users/alice/Code", homeDirectory: "/Users/alice/"),
            "~/Code"
        )
        XCTAssertEqual(
            StatusSnapshotFormatter.abbreviateHome("/Users/alice-dev/Code", homeDirectory: "/Users/alice"),
            "/Users/alice-dev/Code"
        )
        XCTAssertEqual(
            StatusSnapshotFormatter.abbreviateHome("/Users/alice/Code", homeDirectory: nil),
            "/Users/alice/Code"
        )
        XCTAssertEqual(
            StatusSnapshotFormatter.abbreviateHome("/Users/alice/Code", homeDirectory: "/"),
            "/Users/alice/Code"
        )
    }

    func testPathTruncationPreservesTrailingComponentsAndBounds() {
        let home = "/Users/alice"

        // Short path under home is abbreviated without truncation.
        XCTAssertEqual(
            StatusSnapshotFormatter.truncatePath(
                "/Users/alice/Code/fantasma",
                maxLength: 36,
                homeDirectory: home
            ),
            "~/Code/fantasma"
        )

        // Long path under home keeps ~/ prefix and cuts on a slash boundary.
        let truncatedHome = StatusSnapshotFormatter.truncatePath(
            "/Users/alice/Code/org/workspace/packages/fantasma",
            maxLength: 25,
            homeDirectory: home
        )
        XCTAssertEqual(truncatedHome, "~/.../packages/fantasma")
        XCTAssertLessThanOrEqual(truncatedHome.count, 25)

        // Long non-home path cuts on a slash boundary with ASCII ellipsis.
        let truncatedAbsolute = StatusSnapshotFormatter.truncatePath(
            "/opt/homebrew/Cellar/very-long-formula/libexec/bin",
            maxLength: 20,
            homeDirectory: home
        )
        XCTAssertEqual(truncatedAbsolute, ".../libexec/bin")
        XCTAssertLessThanOrEqual(truncatedAbsolute.count, 20)

        // Single oversized path segment without internal slash falls back to suffix.
        let singleSegment = StatusSnapshotFormatter.truncatePath(
            "/superlongsinglecomponentwithoutanydelimiter",
            maxLength: 16,
            homeDirectory: nil
        )
        XCTAssertEqual(singleSegment, "...tanydelimiter")
        XCTAssertEqual(singleSegment.count, 16)

        // Trailing slash does not collapse to "~/.../".
        let trailingSlash = StatusSnapshotFormatter.truncatePath(
            "/Users/alice/superlongdirectoryname/",
            maxLength: 20,
            homeDirectory: home
        )
        XCTAssertEqual(trailingSlash, "~/...gdirectoryname/")
        XCTAssertEqual(trailingSlash.count, 20)

        // Tiny maxLength edge cases stay strictly within bounds.
        XCTAssertEqual(StatusSnapshotFormatter.truncatePath("/a/b/c", maxLength: 0, homeDirectory: nil), "")
        XCTAssertEqual(StatusSnapshotFormatter.truncatePath("/a/b/c", maxLength: 1, homeDirectory: nil), ".")
        XCTAssertEqual(StatusSnapshotFormatter.truncatePath("/a/b/c", maxLength: 2, homeDirectory: nil), "..")
        XCTAssertEqual(StatusSnapshotFormatter.truncatePath("/a/b/c", maxLength: 3, homeDirectory: nil), "...")
    }

    // MARK: - Busy / Pinned / Focused / Hidden Badges

    func testWindowStateBadgesAndFormatting() {
        let baseFrame = RectSnapshot(x: 0, y: 0, width: 560, height: 360)

        let idlePlain = WindowStatusEntry(
            id: "w1",
            kind: .tiled,
            visible: true,
            pinned: false,
            focused: false,
            title: "fantasma",
            isBusy: false,
            frame: baseFrame
        )
        XCTAssertEqual(StatusSnapshotFormatter.stateBadges(for: idlePlain), ["idle"])
        XCTAssertEqual(StatusSnapshotFormatter.formatState(idlePlain), "idle")

        let busyAll = WindowStatusEntry(
            id: "w2",
            kind: .float,
            visible: true,
            pinned: true,
            focused: true,
            title: "fantasma — vim",
            foregroundProcess: "vim",
            isBusy: true,
            frame: baseFrame
        )
        XCTAssertEqual(
            StatusSnapshotFormatter.stateBadges(for: busyAll),
            ["*busy", "focused", "pinned"]
        )
        XCTAssertEqual(StatusSnapshotFormatter.formatState(busyAll), "*busy, focused, pinned")

        let hiddenPinnedIdle = WindowStatusEntry(
            id: "w3",
            kind: .float,
            visible: false,
            pinned: true,
            focused: false,
            title: "fantasma-float",
            isBusy: false,
            frame: baseFrame
        )
        XCTAssertEqual(
            StatusSnapshotFormatter.stateBadges(for: hiddenPinnedIdle),
            ["idle", "pinned", "hidden"]
        )
        XCTAssertEqual(StatusSnapshotFormatter.formatState(hiddenPinnedIdle), "idle, pinned, hidden")

        let hiddenBusy = WindowStatusEntry(
            id: "w4",
            kind: .tiled,
            visible: false,
            pinned: false,
            focused: false,
            title: "fantasma — make",
            foregroundProcess: "make",
            isBusy: true,
            frame: baseFrame
        )
        XCTAssertEqual(StatusSnapshotFormatter.stateBadges(for: hiddenBusy), ["*busy", "hidden"])
        XCTAssertEqual(StatusSnapshotFormatter.formatState(hiddenBusy), "*busy, hidden")
    }

    // MARK: - ASCII Table Rendering

    func testFormatTableEmptyWindowsAndDisabledHotkey() {
        let snapshot = StatusSnapshot(
            appVersion: "0.9.0",
            pid: 4242,
            uptimeSeconds: 4_984,
            socketPath: "/Users/alice/Library/Application Support/Fantasma/ipc.sock",
            hotkey: nil,
            activeTheme: "Dracula",
            configWarningCount: 2,
            windows: []
        )

        let output = StatusSnapshotFormatter.formatTable(
            snapshot,
            options: .init(homeDirectory: "/Users/alice")
        )

        let expected = [
            "Fantasma 0.9.0 (pid 4242, uptime 1h 23m 4s)",
            "Socket:   ~/Library/Application Support/Fantasma/ipc.sock",
            "Theme:    Dracula",
            "Hotkey:   disabled",
            "Warnings: 2",
            "Windows:  0",
            "",
            "No active windows.",
        ].joined(separator: "\n")

        XCTAssertEqual(output, expected)
    }

    func testFormatTableMultiWindowAlignmentBadgesAndTruncation() {
        let snapshot = makeSampleSnapshot()
        let output = StatusSnapshotFormatter.formatTable(
            snapshot,
            options: .init(
                maxPathLength: 25,
                maxTitleLength: 24,
                homeDirectory: "/Users/alice"
            )
        )

        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(lines[0], "Fantasma 0.9.0 (pid 4242, uptime 1h 23m 4s)")
        XCTAssertEqual(lines[1], "Socket:   ~/Library/Application Support/Fantasma/ipc.sock")
        XCTAssertEqual(lines[2], "Theme:    Dracula")
        XCTAssertEqual(lines[3], "Hotkey:   cmd+grave")
        XCTAssertEqual(lines[4], "Warnings: 1")
        XCTAssertEqual(lines[5], "Windows:  3 (2 visible, 1 busy)")
        XCTAssertEqual(lines[6], "")

        // Table block: header + separator + 3 window rows.
        let tableLines = Array(lines[7...])
        XCTAssertEqual(tableLines.count, 5)

        for line in lines {
            XCTAssertFalse(line.hasSuffix(" "), "Line must not contain trailing spaces: '\(line)'")
        }

        let headerLine = tableLines[0]
        let separatorLine = tableLines[1]
        let rowLines = Array(tableLines[2...])

        // Parse exact column start offsets from the ASCII separator line.
        let expectedHeaders = ["ID", "KIND", "STATE", "PROC", "DIR", "FRAME", "TITLE"]
        let columnStarts = columnStartOffsets(inSeparator: separatorLine)
        XCTAssertEqual(columnStarts.count, expectedHeaders.count)

        for (index, start) in columnStarts.enumerated() {
            let headerSlice = substring(headerLine, fromOffset: start)
            XCTAssertTrue(
                headerSlice.hasPrefix(expectedHeaders[index]),
                "Expected header '\(expectedHeaders[index])' at offset \(start) in '\(headerLine)'"
            )
            if index > 0 {
                for row in rowLines {
                    let gap = substring(row, fromOffset: start - 2, length: 2)
                    XCTAssertEqual(gap, "  ", "Expected 2-space column gutter before column \(index) in '\(row)'")
                }
            }
        }

        // Verify float busy/focused/pinned row.
        XCTAssertTrue(rowLines[0].hasPrefix("float"))
        XCTAssertTrue(rowLines[0].contains("*busy, focused, pinned"))
        XCTAssertTrue(rowLines[0].contains("vim"))
        XCTAssertTrue(rowLines[0].contains("~/Code/fantasma"))
        XCTAssertTrue(rowLines[0].contains("560x360@100,110"))
        XCTAssertTrue(rowLines[0].contains("fantasma — vim"))

        // Verify tiled row with truncated path and truncated title.
        XCTAssertTrue(rowLines[1].hasPrefix("tiled-1"))
        XCTAssertTrue(rowLines[1].contains("idle"))
        XCTAssertTrue(rowLines[1].contains("zsh"))
        XCTAssertTrue(rowLines[1].contains("~/.../packages/fantasma"))
        XCTAssertTrue(rowLines[1].contains("960x640@-120,80"))
        XCTAssertTrue(rowLines[1].contains("fantasma — ~/Code/org..."))

        // Verify hidden tiled row with nil proc/dir placeholders.
        XCTAssertTrue(rowLines[2].hasPrefix("tiled-2"))
        XCTAssertTrue(rowLines[2].contains("idle, hidden"))
        XCTAssertTrue(rowLines[2].contains("800x600@0,0"))
    }

    func testFormatTableSanitizesEscapeSequencesAndControlCharacters() {
        XCTAssertEqual(
            StatusSnapshotFormatter.sanitizeCellText("\u{1b}[31;1mvim\u{1b}[0m"),
            "vim"
        )
        XCTAssertEqual(
            StatusSnapshotFormatter.sanitizeCellText("\u{1b}]0;spoofed\u{07}line1\nline2\tcol"),
            "line1 line2 col"
        )
        XCTAssertEqual(
            StatusSnapshotFormatter.sanitizeCellText("\u{1b}]0;spoofed\u{1b}\\clean"),
            "clean"
        )

        let snapshot = StatusSnapshot(
            appVersion: "0.9.0",
            pid: 99,
            uptimeSeconds: 59,
            socketPath: "/Users/alice/ipc.sock",
            hotkey: "   ",
            activeTheme: "Dracula",
            windows: [
                WindowStatusEntry(
                    id: "float",
                    kind: .float,
                    visible: true,
                    title: "\u{1b}[31mdanger\u{1b}[0m\nsecond-line",
                    workingDirectory: "/Users/alice/Code/\u{07}proj",
                    foregroundProcess: "make\r\n",
                    isBusy: true,
                    frame: RectSnapshot(x: 0, y: 0, width: 560, height: 360)
                ),
            ]
        )

        let table = StatusSnapshotFormatter.formatTable(
            snapshot,
            options: .init(homeDirectory: "/Users/alice")
        )
        XCTAssertFalse(table.contains("\u{1b}"))
        XCTAssertFalse(table.contains("\u{07}"))
        XCTAssertTrue(table.contains("Hotkey:   disabled"))
        XCTAssertTrue(table.contains("danger second-line"))
        XCTAssertTrue(table.contains("~/Code/proj"))

        // Header (6) + blank (1) + table header (1) + separator (1) + 1 row = 10 lines.
        let lineCount = table.split(separator: "\n", omittingEmptySubsequences: false).count
        XCTAssertEqual(lineCount, 10)
    }

    // MARK: - Helpers

    private func assertKeysInOrder(
        _ keys: [String],
        in json: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var previousIndex: String.Index?
        for key in keys {
            let needle = "\"\(key)\":"
            guard let range = json.range(of: needle) else {
                XCTFail("Missing key \(needle) in JSON: \(json)", file: file, line: line)
                return
            }
            if let previousIndex {
                XCTAssertLessThan(
                    previousIndex,
                    range.lowerBound,
                    "Key \(needle) appeared out of sorted order in JSON",
                    file: file,
                    line: line
                )
            }
            previousIndex = range.lowerBound
        }
    }

    private func columnStartOffsets(inSeparator separator: String) -> [Int] {
        var offsets: [Int] = []
        var inDashRun = false
        for (index, character) in separator.enumerated() {
            if character == "-" {
                if !inDashRun {
                    offsets.append(index)
                    inDashRun = true
                }
            } else {
                XCTAssertEqual(character, " ", "Separator must contain only '-' and spaces")
                inDashRun = false
            }
        }
        return offsets
    }

    private func substring(_ text: String, fromOffset offset: Int, length: Int? = nil) -> String {
        let start = text.index(text.startIndex, offsetBy: offset)
        guard let length else {
            return String(text[start...])
        }
        let end = text.index(start, offsetBy: length)
        return String(text[start..<end])
    }
}
