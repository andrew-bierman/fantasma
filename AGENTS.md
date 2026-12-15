# Fantasma repository guidance

- Use a clean worktree at a freshly fetched `origin/main` for release
  evidence. Record its full SHA, the `VERSION` at that SHA, and the
  matching macOS CI run. The install regression runs on Linux as
  `python3 .github/scripts/test-release-install.py`. Set `TMPDIR` to an
  SSD-backed scratch directory on machines that mount `/tmp` as tmpfs.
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
- Compare the live release asset list with the exact installer revision
  before filing distribution work. The v0.4.14 ZIP matches the GitHub
  digest and publishing artifact, while the offline main installer fixture
  supplies a checksum sidecar that v0.4.14 never published. Check whether
  an existing tracker covers the same deliverable and candidate before
  adding a new item. In this case `ft-5zm7z` already covers the ZIP and
  sidecar for a replacement release and depends on preflight `ft-uf78n`.
  [v0.4.14 assets](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.14) ·
  [Installer fixture](.github/scripts/test-release-install.py) ·
  [Distribution tracker](docs/ROADMAP.md#published-distribution-verification)
- Follow the [release guide](docs/RELEASING.md) and track launch gates in
  the [roadmap](docs/ROADMAP.md).
