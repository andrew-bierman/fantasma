# Fantasma repository guidance

- Enable the repo pre-commit hook before committing so commits cannot land
  directly on `main`:

  ```bash
  git config core.hooksPath hooks
  ```

  `hooks/pre-commit` blocks commits when `main` is checked out; all changes land
  via branch and pull request.
- Never edit a version. `VERSION` reads `0.0.0` on `main`; a merge tags the
  next number. See [Version policy](docs/RELEASING.md#version-policy-and-signing-secrets).
- Use a clean worktree at the version tag being released for release evidence.
  Record the tag, the `main` commit it was made from, and the matching macOS CI
  run. Set `TMPDIR` to an SSD-backed scratch directory (for
  example `~/.cache/fantasma/tmp`) on machines that mount `/tmp` as tmpfs.
- Run local verification commands that match CI:
  - Offline release drift & asset unit tests (Linux or macOS):
    `python3 .github/scripts/check-release-drift.py --self-test`
  - Offline release installer regression (Linux or macOS):
    `python3 .github/scripts/test-release-install.py`
  - Live installer E2E against the latest GitHub release (macOS `arm64`):
    `.github/scripts/test-live-installer.sh`
  - Bundle, codesign, and non-GUI CLI verification (macOS, no Accessibility
    required): `scripts/e2e.sh --bundle-only`
- Run Swift build, `swift test`, and `scripts/build-app.sh` on macOS. On the
  release workflow, dispatch `publish=false` from `main` with the `tag` for a signed,
  notarized ZIP and `.sha256` sidecar. Record the workflow SHA and checksum the
  inner `Fantasma-<version>-arm64.zip` after downloading the Actions artifact.
- For publication, check immediately before dispatch that the tag exists and has
  no GitHub release. Verify the published ZIP and
  `.zip.sha256` sidecar against the artifact from the publishing run (`gh
  release download <tag> --pattern 'Fantasma-*'` and `gh run download
  <publish-run> --name '<artifact>'`). Keep any earlier preflight digest with
  its own run. [Release evidence](docs/RELEASING.md#current-distribution)
- When refreshing the roadmap, check open PRs before committing (`gh pr view`
  for head/review state and `gh pr checks <number> --required` for the merge
  gate) and keep PR state separate from release-candidate CI and device
  receipts. [PR ledger](docs/ROADMAP.md#pr-triage-ledger)
- Run `FANTASMA_APP=/absolute/path/to/Fantasma.app scripts/e2e.sh` (or
  `scripts/smoke.sh`) in a dedicated Mac test session with Accessibility
  permission. Both scripts terminate Fantasma at setup and cleanup.
- Compare the live release asset list (`Fantasma-<version>-arm64.zip` and its
  `.sha256` sidecar — published together since `v0.4.19`) with `install.sh` and
  `homebrew-tap` before filing distribution work.
  [Latest release](https://github.com/andrew-bierman/fantasma/releases/latest) ·
  [Distribution verification](docs/ROADMAP.md#published-distribution-verification)
- Follow the [release guide](docs/RELEASING.md) and track launch gates in
  the [roadmap](docs/ROADMAP.md).
