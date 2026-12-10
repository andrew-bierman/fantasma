# Fantasma repository guidance

- Use a clean worktree at a freshly fetched `origin/main` for release
  evidence. Record its full SHA, the `VERSION` at that SHA, and the
  matching macOS CI run. The install regression runs on Linux as
  `python3 .github/scripts/test-release-install.py`. Set `TMPDIR` to an
  SSD-backed scratch directory on machines that mount `/tmp` as tmpfs.
- The [installer fixture](.github/scripts/test-release-install.py) uses
  synthetic assets and stubs release URL resolution. It can pass while the
  [root installer](install.sh) cannot find a sidecar on the live release.
  Check the live GitHub asset names for the ZIP and its matching
  `.zip.sha256` before reporting installer readiness. Record the tag's
  commit SHA and match the published ZIP's digest to the sidecar and the
  publishing run's inner ZIP.
- Run Swift build and tests and assemble the app bundle on macOS. On the
  release workflow, dispatch `publish=false` from `main` for a signed,
  notarized ZIP. Record the workflow SHA and checksum the inner
  `Fantasma-<version>-arm64.zip` after downloading the Actions artifact.
- For publication, verify the current remote `main` SHA and unused tag
  immediately before dispatch. Repeat candidate verification if `main`
  advances, including after a documentation merge. Verify the release ZIP
  against the artifact from the publishing run.
- For deployment-target checks on Linux, inspect the arm64 slice's
  `LC_BUILD_VERSION`. The published v0.4.14 executable is universal, and
  its bundle plist lacks an `LSMinimumSystemVersion` entry.
- Use `FANTASMA_APP=/absolute/path/to/Fantasma.app scripts/smoke.sh` in a
  dedicated Mac test session with Accessibility permission. The script
  terminates Fantasma at setup and cleanup.
- Follow the [release guide](docs/RELEASING.md) and track launch gates in
  the [roadmap](docs/ROADMAP.md).
