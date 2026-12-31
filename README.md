<p align="center"><img src="Assets/icon-source.png" width="128" alt="Fantasma icon"></p>

# Fantasma

A macOS terminal with two modes. The **float** is a small, chrome-less
overlay: summon it, type, click away and it's gone. **Tiled windows** are
normal windows your tiling manager handles like any other app. Built on
[libghostty](https://github.com/Lakr233/libghostty-spm), Ghostty's terminal
engine.

<p align="center"><img src="docs/screenshots/float.png" width="560" alt="Fantasma floating terminal"></p>

## Install

Apple silicon, macOS 14+.

- **Download:** the signed, notarized ZIP from [Releases](https://github.com/andrew-bierman/fantasma/releases/latest). Move Fantasma.app to Applications.
- **Homebrew:**
  ```bash
  brew install --cask andrew-bierman/tap/fantasma
  ```
- **From source:** `git clone https://github.com/andrew-bierman/fantasma && cd fantasma && scripts/install.sh` (Xcode 26 toolchain; first build downloads ~161 MB GhosttyKit).

## Use

- `fantasma +toggle-float` or your `hotkey` summons the float. Click away, ⌘W or summon again to hide it. It remembers size and position.
- ⇧⌘P, **Keep Float Visible** in the Window or menu-bar menu, or `fantasma +toggle-pin` keeps the float up when you click away. Do it again to undo.
- `fantasma +new-window` or ⌘N opens a tiled window.
- Right-click (or Ctrl-click) in a terminal opens Copy / Paste and **Tile Float**; ⌘⇧T does the same. Tile Float moves the float's live session — same shell, scrollback, cwd and zoom — into a normal tiled window, and ⌘⇧T again (or **Float Window**) moves a focused tiled window back into the float. `fantasma +tile-float` / `+float-window` do it from the CLI. A program that captured the mouse keeps right-clicks; ⇧+right-click always opens the menu.
- ⌘F find · ⌘= / ⌘- / ⌘0 zoom · ⌘K clear · ⌘↑ / ⌘↓ previous and next prompt (also in the **View** and **Shell** menus) · ⌘, settings.
- A command you leave running keeps going when the float hides, and Fantasma tells you when a long one ends.
- The menu-bar ghost opens Settings, toggles the float and checks for updates.

## Configure

Settings (⌘,) lets you search and preview themes, and writes `~/.config/fantasma/fantasma.conf`. Fantasma also imports recognized keys (theme, font, padding, copy-on-select, command, and shell-integration) from your Ghostty config. Common keys:

```
theme = Dracula
font_size = 13
hotkey = cmd+grave
clear_on_open = true
```

All keys and CLI actions (`+show-config`, `+list-themes`, `+reload-config`, `--version`): [docs/configuration.md](docs/configuration.md).

yabai — keep the float out of tiling:

```bash
yabai -m rule --add app="^Fantasma$" title="^fantasma-float$" manage=off
```

## Develop

```bash
swift build -c release && swift test
```

Releasing and signing: [docs/RELEASING.md](docs/RELEASING.md) · Roadmap: [docs/ROADMAP.md](docs/ROADMAP.md).

## License

GPL-3.0. The embedded libghostty engine is MIT.
