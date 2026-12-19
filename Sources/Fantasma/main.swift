import AppKit

// CLI routing runs before any app state is touched: `+actions`, version,
// and help flags print or post to the running instance and exit; unknown
// options fail fast with exit code 2; valid GUI launches continue below.
let cliArguments = Array(CommandLine.arguments.dropFirst())
if let exitCode = FantasmaCLI.handle(cliArguments) {
    exit(exitCode)
} else {
    let launchOptions = FantasmaCLI.parseGUILaunchOptions(cliArguments)
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let delegate = AppDelegate(
            commandOverride: launchOptions.command,
            pinned: launchOptions.pinned
        )
        app.delegate = delegate
        app.run()
    }
}
