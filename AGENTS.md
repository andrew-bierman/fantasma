# AGENTS.md — Fantasma Agent Conventions

Compound learnings and repository rules for coding agents working in `fantasma`.

## 1. Clean Worktrees & Branching

- Always branch PRs from `origin/main` inside a clean, isolated git worktree (for example under `worktrees/<id>` or `~/.cache/fantasma/worktrees/<topic>` — never `/tmp`, which is tmpfs RAM).
- Never edit, commit, or push from a dirty local rig checkout, and never include local rig state (`.beads/`, `.gc/`, `plans/`, or local-only modifications) in a PR.

## 2. Version Bump Rules (`.github/workflows/version-bump.yml`)

- Any PR modifying `Sources/`, `scripts/`, `Tests/`, or `Package.swift` **must** bump `VERSION` (at least a patch bump), or the `enforce-bump` workflow will fail.
- Docs-only PRs (such as `docs/` or `AGENTS.md`) are exempt from bumping `VERSION`.

## 3. CI & Local Verification

- `.github/workflows/ci.yml` runs on `macos-latest` (`test-release-install.py`, `swift build`, `swift test`, `scripts/build-app.sh`). Keep CI to one short job because macOS runners bill at 10x minutes.
- GUI and Accessibility-dependent checks (`scripts/smoke.sh`, global hotkey toggle, floater drag, settings persistence) are not run in CI and must be verified locally on macOS when touched.

## 4. Beads Backlog Hygiene

- Before filing new `gasgrid-auto` beads, inspect the open backlog first so you do not create duplicates:
  ```bash
  gc bd list --label gasgrid-auto --status open --json
  ```
- Existing go-live slice beads include `ft-6bb`, `ft-ggg`, `ft-pjfn`, `ft-texu`, `ft-f1vd`, and `ft-nipo`.

## 5. Commits & PR Handoff

- Start commit subjects with a descriptive Gitmoji (e.g., `📝 Add go-live roadmap and agent learnings`).
- Verify `ci` (`build-test`) and `version-bump` (`enforce-bump`) checks are green on the PR. Do not self-merge unless explicitly authorized; hand off merge to `run-operator` or the designated merge owner.
