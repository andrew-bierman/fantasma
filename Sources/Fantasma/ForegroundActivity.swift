import AppKit

/// Whether a terminal is running a command that hiding, closing or quitting
/// would end. One per surface.
struct ForegroundActivity {
    struct Sample: Equatable {
        /// Something other than the shell has the terminal.
        let isBusy: Bool
        /// Ending the terminal now would lose a command the person started.
        let isRunningCommand: Bool
        let name: String?
    }

    let shellName: String
    /// A configured command is the terminal itself, not work inside it.
    let hasCustomCommand: Bool
    private(set) var shellPid: pid_t?

    init(shellName: String, hasCustomCommand: Bool) {
        self.shellName = shellName
        self.hasCustomCommand = hasCustomCommand
    }

    /// The first prompt comes from the shell, whatever it is called: `.zshrc`
    /// may have replaced the login shell with another one.
    mutating func promptShown(pid: pid_t?) {
        if shellPid == nil, !hasCustomCommand { shellPid = pid }
    }

    mutating func sample(pid: pid_t?, name: String?) -> Sample {
        let result = BusyTitle.hasRunningCommand(
            foregroundPid: pid, foregroundName: name, shellName: shellName, shellPid: shellPid
        )
        shellPid = result.lockedShellPid
        return Sample(
            isBusy: result.isBusy, isRunningCommand: result.isBusy && !hasCustomCommand, name: name
        )
    }

    /// The one rule for ending the float's shell. `requested` is what the
    /// settings ask for; `hasUnseenOutput` means a command was running when the
    /// float was hidden and nobody has looked since.
    static func mayReleaseFloat(requested: Bool, isRunningCommand: Bool, hasUnseenOutput: Bool) -> Bool {
        requested && !isRunningCommand && !hasUnseenOutput
    }

    /// "“make” is still running and will be stopped."
    static func stopWarning(for names: [String?]) -> String {
        let quoted = names.map { name in
            guard let name, !name.isEmpty else { return "a command" }
            return "“\(name)”"
        }
        let list = ListFormatter.localizedString(byJoining: quoted)
        let sentence = "\(list) \(quoted.count == 1 ? "is" : "are") still running and will be stopped."
        return sentence.prefix(1).uppercased() + sentence.dropFirst()
    }

    @MainActor
    static func stopAlert(question: String, action: String, names: [String?]) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = stopWarning(for: names)
        alert.addButton(withTitle: action)
        // AppKit gives a button with this title the Escape key.
        alert.addButton(withTitle: "Cancel")
        return alert
    }
}
