# Security

Fantasma is an unsandboxed macOS terminal emulator that spawns the user's login shell and exposes a local control socket, an in-app updater, and a shell installer. Because a terminal runs directly with the user's privileges, Fantasma enforces strict boundaries around local IPC, software supply-chain updates, terminal escape/link actions, and filesystem writes.

---

## Threat model and trust boundaries

```mermaid
flowchart LR
    subgraph UntrustedNet["Untrusted Network / Release Transport"]
        GHAPI["api.github.com (releases/latest)"]
        GHCDN["github.com (release ZIP + .sha256)"]
    end

    subgraph UntrustedLocal["Untrusted Local Inputs"]
        OtherUID["Other-UID local users"]
        SameUID["Unsolicited same-UID local processes"]
        PTYOut["Untrusted PTY output (OSC 7 / OSC 8 / OSC 52 / links)"]
    end

    subgraph Trusted["Fantasma Process (Hardened Runtime, Team 666HGMV2LU)"]
        IPC["FantasmaIPCServer / Client (0700 dir, 0600 sock, LOCAL_PEERTOKEN + SecCode)"]
        Upd["UpdateChecker + UpdateInstaller (HTTPS, SHA-256, ZIP parser, codesign -R, syspolicy_check, renamex_np)"]
        Surf["TerminalSurface (clipboard-read=deny, openableURL allowlist, OSC 7 filter)"]
        FS["FantasmaConfigLoader / FloatFrameState / DebugLog (symlink-safe & O_NOFOLLOW writes)"]
    end

    GHAPI -->|"strict version > current + sha256 digest"| Upd
    GHCDN -->|"HTTPS pin + 64 KiB streaming SHA-256"| Upd
    OtherUID -.->|"blocked by 0700/0600 + getpeereid"| IPC
    SameUID -.->|"blocked by LOCAL_PEERTOKEN + Developer ID / cdhash"| IPC
    PTYOut -->|"filtered before NSWorkspace / clipboard / spawn"| Surf
```

### Assets and threats in scope

| Threat surface | Attack scenario | Primary mitigation |
| --- | --- | --- |
| Local IPC (`ipc.sock`) | Another local user or an unauthorized same-UID process sends `+new-window -e <cmd>` to execute arbitrary commands, or plants a rogue socket to snoop CLI `-e` arguments | `0700` directory + `0600` socket + mutual `getpeereid` / `LOCAL_PEERTOKEN` + `SecCodeCheckValidity` before payload bytes are read or sent |
| In-app update (`UpdateChecker` / `UpdateInstaller`) | MITM, compromised mirror, downgrade attack, ZIP-slip / zip-bomb / central-vs-local header smuggling, unsigned/re-signed bundle, or TOCTOU swap | Strict HTTPS GitHub URL pinning, `latest > current`, streaming SHA-256, pre-extraction binary ZIP validator, `codesign -R` (team `666HGMV2LU`), `syspolicy_check`/`spctl`, `+verify-bundle`, atomic `renamex_np` swap |
| Shell installer (`install.sh`) | HTTP downgrade, token leakage in argv, tampered archive/checksum, symlink bundle smuggling, partial install leaving broken app | `curl --proto '=https' --tlsv1.2`, `umask 077` auth file, exact asset & `.sha256` URL/filename validation, symlink checks, `codesign -R`, `syspolicy_check`/`spctl`, rollback `EXIT` trap |
| Terminal output (`TerminalSurface`, `LastWorkingDirectory`) | Malicious remote output steals macOS clipboard via OSC 52, launches `file:` / custom URL handlers via OSC 8 or text links, or poisons `cwd` via OSC 7 | `clipboard-read = deny`, strict `http`/`https`/`mailto` URL allowlist rejecting control characters, OSC 7 path validation (`/` prefix, no NUL, no root-equivalent paths, `X_OK` check) |
| Config, state & logs (`FantasmaConfigLoader`, `FloatFrameState`, `DebugLog`) | Symlink planting, symlink loop DoS, newline directive injection in `fantasma.conf`, log injection, or unbounded log growth | Symlink resolution with 40-hop `ELOOP` guard + atomic writes, newline sanitization in `saveSettings` and `fantasmaLog`, `O_NOFOLLOW` + `0600` + `S_IFREG` check + 1 MB truncation on `fantasma.log` |

### Explicitly out of scope

- **Malicious `root` or compromised Apple Developer ID signing key:** root can inspect process memory or replace binaries regardless of userland checks.
- **Commands executed intentionally inside a Fantasma shell:** Fantasma is not App Sandboxed; child shells run with the user's normal macOS permissions.
- **Physical access to an unlocked session.**

---

## Local IPC authentication

Fantasma's local control channel (`~/Library/Application Support/Fantasma/ipc.sock`) is implemented in [`Sources/Fantasma/FantasmaIPC.swift`](../Sources/Fantasma/FantasmaIPC.swift). Because `+new-window -e <command>` spawns a process inside Fantasma, IPC authentication enforces **both** filesystem isolation and **mutual kernel-backed code-signature authentication**—going strictly beyond traditional UID-only `LOCAL_PEERCRED` checks.

### Filesystem and socket invariants

- **Socket directory (`FantasmaIPC.prepareSocketDirectory`):** validates an absolute, NUL-free path fitting `sockaddr_un.sun_path`, creates the parent directory with `0700`, inspects it with `lstat` (rejecting symlinks and non-directories), verifies `st_uid == geteuid()`, and enforces `chmod(..., 0o700)`.
- **Startup lock (`acquireStartupLock`):** opens `ipc.sock.lock` with `O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW` (`0600`) and acquires `flock(LOCK_EX | LOCK_NB)` (bounded to `1 s`) so concurrent launches cannot unlink a freshly bound socket before `listen` completes.
- **Stale socket removal (`removeStaleSocketIfSafe`):** `lstat` verifies the existing path is a real socket (`S_IFSOCK`) owned by `geteuid()`, probes it with `connect`, and only unlinks on `ECONNREFUSED` or `ENOENT`.
- **Socket permissions & owned-inode cleanup:** immediately after `bind`, the server applies `chmod(socketPath, 0o600)`, re-checks `lstat` (`S_IFSOCK`), and records `(st_dev, st_ino)` in `BoundSocketIdentity`. On `stop()`, `unlinkOwnedSocket` unlinks the path *before* closing the listener and only if `lstat` still matches that exact `(dev, ino)`.
- **Client pre-connect checks (`validateClientSocketPath`):** before calling `connect`, the client uses `lstat` to verify that the parent directory is a real directory owned by `geteuid()` with no group/other write bits (`(st_mode & 0o022) == 0`), and that `ipc.sock` is a real `S_IFSOCK` owned by `geteuid()`.

### Mutual peer identity verification (`FantasmaIPCPeerAuthenticator`)

Both `FantasmaIPCServer.handleClient` (before reading request bytes) and `FantasmaIPCClient.send` (before writing request bytes, preventing a rogue local socket from reading `-e`/`--command` arguments) execute `authenticate(socketFD:)`:

1. **Peer UID check:** calls `getpeereid(socketFD, &peerUID, &peerGID)` and requires `peerUID == expectedUID` (`geteuid()`).
2. **Kernel audit token:** calls `getsockopt(socketFD, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &tokenLength)` to retrieve the kernel-populated `audit_token_t` (avoiding PID-reuse races inherent to PID-based lookups) and verifies `token.val.1` (EUID) equals `expectedUID`.
3. **Code-signing resolution:** resolves the peer's live `SecCode` from the audit token via `SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: tokenData], [], &peerCode)`.
4. **Fail-closed signature policy (`currentProcessPolicy()`):**
   - **Developer ID builds (`.developerID`):** when the running Fantasma binary satisfies `FantasmaIPC.developerIDRequirementString`, the peer must satisfy the exact same requirement via `SecCodeCheckValidity` with **no downgrade path**:
     ```text
     anchor apple generic and identifier "com.andrewbierman.fantasma" and certificate leaf[subject.OU] = "666HGMV2LU" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists
     ```
   - **Ad-hoc local / CI / `xctest` builds (`.sameCodeDirectoryHash`):** the peer must pass `SecCodeCheckValidity` and match the current process's exact Code Directory hash (`kSecCodeInfoUnique` / `cdhash`), preventing unrelated same-UID processes from invoking Fantasma's IPC even in development builds.
   - **Unverifiable self-signature (`.denyAll`):** fails closed and rejects all peers.

### Resource & framing protections

- Sockets are configured with `FD_CLOEXEC` and `SO_NOSIGPIPE`.
- Concurrency is capped at `maxConcurrentConnections = 8` via a non-blocking `DispatchSemaphore`.
- Message lengths are bounded to `maxRequestBytes = 16_384` (16 KiB) and `maxResponseBytes = 8_192` (8 KiB).
- `FantasmaIPC.readLine` and `writeAll` enforce a whole-message monotonic `DispatchTime` deadline (`ioTimeoutSeconds = 2` server-side, `10 s` client-side) so a slow-loris peer trickling bytes cannot hold a worker open.
- Every decoded `IPCRequest` passes `validated()`, enforcing `protocolVersion == 1` and rejecting extraneous or blank fields per action.

---

## In-app updater supply-chain verification

In-app updates span [`Sources/Fantasma/UpdateChecker.swift`](../Sources/Fantasma/UpdateChecker.swift) and [`Sources/Fantasma/UpdateInstaller.swift`](../Sources/Fantasma/UpdateInstaller.swift). Every check runs before the existing `Fantasma.app` is touched.

```mermaid
flowchart TB
    A["UpdateChecker.check (HTTPS api.github.com/repos/andrew-bierman/fantasma/releases/latest)"] --> B["Require strict semver latest > current + exact arm64 URL + 64-hex sha256 digest"]
    B --> C["UpdateInstaller.validateArchiveURL (https://github.com/andrew-bierman/fantasma/releases/download/vX.Y.Z/Fantasma-X.Y.Z-arm64.zip)"]
    C --> D["Ephemeral URLSession download + 64 KiB streaming CryptoKit SHA-256 check"]
    D --> E["Pre-extraction binary ZIP validation (EOCD, CD, local headers, sizes, paths, types)"]
    E --> F["ditto -x -k into 0700 .fantasma-update-UUID staging dir beside Fantasma.app"]
    F --> G["validateAppBundle (no symlinks) + CFBundleShortVersionString == release.version"]
    G --> H["codesign --verify --deep --strict -R (Team 666HGMV2LU Developer ID)"]
    H --> I["syspolicy_check distribution (fallback: spctl --assess --type execute)"]
    I --> J["candidate/Contents/MacOS/Fantasma +verify-bundle"]
    J --> K["unmarkStaging + atomic renamex_np(RENAME_SWAP) + handOffToUpdate + launch new instance"]
    K -->|"launch failure"| L["renamex_np rollback swap + resumeAfterFailedUpdate"]
```

### Verification stages

1. **Release metadata & anti-downgrade (`UpdateChecker`):**
   - Requests `https://api.github.com/repos/andrew-bierman/fantasma/releases/latest` with `.reloadIgnoringLocalCacheData` and an `8 s` timeout.
   - Parses strictly 3-component unsigned integer `FantasmaVersion` (`major.minor.patch`) and requires `latest > current`.
   - Requires the exact asset name `Fantasma-<version>-arm64.zip`, exact `browser_download_url`, and a lowercase 64-hex-character `sha256:` digest in `asset.digest`.
2. **Download pinning (`UpdateInstaller.validateArchiveURL`, `downloadArchive`):**
   - Re-validates `https` scheme, host `github.com`, nil port/user/password/query/fragment, and exact `percentEncodedPath`.
   - Downloads via `URLSessionConfiguration.ephemeral` (no disk cache, `60 s` request timeout, `300 s` resource timeout) and requires HTTP `200`.
3. **Streaming SHA-256 (`sha256Hex`):**
   - Streams the archive in `65_536`-byte chunks inside `autoreleasepool` through `CryptoKit.SHA256` and requires an exact hex match with `release.sha256` before any ZIP parsing or extraction.
4. **Pre-extraction ZIP parser (`validateArchiveEntries`, `validateLocalEntries`, `validateExtraFields`):**
   - Parses the EOCD, Central Directory, and every Local File Header *before* invoking `/usr/bin/ditto`:
     - **Format restrictions:** rejects ZIP64 archives/entries (`0xFFFF` / `0xFFFF_FFFF`, extra field `0x0001`), multi-disk archives, encrypted entries (`generalPurposeFlag & 0x0001 != 0`), and Info-ZIP path/Unix extra fields (`0x7075`, `0x756e`).
     - **Zip-bomb bounds:** caps `maxEntries = 10_000`, `maxCentralDirectoryBytes = 64 MiB`, and overflow-checked `maxUncompressedBytes = 512 MiB`.
     - **Path-traversal & collision guards:** rejects NUL bytes, non-UTF-8 names, `\`, leading `/`, `..` components, anything outside `Fantasma-<version>/` (or `__MACOSX/Fantasma-<version>/`), and case-insensitive duplicate paths (preventing shadowing on case-insensitive APFS volumes).
     - **Special-file guard:** for Unix/macOS `hostOS` (`3` or `19`), permits only unspecified (`0`), regular files (`0o100000`), and directories (`0o040000`)—rejecting symlinks, FIFOs, and device nodes inside the archive.
     - **Local-header consistency (`validateLocalEntries`):** because `ditto` extracts by scanning local headers rather than the central directory, Fantasma verifies that sorted local entries cover every byte from offset `0` to `centralDirectoryOffset`, match central-directory flags/method/name/sizes, contain no disallowed extra fields, and have valid 12- or 16-byte data descriptors when bit `3` (`0x0008`) is set.
5. **Staging isolation & crash recovery (`markStaging`, `unmarkStaging`, `sweepAbandonedStaging`):**
   - Creates `<appParent>/.fantasma-update-<UUID>` with mode `0700` on the same filesystem as `Fantasma.app`.
   - Places an exclusively locked `.staging` marker (`O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC | O_EXLOCK | O_NONBLOCK`, `0600`, atomically renamed from `.staging-pending`). On future updates, `sweepAbandonedStaging` removes only staging directories whose `.staging` marker can be exclusively locked and still has `st_nlink > 0`—never touching active installs or post-swap rollback backups (whose `.staging` marker was unlinked prior to swapping).
6. **Post-extraction signature, notarization & runtime verification:**
   - Extracts with `/usr/bin/ditto -x -k` under a `60 s` subprocess timeout (`UpdateInstaller.run`, escalating `SIGTERM` → `0.5 s` → `SIGKILL`).
   - `validateBundleDirectory` and `validateAppBundle` verify via `.isSymbolicLinkKey` / `.isDirectoryKey` / `.isRegularFileKey` that neither the parent folder, `Fantasma.app`, `Contents`, nor `Contents/Info.plist` is a symlink.
   - Confirms `CFBundleShortVersionString == release.version.description`.
   - Runs `/usr/bin/codesign --verify --deep --strict -R '=anchor apple generic and identifier "com.andrewbierman.fantasma" and certificate leaf[subject.OU] = "666HGMV2LU" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' <candidate>`.
   - Runs `/usr/bin/syspolicy_check distribution <candidate>` (falling back to `/usr/sbin/spctl --assess --type execute <candidate>` when `syspolicy_check` is absent).
   - Runs `<candidate>/Contents/MacOS/Fantasma +verify-bundle` to prove the packaged `libghostty` resource bundles initialize from inside the verified app.
7. **Atomic `renamex_np` swap and rollback (`performInstall`, `swap`):**
   - Unlinks `.staging`, re-validates both the installed and staged bundles, and swaps them atomically via `renamex_np(installed.path, staged.path, UInt32(RENAME_SWAP))`.
   - Calls `AppDelegate.handOffToUpdate()` (releasing `ipc.sock` and the global hotkey) and launches the new bundle with `NSWorkspace.OpenConfiguration.createsNewApplicationInstance = true`, confirming the launched PID differs from `getpid()` and is not terminated.
   - On launch failure, swaps back via `renamex_np` (retaining the backup folder and reporting its path if the rollback swap fails) and invokes `AppDelegate.resumeAfterFailedUpdate()`.

---

## `install.sh` and release pipeline verification

### Shell installer ([`install.sh`](../install.sh))

`install.sh` mirrors the in-app updater's verification chain for fresh installations:

- **Platform & TLS transport:** requires `Darwin` + `arm64`; runs every `curl` call with `-fsSL --proto '=https' --tlsv1.2 --connect-timeout 15 --retry 3` (`--max-time 30` for metadata, `300` for downloads). If `GITHUB_TOKEN` or `GH_TOKEN` is set, rejects CR/LF/`"`/`\` characters and writes the `Authorization` header to a `umask 077` config file (`-K`) rather than exposing the token on the command line.
- **Metadata & URL pinning:** validates `tag_name` against `^v[0-9]+\.[0-9]+\.[0-9]+$`, resolves both `Fantasma-<version>-arm64.zip` and `Fantasma-<version>-arm64.zip.sha256`, and asserts both `browser_download_url` values equal `https://github.com/andrew-bierman/fantasma/releases/download/<tag>/<name>`.
- **Checksum verification:** parses the `.sha256` sidecar (requiring a 64-hex digest and matching filename, stripping optional `*` or `./`), computes SHA-256 via `shasum -a 256` (fallback `sha256sum`), and aborts on mismatch.
- **Extraction & symlink checks:** extracts with `ditto -x -k` (fallback `unzip -q`) and rejects any symlink at the extracted `.app`, its parent directory, `Contents`, or `Contents/Info.plist`.
- **Signature, Gatekeeper & version checks:** executes the exact same `codesign --verify --deep --strict -R` Developer ID requirement (`com.andrewbierman.fantasma`, team `666HGMV2LU`, Developer ID leaf OID `1.2.840.113635.100.6.1.13`), runs `syspolicy_check distribution` (fallback `spctl --assess --type execute`), and confirms `CFBundleShortVersionString == $VERSION`.
- **Staged replacement with rollback:** stages `Fantasma.app` in `$DEST/.fantasma-install.XXXXXXXX` and the `~/.local/bin/fantasma` symlink in `~/.local/bin/.fantasma-install.XXXXXXXX` on their destination filesystems, atomically replaces the CLI symlink with Python's `os.replace`, and guards the transition with an uninterruptible `EXIT` trap (`trap '' HUP INT TERM`) that restores `previous.app` if interrupted before the CLI link commits.

### Release workflow ([`.github/workflows/release.yml`](../.github/workflows/release.yml) & [`scripts/notarize.sh`](../scripts/notarize.sh))

- Runs only on `refs/heads/main` in the protected `macos-notarization` GitHub environment with SHA-pinned GitHub Actions (`actions/checkout`, `actions/upload-artifact`, `actions/download-artifact`) and `persist-credentials: false`.
- Verifies that the release tag matches `vX.Y.Z`, descends from `main` with at most a `VERSION`-only child commit, does not already exist, and is never older than the latest published release.
- Imports the Developer ID `.p12` and App Store Connect `.p8` into an ephemeral `umask 077` keychain (`$RUNNER_TEMP/fantasma-signing.keychain-db`) with a random 32-byte password, deletes the keychain and credential files in both a shell `EXIT` trap and an `if: always()` cleanup step, signs with Hardened Runtime and secure timestamp (`codesign --force --options runtime --sign "$IDENTITY" --timestamp`), notarizes with `xcrun notarytool`, staples with `xcrun stapler`, and re-verifies the extracted ZIP (`codesign -R`, `syspolicy_check distribution`, `xcrun stapler validate`, `Info.plist` version, and `+verify-bundle`).
- After publishing to GitHub Releases, downloads the published assets back, checks `shasum -a 256 -c`, and verifies that the GitHub API `asset.digest` equals `sha256:<sidecar>`.

---

## Symlink-safe atomic config, state, and log writes

### Configuration (`Sources/Fantasma/FantasmaConfig.swift`)

- **Symlink-preserving atomic writes:** both `FantasmaConfigLoader.ensureDefaultFile` and `FantasmaConfigLoader.saveSettings` resolve the final write destination through `resolveSymlinkTarget(atPath:maxHops: 40)` before writing with `options: .atomic` (or `atomically: true`). Relative symlinks resolve against each link's parent directory, dangling symlinks resolve to their intended target, and cyclic symlink chains terminate with POSIX `ELOOP` after 40 hops. This preserves dotfiles symlinks (for example `~/.config/fantasma/fantasma.conf -> ~/dotfiles/fantasma.conf`) rather than overwriting the symlink with a regular file.
- **Directive-injection prevention:** `sanitizeSettingValue(_:)` splits on newlines and joins with single spaces so values entered in Settings cannot inject extra `key = value` directives (such as `command = ...`) into `fantasma.conf`. `saveSettings` additionally drops keys containing newlines, `#`, `=`, or whitespace.

### Frame state (`Sources/Fantasma/FloatFrameState.swift`)

- `FloatFrameState.store(path:)` writes `~/Library/Application Support/Fantasma/state.toml` atomically (`write(toFile:atomically:true, encoding: .utf8)`) inside the user-owned `0700` `~/Library/Application Support/Fantasma` directory created and hardened by `FantasmaIPC.prepareSocketDirectory`.
- `FloatFrameState.parse(_:)` ignores malformed or non-integer lines, and `FloatFrameState.merged` clamps all state-derived values into the current display's `visibleFrame` and `[minimumSize, visibleFrame.size]`, preventing corrupted state files from placing the float off-screen or crashing launch.

### Debug log (`Sources/Fantasma/DebugLog.swift`)

- `fantasmaLog` creates `~/Library/Logs` with `0700` if absent, opens `~/Library/Logs/fantasma.log` directly with `Darwin.open(..., O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)`, checks `fstat` for `S_IFREG` (silently refusing symlinks, FIFOs, or special files), tightens permissions to `0600` via `fchmod`, strips `\r` and `\n` to prevent log-line forgery, and truncates with `ftruncate(fd, 0)` once size exceeds `1_000_000` bytes.

---

## Terminal surface defenses

- **Clipboard exfiltration protection (`TerminalSurface.swift`):** configures `libghostty` with `clipboard-read = deny` and `clipboard-write = allow`, blocking remote programs from reading the macOS clipboard via OSC 52.
- **URL opener allowlist (`TerminalSurface.openableURL(from:)`):** permits only `http`, `https`, and `mailto` URLs (explicitly excluding `file:` and arbitrary macOS LaunchServices custom schemes). Rejects ASCII control characters (`<= 0x20`, `0x7F`, whitespace/control scalars), requires a non-empty host for `http`/`https`, and requires a well-formed `local@domain` path (no host, no `/`) for `mailto:`. Hover cursor changes (`shouldShowLinkCursor`) apply the same gate and respect `link_url = false`.
- **OSC 7 working-directory filtering (`LastWorkingDirectory.record` & `spawnDirectory`):** drops any OSC 7 report that does not start with `/`, contains NUL (`\0`), or normalizes to `/` (`/`, `//`, `/.`, `/..`, `/a/..`). Before spawning a shell, `spawnDirectory()` verifies on disk that the directory still exists, is a directory, and is searchable (`Darwin.access(candidate, X_OK) == 0`).
- **Shell quoting (`TerminalSurface.surfaceCommand`):** wraps both the user's login shell path and any custom command in `shellSingleQuote` (`'` escaped as `'\''`) before passing them to `/bin/sh -c`.

---

## Vulnerability reporting

If you discover a security vulnerability in Fantasma, **do not open a public GitHub issue**. Report it privately through GitHub Security Advisories:

- **Advisory portal:** [https://github.com/andrew-bierman/fantasma/security/advisories](https://github.com/andrew-bierman/fantasma/security/advisories)

Please include:

1. Affected Fantasma version (`fantasma +version` or commit SHA) and installation source (GitHub ZIP, Homebrew cask, `install.sh`, or source build).
2. macOS version and hardware architecture (`sw_vers` and `uname -m`).
3. Minimal reproduction steps, proof-of-concept payload, or relevant log excerpts.
4. Your assessment of impact and any suggested remediation.

Confirmed vulnerabilities are fixed on a branch, released as a new signed and notarized version, and credited in the advisory upon coordination with the reporter.
