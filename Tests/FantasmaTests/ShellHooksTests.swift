import Foundation
import XCTest
@testable import Fantasma

final class ShellHooksTests: XCTestCase {
    private let bel = "\u{07}"
    private let st = "\u{1B}\\"
    private let osc = "\u{1B}]"

    // MARK: - SupportedShell Detection

    func testSupportedShellDetectionHandlesPathsVersionsAndLoginPrefixes() {
        XCTAssertEqual(SupportedShell.detect(from: "/bin/zsh"), .zsh)
        XCTAssertEqual(SupportedShell.detect(from: "/opt/homebrew/bin/zsh"), .zsh)
        XCTAssertEqual(SupportedShell.detect(from: "/opt/homebrew/bin/zsh-5.9"), .zsh)
        XCTAssertEqual(SupportedShell.detect(from: "-zsh"), .zsh)
        XCTAssertEqual(SupportedShell.detect(from: "ZSH"), .zsh)

        XCTAssertEqual(SupportedShell.detect(from: "/bin/bash"), .bash)
        XCTAssertEqual(SupportedShell.detect(from: "/opt/homebrew/bin/bash-5.2"), .bash)
        XCTAssertEqual(SupportedShell.detect(from: "-bash"), .bash)
        XCTAssertEqual(SupportedShell.detect(from: "  bash  \n"), .bash)

        XCTAssertEqual(SupportedShell.detect(from: "/opt/homebrew/bin/fish"), .fish)
        XCTAssertEqual(SupportedShell.detect(from: "/usr/local/bin/fish-3.7"), .fish)
        XCTAssertEqual(SupportedShell.detect(from: "-fish"), .fish)
    }

    func testSupportedShellDetectionRejectsUnsupportedAndMalformedValues() {
        XCTAssertNil(SupportedShell.detect(from: ""))
        XCTAssertNil(SupportedShell.detect(from: "   "))
        XCTAssertNil(SupportedShell.detect(from: "/bin/sh"))
        XCTAssertNil(SupportedShell.detect(from: "/bin/tcsh"))
        XCTAssertNil(SupportedShell.detect(from: "/usr/bin/python3"))
        XCTAssertNil(SupportedShell.detect(from: "/bin/zsh/"))
        XCTAssertNil(SupportedShell.detect(from: "/bin/zsh\0"))
        XCTAssertNil(SupportedShell.detect(from: "-"))
    }

    // MARK: - Shell Integration Snippet Generation

    func testZshSnippetContainsIdempotencyGuardsHooksPathAndCompletions() throws {
        let snippet = SupportedShell.zsh.integrationSnippet()

        XCTAssertTrue(snippet.contains("# Fantasma shell integration (zsh)"))
        XCTAssertTrue(snippet.contains("-o interactive"))
        XCTAssertTrue(snippet.contains("ZSH_SUBSHELL:-0"))
        XCTAssertTrue(snippet.contains("FANTASMA_SHELL_INTEGRATION_LOADED"))
        XCTAssertTrue(snippet.contains("typeset -g FANTASMA_SHELL_INTEGRATION_LOADED=1"))
        XCTAssertFalse(snippet.contains("export FANTASMA_SHELL_INTEGRATION_LOADED"))
        XCTAssertTrue(snippet.contains("-t 1"))
        XCTAssertTrue(snippet.contains("_fantasma_urlencode"))
        XCTAssertTrue(snippet.contains("\\033]7;file://%s%s\\007"))
        XCTAssertTrue(snippet.contains("\\033]133;A\\007"))
        XCTAssertTrue(snippet.contains("\\033]133;B\\007"))
        XCTAssertTrue(snippet.contains("\\033]133;C\\007"))
        XCTAssertTrue(snippet.contains("\\033]133;D;%d\\007"))
        XCTAssertTrue(snippet.contains("add-zsh-hook precmd _fantasma_precmd"))
        XCTAssertTrue(snippet.contains("add-zsh-hook preexec _fantasma_preexec"))
        XCTAssertTrue(snippet.contains("\"$HOME/.local/bin\""))
        XCTAssertTrue(snippet.contains("compdef _fantasma_complete fantasma"))

        for action in FantasmaCLI.actions {
            XCTAssertTrue(snippet.contains(action), "Expected zsh completion to include \(action)")
        }

        try assertValidShellSyntax(executable: "/bin/zsh", snippet: snippet)
    }

    func testBashSnippetContainsIdempotencyGuardsHooksPathAndCompletions() throws {
        let snippet = SupportedShell.bash.integrationSnippet()

        XCTAssertTrue(snippet.contains("# Fantasma shell integration (bash)"))
        XCTAssertTrue(snippet.contains("BASH_VERSION:-"))
        XCTAssertTrue(snippet.contains("BASH_SUBSHELL:-0"))
        XCTAssertTrue(snippet.contains("case \"$-\" in"))
        XCTAssertTrue(snippet.contains("*i*)"))
        XCTAssertTrue(snippet.contains("FANTASMA_SHELL_INTEGRATION_LOADED=1"))
        XCTAssertFalse(snippet.contains("export FANTASMA_SHELL_INTEGRATION_LOADED"))
        XCTAssertTrue(snippet.contains("[ -t 1 ]"))
        XCTAssertTrue(snippet.contains("_fantasma_urlencode"))
        XCTAssertTrue(snippet.contains("\\033]7;file://%s%s\\007"))
        XCTAssertTrue(snippet.contains("\\033]133;A\\007"))
        XCTAssertTrue(snippet.contains("\\033]133;B\\007"))
        XCTAssertTrue(snippet.contains("\\033]133;C\\007"))
        XCTAssertTrue(snippet.contains("\\033]133;D;%d\\007"))
        XCTAssertTrue(snippet.contains("PROMPT_COMMAND"))
        XCTAssertTrue(snippet.contains("trap '_fantasma_preexec' DEBUG"))
        XCTAssertTrue(snippet.contains("\"$HOME/.local/bin\""))
        XCTAssertTrue(snippet.contains("complete -F _fantasma_complete fantasma"))

        for action in FantasmaCLI.actions {
            XCTAssertTrue(snippet.contains(action), "Expected bash completion to include \(action)")
        }

        try assertValidShellSyntax(executable: "/bin/bash", snippet: snippet)
    }

    func testFishSnippetContainsIdempotencyGuardsHooksPathAndCompletions() {
        let snippet = SupportedShell.fish.integrationSnippet()

        XCTAssertTrue(snippet.contains("# Fantasma shell integration (fish)"))
        XCTAssertTrue(snippet.contains("status is-interactive"))
        XCTAssertTrue(snippet.contains("not set -q _fantasma_shell_integration_loaded"))
        XCTAssertTrue(snippet.contains("set -g _fantasma_shell_integration_loaded 1"))
        XCTAssertFalse(snippet.contains("set -gx _fantasma_shell_integration_loaded"))
        XCTAssertTrue(snippet.contains("isatty stdout"))
        XCTAssertTrue(snippet.contains("string escape --style=url"))
        XCTAssertTrue(snippet.contains("\\033]7;file://%s%s\\007"))
        XCTAssertTrue(snippet.contains("\\033]133;A\\007"))
        XCTAssertTrue(snippet.contains("\\033]133;B\\007"))
        XCTAssertTrue(snippet.contains("\\033]133;C\\007"))
        XCTAssertTrue(snippet.contains("\\033]133;D;%d\\007"))
        XCTAssertTrue(snippet.contains("--on-event fish_prompt"))
        XCTAssertTrue(snippet.contains("--on-event fish_preexec"))
        XCTAssertTrue(snippet.contains("--on-event fish_postexec"))
        XCTAssertTrue(snippet.contains("\"$HOME/.local/bin\""))
        XCTAssertTrue(snippet.contains("complete -c fantasma"))

        for action in FantasmaCLI.actions {
            XCTAssertTrue(snippet.contains(action), "Expected fish completion to include \(action)")
        }
    }

    func testSnippetOptionsRespectFeatureTogglesAcrossAllShells() throws {
        let osc7Only = ShellIntegrationOptions(
            emitWorkingDirectory: true,
            emitPromptMarks: false,
            configurePath: false,
            enableCompletions: false
        )
        let promptOnly = ShellIntegrationOptions(
            emitWorkingDirectory: false,
            emitPromptMarks: true,
            configurePath: false,
            enableCompletions: false
        )
        let minimal = ShellIntegrationOptions(
            emitWorkingDirectory: false,
            emitPromptMarks: false,
            configurePath: false,
            enableCompletions: false
        )

        for shell in SupportedShell.allCases {
            let s7 = shell.integrationSnippet(options: osc7Only)
            XCTAssertTrue(s7.contains("7;file://"), "\(shell) should emit OSC 7")
            XCTAssertFalse(s7.contains("133;A"), "\(shell) should omit OSC 133 when disabled")
            XCTAssertFalse(s7.contains("133;C"), "\(shell) should omit OSC 133 C when disabled")
            XCTAssertFalse(s7.contains("_fantasma_bin_dir"), "\(shell) should omit PATH setup")
            XCTAssertFalse(s7.contains("+toggle-float"), "\(shell) should omit completions")

            let s133 = shell.integrationSnippet(options: promptOnly)
            XCTAssertFalse(s133.contains("7;file://"), "\(shell) should omit OSC 7 when disabled")
            XCTAssertTrue(s133.contains("133;A"), "\(shell) should emit OSC 133 A")
            XCTAssertTrue(s133.contains("133;D;%d"), "\(shell) should emit OSC 133 D")

            let sMin = shell.integrationSnippet(options: minimal)
            XCTAssertFalse(sMin.contains("7;file://"))
            XCTAssertFalse(sMin.contains("133;A"))
            XCTAssertFalse(sMin.contains("_fantasma_bin_dir"))
            XCTAssertFalse(sMin.contains("+toggle-float"))
        }

        try assertValidShellSyntax(executable: "/bin/zsh", snippet: SupportedShell.zsh.integrationSnippet(options: osc7Only))
        try assertValidShellSyntax(executable: "/bin/zsh", snippet: SupportedShell.zsh.integrationSnippet(options: promptOnly))
        try assertValidShellSyntax(executable: "/bin/zsh", snippet: SupportedShell.zsh.integrationSnippet(options: minimal))
        try assertValidShellSyntax(executable: "/bin/bash", snippet: SupportedShell.bash.integrationSnippet(options: osc7Only))
        try assertValidShellSyntax(executable: "/bin/bash", snippet: SupportedShell.bash.integrationSnippet(options: promptOnly))
        try assertValidShellSyntax(executable: "/bin/bash", snippet: SupportedShell.bash.integrationSnippet(options: minimal))
    }

    func testShellQuotingAndBinaryDirectorySafetyForSpacesQuotesAndControls() throws {
        let trickyPath = "/Users/my user/Bob's \"Fantasma\"/$bin\\dir"

        XCTAssertEqual(
            ShellHooks.shellQuote(trickyPath, for: .zsh),
            "'/Users/my user/Bob'\\''s \"Fantasma\"/$bin\\dir'"
        )
        XCTAssertEqual(
            ShellHooks.shellQuote(trickyPath, for: .bash),
            "'/Users/my user/Bob'\\''s \"Fantasma\"/$bin\\dir'"
        )
        XCTAssertEqual(
            ShellHooks.shellQuote(trickyPath, for: .fish),
            "'/Users/my user/Bob\\'s \"Fantasma\"/$bin\\\\dir'"
        )

        let customOptions = ShellIntegrationOptions(binaryDirectory: trickyPath)
        let zshSnippet = SupportedShell.zsh.integrationSnippet(options: customOptions)
        let bashSnippet = SupportedShell.bash.integrationSnippet(options: customOptions)
        let fishSnippet = SupportedShell.fish.integrationSnippet(options: customOptions)

        XCTAssertTrue(zshSnippet.contains("_fantasma_bin_dir='/Users/my user/Bob'\\''s \"Fantasma\"/$bin\\dir'"))
        XCTAssertTrue(bashSnippet.contains("_fantasma_bin_dir='/Users/my user/Bob'\\''s \"Fantasma\"/$bin\\dir'"))
        XCTAssertTrue(fishSnippet.contains("set -l _fantasma_bin_dir '/Users/my user/Bob\\'s \"Fantasma\"/$bin\\\\dir'"))

        try assertValidShellSyntax(executable: "/bin/zsh", snippet: zshSnippet)
        try assertValidShellSyntax(executable: "/bin/bash", snippet: bashSnippet)

        let unsafePaths = [
            "",
            "/Users/alice\nrm -rf /",
            "/Users/alice\revil",
            "/Users/alice\0/bin",
            "/Users/alice\u{1B}[31m",
            "/Users/alice\u{7F}",
        ]
        for unsafe in unsafePaths {
            for shell in SupportedShell.allCases {
                XCTAssertNil(ShellHooks.shellQuote(unsafe, for: shell), "Expected \(shell) to reject unsafe path")
                let snippet = shell.integrationSnippet(options: ShellIntegrationOptions(binaryDirectory: unsafe))
                XCTAssertFalse(
                    snippet.contains("_fantasma_bin_dir"),
                    "Unsafe binaryDirectory must not be interpolated into \(shell) snippet"
                )
            }
        }
    }

    // MARK: - OSC 7 (Working Directory)

    func testOSC7ParsesStandardSpacesUTF8PercentEncodingAndEmptyHost() {
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)7;file://MacBook-Pro.local/Users/alice/code\(bel)"),
            .workingDirectory(host: "MacBook-Pro.local", path: "/Users/alice/code")
        )
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)7;file:///Users/alice/code\(st)"),
            .workingDirectory(host: nil, path: "/Users/alice/code")
        )
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)7;FILE://localhost/Users/alice/My%20Projects/Hello%20World\(bel)"),
            .workingDirectory(host: "localhost", path: "/Users/alice/My Projects/Hello World")
        )
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)7;file://mac.local/Users/alice/caf%C3%A9/%E6%97%A5%E6%9C%AC%E8%AA%9E/%F0%9F%91%BB\(st)"),
            .workingDirectory(host: "mac.local", path: "/Users/alice/café/日本語/👻")
        )
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)7;file:///Users/alice/café/日本語\(bel)"),
            .workingDirectory(host: nil, path: "/Users/alice/café/日本語")
        )
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)7;file:///Users/alice/bob%27s%20%22100%25%22%231%3Fok%3Bdone\(bel)"),
            .workingDirectory(host: nil, path: "/Users/alice/bob's \"100%\"#1?ok;done")
        )
    }

    func testOSC7NormalizesSlashesAndDotsAndAllowsRootAndDoubleDotFilenames() {
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)7;file:///Users//alice/./code/\(bel)"),
            .workingDirectory(host: nil, path: "/Users/alice/code")
        )
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)7;file:///\(bel)"),
            .workingDirectory(host: nil, path: "/")
        )
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)7;file://host/Users/alice/v1..v2/...\(st)"),
            .workingDirectory(host: "host", path: "/Users/alice/v1..v2/...")
        )
    }

    func testOSC7RejectsMalformedSchemesNULBytesTraversalAndControls() {
        let invalidPayloads = [
            // Malformed or non-file schemes
            "7;http://example.com/Users/alice",
            "7;https://example.com/Users/alice",
            "7;kitty-shell-cwd://host/Users/alice",
            "7;file:/Users/alice",
            "7;/Users/alice",
            "7;file://",
            "7;file://localhost",
            "7;",
            // NUL-byte injection (literal and percent-encoded, in path and host)
            "7;file://host/Users/alice/a\0b",
            "7;file://host/Users/alice/a%00b",
            "7;file://bad\0host/Users/alice",
            "7;file://bad%00host/Users/alice",
            // Malformed percent-encoding and invalid UTF-8
            "7;file://host/Users/alice/%ZZ",
            "7;file://host/Users/alice/%2",
            "7;file://host/Users/alice/%",
            "7;file://host/Users/alice/%FF%FE",
            // Path traversal (raw and percent-encoded)
            "7;file://host/Users/alice/../etc",
            "7;file://host/..",
            "7;file://host/Users/alice/%2e%2e/etc",
            "7;file://host/Users/alice/%2E%2E",
            "7;file://host/Users/alice/a%2F..%2F..%2Fetc",
            // Control characters (CR, LF, TAB, ESC, DEL, C1)
            "7;file://host/Users/alice/a%0Ab",
            "7;file://host/Users/alice/a%0Db",
            "7;file://host/Users/alice/a%09b",
            "7;file://host/Users/alice/a%1Bb",
            "7;file://host/Users/alice/a%7Fb",
            "7;file://host/Users/alice/a%C2%85b",
            // Host spoofing / invalid host characters
            "7;file://user@host/Users/alice",
            "7;file://bad%20host/Users/alice",
            "7;file://bad%2Fhost/Users/alice",
            "7;file://bad?host/Users/alice",
            "7;file://bad#host/Users/alice",
            // Oversized host & path
            "7;file://\(String(repeating: "a", count: OSCParser.maxHostLength + 1))/Users/alice",
            "7;file:///\(String(repeating: "a", count: OSCParser.maxWorkingDirectoryPathLength + 1))",
        ]

        for payload in invalidPayloads {
            XCTAssertNil(
                OSCParser.parsePayload(payload),
                "Expected OSC 7 payload to be rejected: \(payload)"
            )
            XCTAssertNil(
                OSCParser.parseSequence("\(osc)\(payload)\(bel)"),
                "Expected BEL-terminated OSC 7 to be rejected: \(payload)"
            )
            XCTAssertNil(
                OSCParser.parseSequence("\(osc)\(payload)\(st)"),
                "Expected ST-terminated OSC 7 to be rejected: \(payload)"
            )
        }
    }

    func testOSC7DecodedPathIntegratesWithLastWorkingDirectory() {
        let keeper = NSObject()
        withExtendedLifetime(keeper) {
            let surface = ObjectIdentifier(keeper)
            var tracker = LastWorkingDirectory(fallback: "/Users/fallback")
            tracker.activate(surface)

            if case .workingDirectory(_, let path) = OSCParser.parseSequence("\(osc)7;file://Mac.local/Users/alice/My%20Repo\(bel)") {
                tracker.record(surface, directory: path)
            } else {
                XCTFail("Expected OSC 7 workingDirectory event")
            }
            XCTAssertEqual(tracker.current, "/Users/alice/My Repo")

            // Root is a valid OSC 7 report, while LastWorkingDirectory declines to overwrite with "/".
            if case .workingDirectory(_, let rootPath) = OSCParser.parseSequence("\(osc)7;file:///\(st)") {
                XCTAssertEqual(rootPath, "/")
                tracker.record(surface, directory: rootPath)
            } else {
                XCTFail("Expected OSC 7 root workingDirectory event")
            }
            XCTAssertEqual(tracker.current, "/Users/alice/My Repo")
        }
    }

    // MARK: - OSC 9 & OSC 777 (Notifications)

    func testOSC9ParsesNotificationsAndIgnoresConEmuProgress() {
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)9;Build succeeded\(bel)"),
            .notification(title: nil, body: "Build succeeded")
        )
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)9;Step 1; Step 2\(st)"),
            .notification(title: nil, body: "Step 1; Step 2")
        )
        // Normal message starting with "4;" that is not a ConEmu progress state.
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)9;4; tests failed\(bel)"),
            .notification(title: nil, body: "4; tests failed")
        )

        // ConEmu / Ghostty progress reporting sequences must not fire notifications.
        let progressPayloads = ["9;4;0", "9;4;1;50", "9;4;2;100", "9;4;3", "9;4;4;25", "9;4;0;"]
        for payload in progressPayloads {
            XCTAssertNil(OSCParser.parsePayload(payload), "Expected ConEmu progress \(payload) to be ignored")
        }

        // Empty or whitespace/control-only notifications are dropped.
        XCTAssertNil(OSCParser.parseSequence("\(osc)9;\(bel)"))
        XCTAssertNil(OSCParser.parseSequence("\(osc)9;   \r\n\t  \(st)"))
        XCTAssertNil(OSCParser.parsePayload("9;\u{0000}\u{0001}\u{007F}"))
    }

    func testOSC777ParsesNotifyTitleAndBodyAndRejectsMalformedPayloads() {
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)777;notify;Fantasma;Tests passed\(bel)"),
            .notification(title: "Fantasma", body: "Tests passed")
        )
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)777;notify;Build;step 1; step 2\(st)"),
            .notification(title: "Build", body: "step 1; step 2")
        )
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)777;notify;;Body without title\(bel)"),
            .notification(title: nil, body: "Body without title")
        )
        XCTAssertEqual(
            OSCParser.parseSequence("\(osc)777;notify;Title without body;\(st)"),
            .notification(title: "Title without body", body: "")
        )

        XCTAssertNil(OSCParser.parseSequence("\(osc)777;notify;;\(bel)"))
        XCTAssertNil(OSCParser.parseSequence("\(osc)777;notify;MissingBodySeparator\(bel)"))
        XCTAssertNil(OSCParser.parseSequence("\(osc)777;other;Title;Body\(bel)"))
        XCTAssertNil(OSCParser.parseSequence("\(osc)777;NOTIFY;Title;Body\(bel)"))
        XCTAssertNil(OSCParser.parseSequence("\(osc)777;\(bel)"))
    }

    func testNotificationSanitizationStripsCRLFControlsAndCapsLength() {
        XCTAssertEqual(
            OSCParser.parsePayload("9;  Line 1\r\n\r\nLine 2\n\tLine 3\r  "),
            .notification(title: nil, body: "Line 1 Line 2 Line 3")
        )
        XCTAssertEqual(
            OSCParser.parsePayload("777;notify;Title\r\nBreak\u{2028}Here;Body\u{0000}\u{0001}Clean\u{007F}\u{0085}\u{2029}End"),
            .notification(title: "Title Break Here", body: "BodyClean End")
        )

        let longTitle = String(repeating: "T", count: OSCParser.maxNotificationTitleLength + 80)
        let longBody = String(repeating: "👻", count: OSCParser.maxNotificationBodyLength + 80)

        let event = OSCParser.parsePayload("777;notify;\(longTitle);\(longBody)")
        guard case .notification(let title, let body) = event else {
            return XCTFail("Expected truncated notification event")
        }
        XCTAssertEqual(title?.count, OSCParser.maxNotificationTitleLength)
        XCTAssertEqual(body.count, OSCParser.maxNotificationBodyLength)
        XCTAssertEqual(body, String(repeating: "👻", count: OSCParser.maxNotificationBodyLength))

        let osc9Long = OSCParser.parsePayload("9;\(String(repeating: "x", count: OSCParser.maxNotificationBodyLength + 100))")
        guard case .notification(let osc9Title, let osc9Body) = osc9Long else {
            return XCTFail("Expected truncated OSC 9 notification")
        }
        XCTAssertNil(osc9Title)
        XCTAssertEqual(osc9Body.count, OSCParser.maxNotificationBodyLength)
    }

    // MARK: - OSC 133 (Semantic Prompt Marks)

    func testOSC133ParsesFullLifecycleAndExitCodes() {
        let stream = [
            "\(osc)133;A\(bel)",
            "$ ",
            "\(osc)133;B\(st)",
            "make test\n",
            "\(osc)133;C\(bel)",
            "ok\n",
            "\(osc)133;D;0\(st)",
            "\(osc)133;A;aid=42\(bel)",
            "\(osc)133;B;k=i\(st)",
            "\(osc)133;C\(st)",
            "^C",
            "\(osc)133;D;130;aid=42\(bel)",
            "\(osc)133;D;1\(bel)",
            "\(osc)133;D;255\(st)",
            "\(osc)133;D\(bel)",
            "\(osc)133;D;\(st)",
        ].joined()

        XCTAssertEqual(
            OSCParser.parse(stream),
            [
                .promptStart,
                .commandStart,
                .commandExecuted,
                .commandFinished(exitCode: 0),
                .promptStart,
                .commandStart,
                .commandExecuted,
                .commandFinished(exitCode: 130),
                .commandFinished(exitCode: 1),
                .commandFinished(exitCode: 255),
                .commandFinished(exitCode: nil),
                .commandFinished(exitCode: nil),
            ]
        )
    }

    func testOSC133HandlesInvalidExitCodesAndUnknownKinds() {
        let invalidExitCodes = [
            "133;D;abc",
            "133;D;-1",
            "133;D;256",
            "133;D;+0",
            "133;D; 0 ",
            "133;D;999999999999999999999",
            "133;D;aid=42",
        ]
        for payload in invalidExitCodes {
            XCTAssertEqual(
                OSCParser.parsePayload(payload),
                .commandFinished(exitCode: nil),
                "Invalid exit code in \(payload) should yield commandFinished(exitCode: nil)"
            )
        }

        for unknown in ["133;", "133;Z", "133;a", "133;b", "133;c", "133;d;0", "133;AB"] {
            XCTAssertNil(OSCParser.parsePayload(unknown), "Expected \(unknown) to be ignored")
        }
    }

    // MARK: - Terminators, Streaming & Resilience

    func testBELAndSTTerminatorsProduceIdenticalEvents() {
        let cases: [(String, OSCEvent)] = [
            ("7;file://mac.local/Users/alice/work", .workingDirectory(host: "mac.local", path: "/Users/alice/work")),
            ("9;Done", .notification(title: nil, body: "Done")),
            ("777;notify;Title;Body", .notification(title: "Title", body: "Body")),
            ("133;A", .promptStart),
            ("133;B", .commandStart),
            ("133;C", .commandExecuted),
            ("133;D;0", .commandFinished(exitCode: 0)),
        ]

        for (payload, expected) in cases {
            XCTAssertEqual(OSCParser.parseSequence("\(osc)\(payload)\(bel)"), expected)
            XCTAssertEqual(OSCParser.parseSequence("\(osc)\(payload)\(st)"), expected)
        }
    }

    func testParseSequenceRejectsUnterminatedWrappedAndConcatenatedInputs() {
        XCTAssertNil(OSCParser.parseSequence("\(osc)133;A"))
        XCTAssertNil(OSCParser.parseSequence("\(osc)133;A\u{1B}"))
        XCTAssertNil(OSCParser.parseSequence("prefix\(osc)133;A\(bel)"))
        XCTAssertNil(OSCParser.parseSequence("\(osc)133;A\(bel)suffix"))
        XCTAssertNil(OSCParser.parseSequence("\(osc)133;A\(bel)\(osc)133;B\(bel)"))
        XCTAssertNil(OSCParser.parseSequence("\(osc)0;Window Title\(bel)"))
        XCTAssertNil(OSCParser.parseSequence("plain text"))
        XCTAssertNil(OSCParser.parseSequence(""))
    }

    func testStreamingParserHandlesArbitraryChunkBoundariesAndReset() {
        var parser = OSCParser()

        // Split between ESC and ']', mid-payload, and between ESC and '\' of ST.
        XCTAssertEqual(parser.feed("hello \u{1B}[32mgreen\u{1B}[0m \u{1B}"), [])
        XCTAssertEqual(parser.feed("]7;file://Mac.local/Users/"), [])
        XCTAssertEqual(parser.feed("alice/my%20code\u{1B}"), [])
        XCTAssertEqual(
            parser.feed("\\trailing\(osc)133;A\(bel)\(osc)9;hi\u{1B}"),
            [
                .workingDirectory(host: "Mac.local", path: "/Users/alice/my code"),
                .promptStart,
            ]
        )

        // Reset clears the partial OSC 9 so a stray backslash does not emit it.
        parser.reset()
        XCTAssertEqual(parser.feed("\\\(osc)133;C\(st)"), [.commandExecuted])
    }

    func testStreamingParserHandlesAbortsAndOversizedPayloads() {
        var parser = OSCParser()

        // Unterminated OSC superseded by a new OSC introducer.
        XCTAssertEqual(
            parser.feed("\(osc)9;aborted\(osc)133;B\(bel)"),
            [.commandStart]
        )

        // CAN (\u{18}) and SUB (\u{1A}) abort in-flight sequences cleanly.
        XCTAssertEqual(
            parser.feed("\(osc)9;cancelled\u{18}\(bel)\(osc)9;subbed\u{1A}\(st)\(osc)133;D;42\(bel)"),
            [.commandFinished(exitCode: 42)]
        )

        // Oversized payload is dropped without poisoning subsequent events.
        let oversized = String(repeating: "a", count: OSCParser.maxSequenceLength + 256)
        XCTAssertEqual(
            parser.feed("\(osc)9;\(oversized)\(bel)\(osc)133;A\(st)"),
            [.promptStart]
        )
    }

    // MARK: - Helpers

    private func assertValidShellSyntax(
        executable: String,
        snippet: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-n"]

        let stdinPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardError = stderrPipe
        process.standardOutput = Pipe()

        try process.run()
        try stdinPipe.fileHandleForWriting.write(contentsOf: Data(snippet.utf8))
        try stdinPipe.fileHandleForWriting.close()
        process.waitUntilExit()

        let errorData = try stderrPipe.fileHandleForReading.readToEnd() ?? Data()
        let errorText = String(decoding: errorData, as: UTF8.self)
        XCTAssertEqual(
            process.terminationStatus,
            0,
            "\(executable) -n failed: \(errorText)",
            file: file,
            line: line
        )
    }
}
