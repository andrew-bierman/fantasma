<p align="center"><img src="Assets/icon-source.png" width="128" alt="Fantasma icon"></p>

# Fantasma

A macOS terminal with two modes. The **float** is a small, chrome-less
overlay: summon it, type, click away and it's gone. **Tiled windows** are
normal windows your tiling manager handles like any other app. Built on
[libghostty](https://github.com/Lakr233/libghostty-spm), Ghostty's terminal
engine.

<!-- TODO(#60): replace with docs/screenshots/float.png once captured on macOS -->
<p align="center"><img src="docs/screenshots/tiled.png" width="640" alt="Fantasma terminal window"></p>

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
- `fantasma +new-window` opens a tiled window.
- ⌘F find · ⌘= / ⌘- / ⌘0 zoom · ⌘, settings.
- The menu-bar ghost opens Settings, toggles the float and checks for updates.

## Configure

Settings (⌘,) writes `~/.config/fantasma/fantasma.conf`. Fantasma also reads theme, font and padding from your Ghostty config. Common keys:

```
theme = Dracula
font_size = 13
hotkey = cmd+grave
clear_on_open = true
```

All keys: [docs/configuration.md](docs/configuration.md).

yabai — keep the float out of tiling:

```bash
yabai -m rule --add app="^Fantasma$" title="^fantasma-float$" manage=off
```

## Develop

```bash
swift build -c release && swift test
```

Releasing and signing: [docs/RELEASING.md](docs/RELEASING.md).

## License

GPL-3.0. The embedded libghostty engine is MIT.
