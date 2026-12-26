# Configuration

Fantasma reads `~/.config/fantasma/fantasma.conf` at launch (`key = value`
lines, `#` comments). Quoted values (for example `theme = "Catppuccin Mocha"`)
are supported. Unknown or invalid keys fall back to defaults and emit
diagnostics on `fantasma +show-config`.

Open **Settings…** from the menu-bar ghost, press **⌘,**, or run
`fantasma +settings` while Fantasma is running. **Save** writes the settings
you changed to `fantasma.conf` and applies the changes that support live
reload. **Appearance** has a searchable theme list with each theme's colors, an
optional separate theme for light and dark, and the font. Floater size and
placement changes apply on relaunch. **Show Config
in Finder** reveals the file for manual editing.

Fantasma also imports recognized keys from your existing Ghostty config
(`~/.config/ghostty/config`): `theme`, `font-size`, `window-padding-x`,
`window-padding-y`, `copy-on-select`, `font-family`, `command`, and
`shell-integration = none`. Unknown
Ghostty directives are ignored, and `fantasma.conf` values win.

Changes apply on relaunch, or run `fantasma +reload-config`. The float's last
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
| `hotkey` | *(off)* | Global summon hotkey, e.g. `cmd+grave` (`cmd`/`ctrl`/`alt`/`shift` + a key). Re-registers live on `+reload-config` |
| `remember_frame` | `true` | When `false`, the float ignores `state.toml` and always places from config/defaults |
| `float_width` / `float_height` | `560` / `360` | Default float size in points (clamped to the screen; minimum size `320×180` for both config and interactive resize) |
| `float_x` / `float_y` | *(centered, 110pt from top)* | Default float position in points from the screen's top-left |
| `normal_title_bar` | `true` | `false` hides tiled windows' title bar |
| `menu_bar_icon` | `true` | `false` hides the Fantasma menu bar icon; applies live on `+reload-config` |
| `shell_integration` | `true` | Starts zsh with directory and prompt reporting: new terminals open where you last were, idle windows show their folder, and ⌘↑ / ⌘↓ jump between prompts. Your own zsh files run as usual. Has no effect with a custom `command` or another shell |
| `notify_after` | `10` | Seconds a command must run before Fantasma tells you it ended while its terminal was not focused. `0` turns this off. Needs `shell_integration`; macOS asks for permission at the first notice, and the bell is used if you decline. Click the notice to return to that terminal |
| `command` | *(login shell)* | Custom command to run instead of the default login shell (e.g. `rex-attach --session fantasma`) |

## CLI overrides

- **Custom command (`--command` / `-e`):** Pass `--command <cmd>`,
  `--command=<cmd>`, or `-e <cmd>` when launching Fantasma or with
  `fantasma +new-window` to override the configured `command` (or default login
  shell) for that launch or tiled window.
- **One-shot float geometry (`+toggle-float`):** Pass `--width <n>`,
  `--height <n>`, `--x <n>`, and/or `--y <n>` with `fantasma +toggle-float` to
  override the next float summon's size or position in points (for example,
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
