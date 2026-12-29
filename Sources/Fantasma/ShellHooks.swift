import Foundation

/// Shells supported by Fantasma's shell integration snippet generator.
enum SupportedShell: String, CaseIterable, Sendable, Equatable, Hashable {
    case zsh
    case bash
    case fish

    /// Resolves a shell binary path or name (e.g. `/bin/zsh`, `-zsh`,
    /// `/opt/homebrew/bin/bash-5.2`, `/opt/homebrew/bin/fish`) to a
    /// supported shell, or `nil` when unrecognized or malformed.
    static func detect(from shellPath: String) -> SupportedShell? {
        let trimmed = shellPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasSuffix("/"),
              !trimmed.unicodeScalars.contains("\0") else {
            return nil
        }

        guard let rawComponent = trimmed.split(separator: "/").last else {
            return nil
        }

        // Login shells set argv[0] with a leading "-" (e.g. "-zsh").
        let stripped = rawComponent.hasPrefix("-")
            ? rawComponent.dropFirst()
            : rawComponent
        let normalized = stripped.lowercased()
        guard !normalized.isEmpty else { return nil }

        for shell in SupportedShell.allCases {
            // Homebrew also installs shells under versioned names (e.g. "zsh-5.9").
            if normalized == shell.rawValue || normalized.hasPrefix(shell.rawValue + "-") {
                return shell
            }
        }
        return nil
    }

    /// Generates an idempotent, interactive-only integration snippet for this shell.
    func integrationSnippet(options: ShellIntegrationOptions = ShellIntegrationOptions()) -> String {
        ShellHooks.snippet(for: self, options: options)
    }
}

/// Feature toggles and binary directory configuration for generated shell snippets.
struct ShellIntegrationOptions: Sendable, Equatable, Hashable {
    /// Emit OSC 7 (`file://host/path`) on each prompt so Fantasma tracks the live CWD.
    var emitWorkingDirectory: Bool
    /// Emit OSC 133 (`A`/`B`/`C`/`D;exit`) semantic prompt marks.
    var emitPromptMarks: Bool
    /// Prepend `binaryDirectory` (or `~/.local/bin` by default) to `PATH` if present.
    var configurePath: Bool
    /// Register tab completions for the `fantasma` CLI helper.
    var enableCompletions: Bool
    /// Optional custom directory containing the `fantasma` binary. When `nil`,
    /// defaults to `$HOME/.local/bin` (matching `install.sh`).
    var binaryDirectory: String?

    init(
        emitWorkingDirectory: Bool = true,
        emitPromptMarks: Bool = true,
        configurePath: Bool = true,
        enableCompletions: Bool = true,
        binaryDirectory: String? = nil
    ) {
        self.emitWorkingDirectory = emitWorkingDirectory
        self.emitPromptMarks = emitPromptMarks
        self.configurePath = configurePath
        self.enableCompletions = enableCompletions
        self.binaryDirectory = binaryDirectory
    }
}

/// Pure generators for zsh, bash, and fish shell integration snippets.
///
/// Generated snippets are:
/// - Idempotent when sourced multiple times in the same shell session, while
///   leaving the guard variable unexported so nested interactive shells still initialize.
/// - Safe in non-interactive shells, subshells, and non-TTY stdout redirections.
/// - Safe with paths containing spaces, quotes, `%`, glob characters, and UTF-8.
enum ShellHooks {
    struct CompletionEntry: Sendable, Equatable, Hashable {
        let token: String
        let description: String
    }

    struct FishFlagSpec: Sendable, Equatable, Hashable {
        let short: String?
        let long: String
        let requiresArgument: Bool
        let description: String
    }

    /// CLI `+action` entries kept directly in sync with `FantasmaCLI.actions`.
    static let completionActions: [CompletionEntry] = FantasmaCLI.actions.map { action in
        CompletionEntry(token: action, description: description(forAction: action))
    }

    /// CLI flags & aliases documented by `FantasmaCLI.usageText()`.
    static let completionFlags: [CompletionEntry] = [
        CompletionEntry(token: "--new-window", description: "Alias for +new-window"),
        CompletionEntry(token: "--pin", description: "Keep the floating terminal visible when focus is lost"),
        CompletionEntry(token: "--command", description: "Run custom command instead of login shell"),
        CompletionEntry(token: "-e", description: "Run custom command instead of login shell"),
        CompletionEntry(token: "--width", description: "One-shot float width override"),
        CompletionEntry(token: "--height", description: "One-shot float height override"),
        CompletionEntry(token: "--x", description: "One-shot float X coordinate override"),
        CompletionEntry(token: "--y", description: "One-shot float Y coordinate override"),
        CompletionEntry(token: "--version", description: "Show Fantasma version"),
        CompletionEntry(token: "-v", description: "Show Fantasma version"),
        CompletionEntry(token: "--help", description: "Show this help message"),
        CompletionEntry(token: "-h", description: "Show this help message"),
    ]

    private static let fishFlags: [FishFlagSpec] = [
        FishFlagSpec(short: nil, long: "new-window", requiresArgument: false, description: "Alias for +new-window"),
        FishFlagSpec(short: nil, long: "pin", requiresArgument: false, description: "Keep the floating terminal visible when focus is lost"),
        FishFlagSpec(short: "e", long: "command", requiresArgument: true, description: "Run custom command instead of login shell"),
        FishFlagSpec(short: nil, long: "width", requiresArgument: true, description: "One-shot float width override"),
        FishFlagSpec(short: nil, long: "height", requiresArgument: true, description: "One-shot float height override"),
        FishFlagSpec(short: nil, long: "x", requiresArgument: true, description: "One-shot float X coordinate override"),
        FishFlagSpec(short: nil, long: "y", requiresArgument: true, description: "One-shot float Y coordinate override"),
        FishFlagSpec(short: "v", long: "version", requiresArgument: false, description: "Show Fantasma version"),
        FishFlagSpec(short: "h", long: "help", requiresArgument: false, description: "Show this help message"),
    ]

    private static func description(forAction action: String) -> String {
        switch action {
        case "+new-window":
            return "Open a new normal terminal window"
        case "+toggle-float":
            return "Summon or dismiss the floating terminal"
        case "+settings":
            return "Open the Settings window"
        case "+show-config":
            return "Print resolved configuration"
        case "+list-themes":
            return "List bundled Ghostty theme names"
        case "+reload-config":
            return "Reload configuration in the running instance"
        case "+verify-bundle":
            return "Verify packaged Ghostty resources inside Fantasma.app"
        case "+version":
            return "Show Fantasma version"
        case "+help":
            return "Show this help message"
        default:
            return "Run fantasma \(action)"
        }
    }

    /// Safely single-quotes a literal argument for the target shell.
    ///
    /// Rejects empty values and values containing NUL or ASCII/C1 control
    /// characters (including CR/LF) so untrusted paths cannot inject shell syntax.
    static func shellQuote(_ value: String, for shell: SupportedShell) -> String? {
        guard !value.isEmpty, !containsControlScalar(value) else {
            return nil
        }
        switch shell {
        case .zsh, .bash:
            let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
            return "'\(escaped)'"
        case .fish:
            // In fish, single quotes treat both '\\' and '\'' as escape sequences.
            let escaped = value
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
            return "'\(escaped)'"
        }
    }

    /// Generates the complete shell integration snippet for `shell`.
    static func snippet(
        for shell: SupportedShell,
        options: ShellIntegrationOptions = ShellIntegrationOptions()
    ) -> String {
        switch shell {
        case .zsh:
            return zshSnippet(options: options)
        case .bash:
            return bashSnippet(options: options)
        case .fish:
            return fishSnippet(options: options)
        }
    }

    private static func containsControlScalar(_ value: String) -> Bool {
        for scalar in value.unicodeScalars {
            let code = scalar.value
            if code <= 0x1F || code == 0x7F || (code >= 0x80 && code <= 0x9F) {
                return true
            }
        }
        return false
    }

    private static func resolvedBinDirExpression(
        options: ShellIntegrationOptions,
        for shell: SupportedShell
    ) -> String? {
        guard options.configurePath else { return nil }
        guard let custom = options.binaryDirectory else {
            return "\"$HOME/.local/bin\""
        }
        return shellQuote(custom, for: shell)
    }

    private static func zshSnippet(options: ShellIntegrationOptions) -> String {
        var lines: [String] = [
            "# Fantasma shell integration (zsh)",
            "if [[ -n \"${ZSH_VERSION:-}\" && -o interactive && \"${ZSH_SUBSHELL:-0}\" -eq 0 && -z \"${FANTASMA_SHELL_INTEGRATION_LOADED:-}\" ]]; then",
            "  typeset -g FANTASMA_SHELL_INTEGRATION_LOADED=1",
        ]

        if let binDirExpr = resolvedBinDirExpression(options: options, for: .zsh) {
            lines.append(contentsOf: [
                "",
                "  _fantasma_bin_dir=\(binDirExpr)",
                "  if [[ -d \"$_fantasma_bin_dir\" ]] && (( ${path[(Ie)$_fantasma_bin_dir]} == 0 )); then",
                "    path=(\"$_fantasma_bin_dir\" $path)",
                "    export PATH",
                "  fi",
                "  unset _fantasma_bin_dir",
            ])
        }

        if options.emitWorkingDirectory {
            lines.append(contentsOf: [
                "",
                "  _fantasma_urlencode() {",
                "    emulate -L zsh",
                "    setopt NO_MULTIBYTE",
                "    local LC_ALL=C",
                "    local input=\"$1\"",
                "    local length=${#input}",
                "    local i=1 ch encoded=\"\" hex",
                "    while (( i <= length )); do",
                "      ch=\"${input[i]}\"",
                "      case \"$ch\" in",
                "        [A-Za-z0-9._~/-])",
                "          encoded+=\"$ch\"",
                "          ;;",
                "        *)",
                "          printf -v hex '%%%02X' $(( #ch & 0xFF ))",
                "          encoded+=\"$hex\"",
                "          ;;",
                "      esac",
                "      (( i++ ))",
                "    done",
                "    REPLY=\"$encoded\"",
                "  }",
                "",
                "  _fantasma_emit_osc7() {",
                "    emulate -L zsh",
                "    [[ -t 1 && \"${ZSH_SUBSHELL:-0}\" -eq 0 ]] || return 0",
                "    local REPLY=\"\" host=\"\"",
                "    if [[ -n \"${HOST:-}\" ]]; then",
                "      _fantasma_urlencode \"$HOST\"",
                "      host=\"$REPLY\"",
                "    fi",
                "    _fantasma_urlencode \"$PWD\"",
                "    printf '\\033]7;file://%s%s\\007' \"$host\" \"$REPLY\"",
                "  }",
            ])
        }

        if options.emitWorkingDirectory || options.emitPromptMarks {
            lines.append("")
            if options.emitPromptMarks {
                lines.append("  typeset -g _fantasma_cmd_running=0")
                lines.append("")
            }

            lines.append("  _fantasma_precmd() {")
            lines.append("    local exit_status=$?")
            lines.append("    emulate -L zsh")
            lines.append("    [[ -t 1 && \"${ZSH_SUBSHELL:-0}\" -eq 0 ]] || return 0")
            if options.emitPromptMarks {
                lines.append(contentsOf: [
                    "    if (( ${_fantasma_cmd_running:-0} )); then",
                    "      printf '\\033]133;D;%d\\007' \"$exit_status\"",
                    "      _fantasma_cmd_running=0",
                    "    fi",
                ])
            }
            if options.emitWorkingDirectory {
                lines.append("    _fantasma_emit_osc7")
            }
            if options.emitPromptMarks {
                lines.append(contentsOf: [
                    "    printf '\\033]133;A\\007'",
                    "    local _fantasma_mark_b=$'\\033]133;B\\007'",
                    "    if [[ \"${PS1:-}\" != *\"${_fantasma_mark_b}\"* ]]; then",
                    "      PS1=\"${PS1:-}%{${_fantasma_mark_b}%}\"",
                    "    fi",
                ])
            }
            lines.append("  }")

            if options.emitPromptMarks {
                lines.append(contentsOf: [
                    "",
                    "  _fantasma_preexec() {",
                    "    emulate -L zsh",
                    "    [[ -t 1 && \"${ZSH_SUBSHELL:-0}\" -eq 0 ]] || return 0",
                    "    _fantasma_cmd_running=1",
                    "    printf '\\033]133;C\\007'",
                    "  }",
                ])
            }

            lines.append(contentsOf: [
                "",
                "  autoload -Uz add-zsh-hook",
                "  add-zsh-hook precmd _fantasma_precmd",
            ])
            if options.emitPromptMarks {
                lines.append("  add-zsh-hook preexec _fantasma_preexec")
            }
        }

        if options.enableCompletions {
            lines.append(contentsOf: [
                "",
                "  _fantasma_complete() {",
                "    local -a actions",
                "    actions=(",
            ])
            for entry in completionActions + completionFlags {
                let escapedDesc = entry.description.replacingOccurrences(of: "'", with: "'\\''")
                lines.append("      '\(entry.token):\(escapedDesc)'")
            }
            lines.append(contentsOf: [
                "    )",
                "    _describe -t commands 'fantasma' actions",
                "  }",
                "  if (( $+functions[compdef] )); then",
                "    compdef _fantasma_complete fantasma",
                "  fi",
            ])
        }

        lines.append("fi")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func bashSnippet(options: ShellIntegrationOptions) -> String {
        var lines: [String] = [
            "# Fantasma shell integration (bash)",
            "if [ -n \"${BASH_VERSION:-}\" ] && [ \"${BASH_SUBSHELL:-0}\" -eq 0 ] && [ -z \"${FANTASMA_SHELL_INTEGRATION_LOADED:-}\" ]; then",
            "  case \"$-\" in",
            "    *i*)",
            "      FANTASMA_SHELL_INTEGRATION_LOADED=1",
        ]

        if let binDirExpr = resolvedBinDirExpression(options: options, for: .bash) {
            lines.append(contentsOf: [
                "",
                "      _fantasma_bin_dir=\(binDirExpr)",
                "      if [ -d \"$_fantasma_bin_dir\" ]; then",
                "        case \":${PATH}:\" in",
                "          *:\"$_fantasma_bin_dir\":*) ;;",
                "          *) export PATH=\"${_fantasma_bin_dir}:${PATH}\" ;;",
                "        esac",
                "      fi",
                "      unset _fantasma_bin_dir",
            ])
        }

        if options.emitWorkingDirectory {
            lines.append(contentsOf: [
                "",
                "      _fantasma_urlencode() {",
                "        local LC_ALL=C",
                "        local input=\"$1\"",
                "        local length=${#input}",
                "        local i=0 ch encoded=\"\" hex",
                "        while [ \"$i\" -lt \"$length\" ]; do",
                "          ch=\"${input:i:1}\"",
                "          case \"$ch\" in",
                "            [A-Za-z0-9._~/-])",
                "              encoded+=\"$ch\"",
                "              ;;",
                "            *)",
                "              printf -v hex '%02X' \"'$ch\"",
                "              encoded+=\"%${hex#${hex%??}}\"",
                "              ;;",
                "          esac",
                "          i=$((i + 1))",
                "        done",
                "        _FANTASMA_URLENCODED=\"$encoded\"",
                "      }",
                "",
                "      _fantasma_emit_osc7() {",
                "        [ -t 1 ] && [ \"${BASH_SUBSHELL:-0}\" -eq 0 ] || return 0",
                "        local host=\"\" encoded_path=\"\"",
                "        if [ -n \"${HOSTNAME:-}\" ]; then",
                "          _fantasma_urlencode \"$HOSTNAME\"",
                "          host=\"$_FANTASMA_URLENCODED\"",
                "        fi",
                "        _fantasma_urlencode \"$PWD\"",
                "        encoded_path=\"$_FANTASMA_URLENCODED\"",
                "        printf '\\033]7;file://%s%s\\007' \"$host\" \"$encoded_path\"",
                "      }",
            ])
        }

        if options.emitWorkingDirectory || options.emitPromptMarks {
            lines.append("")
            if options.emitPromptMarks {
                lines.append(contentsOf: [
                    "      _fantasma_cmd_running=0",
                    "      _fantasma_at_prompt=0",
                    "",
                    "      _fantasma_preexec() {",
                    "        [ -t 1 ] && [ \"${BASH_SUBSHELL:-0}\" -eq 0 ] || return 0",
                    "        if [ \"${_fantasma_at_prompt:-0}\" -eq 1 ]; then",
                    "          _fantasma_at_prompt=0",
                    "          _fantasma_cmd_running=1",
                    "          printf '\\033]133;C\\007'",
                    "        fi",
                    "      }",
                    "",
                    "      _fantasma_prompt_start() {",
                    "        local exit_status=$?",
                    "        _fantasma_at_prompt=0",
                    "        if [ -t 1 ] && [ \"${BASH_SUBSHELL:-0}\" -eq 0 ] && [ \"${_fantasma_cmd_running:-0}\" -eq 1 ]; then",
                    "          printf '\\033]133;D;%d\\007' \"$exit_status\"",
                    "          _fantasma_cmd_running=0",
                    "        fi",
                    "        return \"$exit_status\"",
                    "      }",
                    "",
                ])
            }

            lines.append("      _fantasma_prompt_end() {")
            lines.append("        local exit_status=$?")
            if options.emitWorkingDirectory {
                lines.append("        _fantasma_emit_osc7")
            }
            if options.emitPromptMarks {
                lines.append(contentsOf: [
                    "        if [ -t 1 ] && [ \"${BASH_SUBSHELL:-0}\" -eq 0 ]; then",
                    "          printf '\\033]133;A\\007'",
                    "        fi",
                    "        case \"${PS1:-}\" in",
                    "          *']133;B'*) ;;",
                    "          *) PS1=\"${PS1:-}\\[\\033]133;B\\007\\]\" ;;",
                    "        esac",
                    "        _fantasma_at_prompt=1",
                ])
            }
            lines.append("        return \"$exit_status\"")
            lines.append("      }")
            lines.append("")

            if options.emitPromptMarks {
                lines.append(contentsOf: [
                    "      case \"$(declare -p PROMPT_COMMAND 2>/dev/null || true)\" in",
                    "        \"declare -a\"*)",
                    "          PROMPT_COMMAND=(_fantasma_prompt_start \"${PROMPT_COMMAND[@]}\" _fantasma_prompt_end)",
                    "          ;;",
                    "        *)",
                    "          if [ -n \"${PROMPT_COMMAND:-}\" ]; then",
                    "            PROMPT_COMMAND=\"_fantasma_prompt_start\"$'\\n'\"${PROMPT_COMMAND}\"$'\\n'\"_fantasma_prompt_end\"",
                    "          else",
                    "            PROMPT_COMMAND=\"_fantasma_prompt_start\"$'\\n'\"_fantasma_prompt_end\"",
                    "          fi",
                    "          ;;",
                    "      esac",
                    "      trap '_fantasma_preexec' DEBUG",
                ])
            } else {
                lines.append(contentsOf: [
                    "      case \"$(declare -p PROMPT_COMMAND 2>/dev/null || true)\" in",
                    "        \"declare -a\"*)",
                    "          PROMPT_COMMAND+=(\"_fantasma_prompt_end\")",
                    "          ;;",
                    "        *)",
                    "          if [ -n \"${PROMPT_COMMAND:-}\" ]; then",
                    "            PROMPT_COMMAND=\"${PROMPT_COMMAND}\"$'\\n'\"_fantasma_prompt_end\"",
                    "          else",
                    "            PROMPT_COMMAND=\"_fantasma_prompt_end\"",
                    "          fi",
                    "          ;;",
                    "      esac",
                ])
            }
        }

        if options.enableCompletions {
            let words = (completionActions + completionFlags).map(\.token).joined(separator: " ")
            lines.append(contentsOf: [
                "",
                "      _fantasma_complete() {",
                "        local IFS=$' \\t\\n'",
                "        local cur=\"${COMP_WORDS[COMP_CWORD]:-}\"",
                "        local opts=\"\(words)\"",
                "        COMPREPLY=( $(compgen -W \"$opts\" -- \"$cur\") )",
                "      }",
                "      if type complete >/dev/null 2>&1; then",
                "        complete -F _fantasma_complete fantasma",
                "      fi",
            ])
        }

        lines.append(contentsOf: [
            "      ;;",
            "  esac",
            "fi",
        ])
        return lines.joined(separator: "\n") + "\n"
    }

    private static func fishSnippet(options: ShellIntegrationOptions) -> String {
        var lines: [String] = [
            "# Fantasma shell integration (fish)",
            "if status is-interactive; and not set -q _fantasma_shell_integration_loaded",
            "    set -g _fantasma_shell_integration_loaded 1",
        ]

        if let binDirExpr = resolvedBinDirExpression(options: options, for: .fish) {
            lines.append(contentsOf: [
                "",
                "    set -l _fantasma_bin_dir \(binDirExpr)",
                "    if test -d \"$_fantasma_bin_dir\"; and not contains -- \"$_fantasma_bin_dir\" $PATH",
                "        set -gx PATH \"$_fantasma_bin_dir\" $PATH",
                "    end",
            ])
        }

        if options.emitWorkingDirectory {
            lines.append(contentsOf: [
                "",
                "    function _fantasma_emit_osc7",
                "        isatty stdout; or return",
                "        set -l host (string escape --style=url -- \"$hostname\")",
                "        set -l encoded (string replace -a '%2F' '/' -- (string escape --style=url -- \"$PWD\"))",
                "        printf '\\033]7;file://%s%s\\007' \"$host\" \"$encoded\"",
                "    end",
            ])
        }

        if options.emitPromptMarks {
            lines.append(contentsOf: [
                "",
                "    function _fantasma_postexec --on-event fish_postexec",
                "        set -l exit_status $status",
                "        isatty stdout; or return",
                "        printf '\\033]133;D;%d\\007' \"$exit_status\"",
                "    end",
                "",
                "    function _fantasma_preexec --on-event fish_preexec",
                "        isatty stdout; or return",
                "        printf '\\033]133;C\\007'",
                "    end",
            ])
        }

        if options.emitWorkingDirectory || options.emitPromptMarks {
            lines.append(contentsOf: [
                "",
                "    function _fantasma_on_prompt --on-event fish_prompt",
                "        isatty stdout; or return",
            ])
            if options.emitWorkingDirectory {
                lines.append("        _fantasma_emit_osc7")
            }
            if options.emitPromptMarks {
                lines.append("        printf '\\033]133;A\\007'")
            }
            lines.append("    end")
        }

        if options.emitPromptMarks {
            lines.append(contentsOf: [
                "",
                "    if functions -q fish_prompt; and not functions -q _fantasma_orig_fish_prompt",
                "        functions -c fish_prompt _fantasma_orig_fish_prompt",
                "        function fish_prompt",
                "            _fantasma_orig_fish_prompt",
                "            if isatty stdout",
                "                printf '\\033]133;B\\007'",
                "            end",
                "        end",
                "    end",
            ])
        }

        if options.enableCompletions {
            lines.append(contentsOf: [
                "",
                "    complete -c fantasma -e",
            ])
            for entry in completionActions {
                let desc = shellQuote(entry.description, for: .fish) ?? "''"
                let token = shellQuote(entry.token, for: .fish) ?? "''"
                lines.append("    complete -c fantasma -f -a \(token) -d \(desc)")
            }
            for flag in fishFlags {
                let desc = shellQuote(flag.description, for: .fish) ?? "''"
                var parts = ["complete -c fantasma"]
                if let short = flag.short {
                    parts.append("-s \(short)")
                }
                parts.append("-l \(flag.long)")
                if flag.requiresArgument {
                    parts.append("-r")
                }
                parts.append("-d \(desc)")
                lines.append("    " + parts.joined(separator: " "))
            }
        }

        lines.append("end")
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Semantic terminal events parsed from OSC 7, OSC 9, OSC 777, and OSC 133 escapes.
enum OSCEvent: Sendable, Equatable, Hashable {
    case workingDirectory(host: String?, path: String)
    case notification(title: String?, body: String)
    case promptStart
    case commandStart
    case commandExecuted
    case commandFinished(exitCode: Int?)
}

/// Hardened streaming and one-shot parser for terminal OSC sequences:
/// - OSC 7: `file://[host]/path` working directory URIs
/// - OSC 9: iTerm2/ConEmu desktop notifications (ignoring ConEmu `9;4;` progress)
/// - OSC 777: `notify;title;body` desktop notifications
/// - OSC 133: `A`/`B`/`C`/`D[;exit]` semantic prompt marks
///
/// Supports both BEL (`\u{07}`) and ST (`ESC \`) terminators and bounds
/// internal buffering so unterminated sequences cannot grow memory unboundedly.
struct OSCParser: Sendable {
    /// Maximum OSC payload size buffered before an unterminated sequence is dropped.
    static let maxSequenceLength = 16_384
    /// Maximum sanitized notification title length (in Characters).
    static let maxNotificationTitleLength = 128
    /// Maximum sanitized notification body length (in Characters).
    static let maxNotificationBodyLength = 512
    /// Maximum decoded working directory path byte length (`PATH_MAX` on macOS).
    static let maxWorkingDirectoryPathLength = 4_096
    /// Maximum decoded hostname byte length (RFC 1035).
    static let maxHostLength = 255

    private enum State: Sendable {
        case ground
        case escape
        case oscBody
        case oscEscape
    }

    private var state: State = .ground
    private var buffer = ""
    private var scalarCount = 0
    private var overflowed = false

    init() {}

    /// Clears any in-flight partial escape state.
    mutating func reset() {
        state = .ground
        buffer.removeAll(keepingCapacity: false)
        scalarCount = 0
        overflowed = false
    }

    /// Feeds a chunk of terminal output into the streaming parser, returning
    /// every valid `OSCEvent` completed within this chunk.
    mutating func feed(_ chunk: String) -> [OSCEvent] {
        var events: [OSCEvent] = []
        for scalar in chunk.unicodeScalars {
            switch state {
            case .ground:
                if scalar == "\u{1B}" {
                    state = .escape
                }

            case .escape:
                if scalar == "]" {
                    startOSCBody()
                } else if scalar == "\u{1B}" {
                    state = .escape
                } else {
                    state = .ground
                }

            case .oscBody:
                if scalar == "\u{07}" {
                    finishOSCBody(into: &events)
                } else if scalar == "\u{1B}" {
                    state = .oscEscape
                } else if scalar == "\u{18}" || scalar == "\u{1A}" {
                    // CAN / SUB aborts an in-progress control string.
                    abortOSCBody()
                } else if !overflowed {
                    if scalarCount < Self.maxSequenceLength {
                        buffer.unicodeScalars.append(scalar)
                        scalarCount += 1
                    } else {
                        overflowed = true
                        buffer.removeAll(keepingCapacity: false)
                    }
                }

            case .oscEscape:
                if scalar == "\\" {
                    finishOSCBody(into: &events)
                } else if scalar == "]" {
                    // Unterminated previous OSC aborted by a new OSC introducer.
                    startOSCBody()
                } else if scalar == "\u{1B}" {
                    abortOSCBody()
                    state = .escape
                } else {
                    abortOSCBody()
                }
            }
        }
        return events
    }

    private mutating func startOSCBody() {
        buffer.removeAll(keepingCapacity: true)
        scalarCount = 0
        overflowed = false
        state = .oscBody
    }

    private mutating func abortOSCBody() {
        buffer.removeAll(keepingCapacity: false)
        scalarCount = 0
        overflowed = false
        state = .ground
    }

    private mutating func finishOSCBody(into events: inout [OSCEvent]) {
        defer {
            buffer.removeAll(keepingCapacity: false)
            scalarCount = 0
            overflowed = false
            state = .ground
        }
        guard !overflowed else { return }
        if let event = Self.parsePayload(buffer) {
            events.append(event)
        }
    }

    /// Parses all valid OSC events contained in `input`.
    static func parse(_ input: String) -> [OSCEvent] {
        var parser = OSCParser()
        return parser.feed(input)
    }

    /// Parses a single complete OSC sequence (`ESC ] <payload> (BEL | ESC \)`)
    /// with no leading/trailing characters or embedded terminators.
    static func parseSequence(_ sequence: String) -> OSCEvent? {
        let scalars = sequence.unicodeScalars
        var start = scalars.startIndex
        let end = scalars.endIndex

        guard start < end, scalars[start] == "\u{1B}" else { return nil }
        start = scalars.index(after: start)
        guard start < end, scalars[start] == "]" else { return nil }
        start = scalars.index(after: start)

        guard start < end else { return nil }
        let lastIndex = scalars.index(before: end)
        let payloadEnd: String.UnicodeScalarView.Index
        if scalars[lastIndex] == "\u{07}" {
            payloadEnd = lastIndex
        } else if scalars[lastIndex] == "\\", lastIndex > start {
            let beforeLast = scalars.index(before: lastIndex)
            guard scalars[beforeLast] == "\u{1B}" else { return nil }
            payloadEnd = beforeLast
        } else {
            return nil
        }

        var count = 0
        var idx = start
        while idx < payloadEnd {
            let scalar = scalars[idx]
            if scalar == "\u{07}" || scalar == "\u{1B}" || scalar == "\u{18}" || scalar == "\u{1A}" {
                return nil
            }
            count += 1
            if count > maxSequenceLength {
                return nil
            }
            idx = scalars.index(after: idx)
        }

        let payload = String(Substring(scalars[start..<payloadEnd]))
        return parsePayload(payload)
    }

    /// Parses the inner OSC payload between `ESC ]` and its BEL/ST terminator.
    static func parsePayload(_ payload: String) -> OSCEvent? {
        guard let separator = payload.firstIndex(of: ";") else {
            return nil
        }
        let code = payload[..<separator]
        let body = payload[payload.index(after: separator)...]

        switch code {
        case "7":
            return parseOSC7(body)
        case "9":
            return parseOSC9(body)
        case "777":
            return parseOSC777(body)
        case "133":
            return parseOSC133(body)
        default:
            return nil
        }
    }

    // MARK: - OSC 7 (Working Directory)

    private static func parseOSC7(_ value: Substring) -> OSCEvent? {
        guard let afterSchemeIndex = matchASCIIScheme(value, lowercaseASCII: [0x66, 0x69, 0x6C, 0x65, 0x3A, 0x2F, 0x2F]) else {
            return nil
        }
        let remainder = value[afterSchemeIndex...]
        guard let pathStart = remainder.firstIndex(of: "/") else {
            return nil
        }

        let rawHost = remainder[..<pathStart]
        let rawPath = remainder[pathStart...]

        let host: String?
        if rawHost.isEmpty {
            host = nil
        } else {
            guard let sanitizedHost = sanitizeHost(rawHost) else {
                return nil
            }
            host = sanitizedHost
        }

        guard let decodedPath = percentDecodeUTF8(rawPath),
              let sanitizedPath = sanitizeWorkingDirectoryPath(decodedPath) else {
            return nil
        }

        return .workingDirectory(host: host, path: sanitizedPath)
    }

    private static func matchASCIIScheme(
        _ value: Substring,
        lowercaseASCII expected: [UInt8]
    ) -> String.Index? {
        let utf8 = value.utf8
        guard utf8.count >= expected.count else { return nil }
        var idx = utf8.startIndex
        for expectedByte in expected {
            let rawByte = utf8[idx]
            let lowerByte = (rawByte >= 0x41 && rawByte <= 0x5A) ? (rawByte + 32) : rawByte
            guard lowerByte == expectedByte else { return nil }
            idx = utf8.index(after: idx)
        }
        return idx
    }

    private static func sanitizeHost(_ rawHost: Substring) -> String? {
        guard let decoded = percentDecodeUTF8(rawHost),
              !decoded.isEmpty,
              decoded.utf8.count <= maxHostLength,
              !containsControlScalar(decoded) else {
            return nil
        }
        for scalar in decoded.unicodeScalars {
            if scalar == " " || scalar == "/" || scalar == "\\" || scalar == "@" || scalar == "?" || scalar == "#" {
                return nil
            }
        }
        return decoded
    }

    private static func sanitizeWorkingDirectoryPath(_ decoded: String) -> String? {
        guard decoded.hasPrefix("/"),
              decoded.utf8.count <= maxWorkingDirectoryPathLength,
              !containsControlScalar(decoded) else {
            return nil
        }

        var components: [Substring] = []
        for segment in decoded.split(separator: "/", omittingEmptySubsequences: true) {
            if segment == "." {
                continue
            }
            if segment == ".." {
                // Reject path traversal segments (including percent-decoded %2e%2e).
                return nil
            }
            components.append(segment)
        }

        if components.isEmpty {
            return "/"
        }
        return "/" + components.joined(separator: "/")
    }

    /// Strictly decodes `%XX` sequences into UTF-8 bytes, rejecting embedded
    /// NUL bytes (`\0` or `%00`), truncated/non-hex escapes, and invalid UTF-8.
    private static func percentDecodeUTF8(_ raw: Substring) -> String? {
        let utf8 = raw.utf8
        var bytes: [UInt8] = []
        bytes.reserveCapacity(utf8.count)

        var index = utf8.startIndex
        let end = utf8.endIndex
        while index < end {
            let byte = utf8[index]
            if byte == 0x00 {
                return nil
            }
            if byte == 0x25 { // '%'
                let hiIndex = utf8.index(after: index)
                guard hiIndex < end else { return nil }
                let loIndex = utf8.index(after: hiIndex)
                guard loIndex < end else { return nil }
                guard let hi = hexDigitValue(utf8[hiIndex]),
                      let lo = hexDigitValue(utf8[loIndex]) else {
                    return nil
                }
                let decoded = (hi << 4) | lo
                if decoded == 0x00 {
                    return nil
                }
                bytes.append(decoded)
                index = utf8.index(after: loIndex)
            } else {
                bytes.append(byte)
                index = utf8.index(after: index)
            }
        }
        return String(bytes: bytes, encoding: .utf8)
    }

    private static func hexDigitValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: return byte - 0x30 // '0'...'9'
        case 0x41...0x46: return byte - 0x41 + 10 // 'A'...'F'
        case 0x61...0x66: return byte - 0x61 + 10 // 'a'...'f'
        default: return nil
        }
    }

    private static func containsControlScalar(_ value: String) -> Bool {
        for scalar in value.unicodeScalars {
            let code = scalar.value
            if code <= 0x1F || code == 0x7F || (code >= 0x80 && code <= 0x9F) {
                return true
            }
        }
        return false
    }

    // MARK: - OSC 9 & OSC 777 (Notifications)

    private static func parseOSC9(_ value: Substring) -> OSCEvent? {
        if isConEmuProgressPayload(value) {
            return nil
        }
        let body = sanitizeNotificationText(value, maxLength: maxNotificationBodyLength)
        guard !body.isEmpty else { return nil }
        return .notification(title: nil, body: body)
    }

    /// ConEmu / Ghostty progress reporting uses `OSC 9;4;<state>[;<progress>]`
    /// where `<state>` is `0`..`4`; exclude these from desktop notifications.
    private static func isConEmuProgressPayload(_ value: Substring) -> Bool {
        guard value.hasPrefix("4;") else { return false }
        let rest = value.dropFirst(2)
        guard !rest.isEmpty else { return false }

        let stateField: Substring
        let progressField: Substring?
        if let semi = rest.firstIndex(of: ";") {
            stateField = rest[..<semi]
            progressField = rest[rest.index(after: semi)...]
        } else {
            stateField = rest
            progressField = nil
        }

        guard stateField.unicodeScalars.count == 1,
              let stateScalar = stateField.unicodeScalars.first,
              stateScalar.value >= 0x30 && stateScalar.value <= 0x34 else {
            return false
        }

        if let progressField, !progressField.isEmpty {
            return progressField.unicodeScalars.allSatisfy { $0.value >= 0x30 && $0.value <= 0x39 }
        }
        return true
    }

    private static func parseOSC777(_ value: Substring) -> OSCEvent? {
        guard let firstSemi = value.firstIndex(of: ";") else { return nil }
        let command = value[..<firstSemi]
        guard command == "notify" else { return nil }

        let afterCommand = value[value.index(after: firstSemi)...]
        guard let secondSemi = afterCommand.firstIndex(of: ";") else { return nil }

        let rawTitle = afterCommand[..<secondSemi]
        let rawBody = afterCommand[afterCommand.index(after: secondSemi)...]

        let sanitizedTitle = sanitizeNotificationText(rawTitle, maxLength: maxNotificationTitleLength)
        let sanitizedBody = sanitizeNotificationText(rawBody, maxLength: maxNotificationBodyLength)

        let title: String? = sanitizedTitle.isEmpty ? nil : sanitizedTitle
        guard title != nil || !sanitizedBody.isEmpty else { return nil }
        return .notification(title: title, body: sanitizedBody)
    }

    /// Strips CR/LF, tabs, Unicode line/paragraph separators (collapsing runs
    /// to a single space), drops C0/DEL/C1 control characters, trims outer
    /// spaces, and caps length at `maxLength` Characters.
    private static func sanitizeNotificationText(_ raw: Substring, maxLength: Int) -> String {
        guard maxLength > 0 else { return "" }
        var scalars = String.UnicodeScalarView()
        var pendingSpace = false
        var hasContent = false

        for scalar in raw.unicodeScalars {
            let code = scalar.value
            if code == 0x09 || code == 0x0A || code == 0x0D || code == 0x2028 || code == 0x2029 {
                if hasContent {
                    pendingSpace = true
                }
                continue
            }
            if code <= 0x1F || code == 0x7F || (code >= 0x80 && code <= 0x9F) {
                continue
            }
            if scalar == " " {
                if hasContent {
                    pendingSpace = true
                }
                continue
            }
            if pendingSpace {
                scalars.append(" ")
                pendingSpace = false
            }
            scalars.append(scalar)
            hasContent = true
        }

        let cleaned = String(scalars)
        if cleaned.count <= maxLength {
            return cleaned
        }
        return String(cleaned.prefix(maxLength))
    }

    // MARK: - OSC 133 (Semantic Prompt Marks)

    private static func parseOSC133(_ value: Substring) -> OSCEvent? {
        guard !value.isEmpty else { return nil }

        let kind: Substring
        let rest: Substring?
        if let semi = value.firstIndex(of: ";") {
            kind = value[..<semi]
            rest = value[value.index(after: semi)...]
        } else {
            kind = value
            rest = nil
        }

        switch kind {
        case "A":
            return .promptStart
        case "B":
            return .commandStart
        case "C":
            return .commandExecuted
        case "D":
            guard let rest, !rest.isEmpty else {
                return .commandFinished(exitCode: nil)
            }
            let exitToken: Substring
            if let nextSemi = rest.firstIndex(of: ";") {
                exitToken = rest[..<nextSemi]
            } else {
                exitToken = rest
            }
            return .commandFinished(exitCode: parseExitCode(exitToken))
        default:
            return nil
        }
    }

    private static func parseExitCode(_ token: Substring) -> Int? {
        guard !token.isEmpty,
              token.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }),
              let value = Int(token),
              value >= 0,
              value <= 255 else {
            return nil
        }
        return value
    }
}
