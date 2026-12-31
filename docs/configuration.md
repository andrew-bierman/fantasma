# Configuration

Fantasma reads `~/.config/fantasma/fantasma.conf` at launch (`key = value`
lines, `#` comments). Quoted values (for example `theme = "Catppuccin Mocha"`)
are supported. Unknown or invalid keys fall back to defaults and emit
diagnostics on `fantasma +show-config`.

Open **Settings…** from the menu-bar ghost, press **⌘,**, or run
`fantasma +settings` while Fantasma is running. **Save** writes the settings
you changed to `fantasma.conf` and applies the changes that support live
reload. **Appearance** has a searchable theme list with each theme's colors, an
optional separate theme for light and dark, the font, and the padding.
**Terminal** has copy on select, links, and shell integration, and **Tiled
windows** has the title bar. Theme changes apply live to open terminals; a new
font, padding, or terminal setting applies to terminals opened later, the title
bar applies to tiled windows opened later, and floater size and placement
changes apply on relaunch. **Show Config in Finder** reveals the file for manual
editing.

Fantasma also imports recognized keys from your existing Ghostty config
(`~/.config/ghostty/config`): `theme` (single name or `light:...,dark:...`
pair), `font-size` (fractional sizes round to whole points), `window-padding-x`,
`window-padding-y` (`window-padding-x` wins when valid, including `a,b` pair
syntax), `copy-on-select`, `font-family` (first/primary line wins), `command`
(strips `direct:` / `shell:` prefixes), and `shell-integration = none`. Unknown
Ghostty directives are ignored, and `fantasma.conf` values win. Dash-case
aliases (such as `font-size`) normalize to canonical `snake_case`, and explicit
empty assignments (`key =` or `key = ""`) clear inherited values for `hotkey`,
`command`, `font_family`, `theme_light`, and `theme_dark`.

Changes apply on relaunch, or run `fantasma +reload-config` (which exits `1`
with an error on `stderr` if `fantasma.conf` is unreadable or the hotkey is
rejected; Settings stays open and shows the same error). The float's last
position and size persist to `~/Library/Application Support/Fantasma/state.toml`;
explicit `float_*` config values always win over it.

## Keys

| Key | Default | Meaning |
|-----|---------|---------|
| `theme` | `Dracula` | Theme name, as printed by `fantasma +list-themes`. Case and extra spaces don't matter. An unknown name shows Dracula, and `+show-config` suggests close names |
| `theme_light` / `theme_dark` | *(unset)* | Per-appearance theme names; unset sides fall back to `theme`. Follows system appearance live |
| `font_size` | `13` | Terminal font size (integer ≥ 1) |
| `font_family` | *(engine default)* | Monospace family name |
| `padding` | `8` | Window padding in points (integer ≥ 0) |
| `clear_on_open` | `true` | `true`: hiding an idle float ends its shell, so the next one starts clean; `false`: the shell survives hide/show. The command you are running is never stopped: the float keeps it until it is done and you have seen the result. Background jobs (`&` or `Ctrl+Z`) end with the shell. A float with a custom `command` always follows this setting |
| `copy_on_select` | `true` | Copy selections to the clipboard as you make them |
| `link_url` | `true` | Open clicked links (allowlisted schemes only: `http`, `https`, `mailto`) |
| `hotkey` | *(off)* | Global summon hotkey, e.g. `cmd+grave`: any of `cmd` (or `super`), `ctrl`, `alt`, `shift`, joined to one key with `+`. Keys: `a`–`z`, `0`–`9`, `f1`–`f20`, `grave` (`backtick`, `backquote`), `escape` (`esc`), `tab`, `space`, `return` (`enter`), `backspace`, `forwarddelete`, `up`, `down`, `left`, `right`, `home`, `end`, `pageup`, `pagedown`, `minus`, `equal`, `comma`, `period`, `slash`, `backslash`, `semicolon`, `quote`, `leftbracket`, `rightbracket`. Only `f1`–`f20` work without a modifier, e.g. `f12`. Names mean US-layout key positions. Re-registers live on `+reload-config` |
| `remember_frame` | `true` | When `false`, the float ignores `state.toml` and always places from config/defaults |
| `float_width` / `float_height` | `560` / `360` | Default float size in points (clamped to the screen; minimum size `320×180` for both config and interactive resize) |
| `float_x` / `float_y` | *(centered, 110pt from top)* | Default float position in points from the screen's top-left |
| `normal_title_bar` | `true` | `false` hides tiled windows' title bar |
| `menu_bar_icon` | `true` | `false` hides the Fantasma menu bar icon; applies live on `+reload-config` |
| `shell_integration` | `true` | Starts zsh with directory and prompt reporting: new terminals open where you last were, idle windows show their folder, and ⌘↑ / ⌘↓ jump between prompts. Your own zsh files run as usual. Has no effect with a custom `command` or another shell |
| `notify_after` | `10` | Seconds a command must run before Fantasma tells you it ended while its terminal was not focused. `0` turns this off. Needs `shell_integration`; macOS asks for permission at the first notice, and the bell is used if you decline. Click the notice to return to that terminal |
| `command` | *(login shell)* | Custom command to run instead of the default login shell (e.g. `rex-attach --session fantasma`) |

## CLI actions

The `fantasma` binary routes `+action` and top-level flags synchronously. Live
actions talk to the running instance over a peer-authenticated per-user Unix
domain socket (`~/Library/Application Support/Fantasma/ipc.sock`) and exit `1`
if Fantasma is not running, peer authentication fails, or the server rejects
the request. Unknown options or invalid flag values exit `2`.

| Action / Flag | Meaning |
| --- | --- |
| `+toggle-float` | Summon or dismiss the floating terminal (accepts one-shot frame flags below) |
| `+toggle-pin` | Keep the float visible when focus is lost, or stop doing so, in the running instance |
| `+new-window` / `--new-window` | Open a new tiled window (accepts `--command` / `-e`) |
| `+tile-float` | Move the float's live session into a normal tiled window (same shell, scrollback, cwd, zoom); exits `1` with a message when there is no float session |
| `+float-window` | Move the focused tiled window's session back into the float (same shell); exits `1` when no tiled window is focused or the float is busy running a command |
| `+settings` | Open the Settings window in the running instance |
| `+reload-config` | Reload `fantasma.conf` in the running instance |
| `+show-config` | Print resolved configuration (`stdout`) and diagnostics (`stderr`); exits `1` if `fantasma.conf` is unreadable |
| `+list-themes` | Print all bundled Ghostty theme names |
| `+verify-bundle` | Verify packaged Ghostty resources inside `Fantasma.app` (resolves CLI symlinks) |
| `+version` / `--version` / `-v` | Print `fantasma <version>` from the app bundle (`dev` outside a `.app`) |
| `+help` / `--help` / `-h` | Print CLI usage |
| `--pin` | Keep the floating terminal visible when focus is lost (initial launch only; use `+toggle-pin` afterwards) |

Launching `fantasma` from a shell while another instance is already running
forwards to the running app over IPC and exits (opening a tiled window when
`--command` / `-e` is given, or toggling the float otherwise).

## CLI overrides

- **Custom command (`--command` / `-e`):** Pass `--command <cmd>`,
  `--command=<cmd>`, or `-e <cmd>` when launching Fantasma or with
  `fantasma +new-window` to override the configured `command` (or default login
  shell) for that launch or tiled window.
- **One-shot float geometry (`+toggle-float`):** Pass `--width <n>`,
  `--height <n>`, `--x <n>`, and/or `--y <n>` (or `--key=<n>`) with
  `fantasma +toggle-float` to override the next float summon's size or position
  in points without overwriting `state.toml` (for example,
  `fantasma +toggle-float --width 500 --height 320 --x 100 --y 80`). Interactive
  resizing enforces a minimum float size of `320×180` points.

## Shell integration in bash

Fantasma sets up zsh by itself. With bash as your login shell, load the
engine's script from the end of `~/.bash_profile`:

```bash
if [ -n "$GHOSTTY_RESOURCES_DIR" ]; then
  source "$GHOSTTY_RESOURCES_DIR/shell-integration/bash/ghostty.bash"
fi
```

## Known engine limits

Engine-limited in the current `libghostty-spm` pin (`1.6.20261003`): numbered
link hints (no API to enumerate on-screen links).
