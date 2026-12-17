# .wezterm.lua

Personal [WezTerm](https://wezterm.org) configuration.

Two machines:

- Windows 11 + WSL. Nightly `20261129-230159`. Not a general-purpose starter config —
  it is tuned to one machine and one keyboard layout (en-GB).
- Pop!_OS 24.04, COSMIC/Wayland. Nightly `20260802-174340-fa0a1da0`.

`wezterm.lua` is shared; everything Windows-specific (WSL shell, borderless
window workaround, dead-key split bindings) is gated on
`wezterm.target_triple`.

## Layout

| File | Role |
| --- | --- |
| `wezterm.lua` | The actual configuration. This is the file to edit. |
| `~/.wezterm.lua` | Entry point that loads this repo. Lives outside the repo on purpose, see below. |

> **About the name.** The repo is called `.wezterm.lua`, which is also the name
> of a file WezTerm treats as a config. That looks like the two are the same
> thing; they are not. The repo is checked out into `~/.config/wezterm/` and the
> real entry point is a small `~/.wezterm.lua` stub. See
> [Why the loader stub](#why-the-loader-stub).

## Install

### Windows

```powershell
git clone https://github.com/ZioTino/.wezterm.lua.git "$HOME\.config\wezterm"
```

### Linux (no root)

Not packaged for Ubuntu 24.04, and the AppImage is enough on its own:

```bash
# nightly AppImage, extracted so startup does not depend on FUSE
git clone https://github.com/ZioTino/.wezterm.lua.git "$HOME/.config/wezterm"
mkdir -p "$HOME/.local/share/wezterm" "$HOME/.local/bin"
cd /tmp && curl -fLO \
  https://github.com/wezterm/wezterm/releases/download/nightly/WezTerm-nightly-Ubuntu24.04.AppImage
curl -fLO \
  https://github.com/wezterm/wezterm/releases/download/nightly/WezTerm-nightly-Ubuntu24.04.AppImage.sha256
sha256sum -c WezTerm-nightly-Ubuntu24.04.AppImage.sha256
chmod +x WezTerm-nightly-Ubuntu24.04.AppImage
./WezTerm-nightly-Ubuntu24.04.AppImage --appimage-extract
mv squashfs-root "$HOME/.local/share/wezterm/app"
```

`$HOME/.local/bin/wezterm` then has to be a wrapper, not a symlink: the AppImage
bundle ships its own shared libraries, so `LD_LIBRARY_PATH` must point at
`app/usr/lib`.

```bash
#!/usr/bin/env bash
set -euo pipefail
appdir="${HOME}/.local/share/wezterm/app"
export LD_LIBRARY_PATH="${appdir}/usr/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
exec "${appdir}/usr/bin/wezterm" "$@"
```

`$HOME/.local/share/applications/wezterm.desktop` (icon from
`app/org.wezfurlong.wezterm.png`) makes it show up in the launcher with
`Exec=/home/<user>/.local/bin/wezterm start --cwd .`.

This repo uses SHA-256 object hashes instead of the usual SHA-1. Git handles
that transparently, but note that `git push` fails with

```
fatal: the receiving end does not support this repository's hash algorithm
```

if you push *to* it from a SHA-1 repo. The two formats cannot interoperate; the
remote advertises `object-format=sha256`. To re-create the repo elsewhere:

```powershell
git init --object-format=sha256
```

Then create `$HOME\.wezterm.lua`:

```lua
local wezterm = require 'wezterm'

local config_file = wezterm.home_dir .. '/.config/wezterm/wezterm.lua'
local chunk, err = loadfile(config_file)

if not chunk then
  wezterm.log_error('cannot load ' .. config_file .. ': ' .. tostring(err))
  return wezterm.config_builder()
end

return chunk()
```

WezTerm watches the file it loaded and reloads on change, so editing `wezterm.lua`
in this repo takes effect immediately. `CTRL+SHIFT+R` forces a reload.

## Why the loader stub

WezTerm resolves its config in this order
([docs](https://wezterm.org/config/files.html)):

1. `--config-file`
2. `$WEZTERM_CONFIG_FILE`
3. `wezterm.lua` next to `wezterm.exe` (portable mode)
4. `$XDG_CONFIG_HOME/wezterm/wezterm.lua`
5. `$HOME/.config/wezterm/wezterm.lua`
6. `$HOME/.wezterm.lua`

The first one that exists wins, and its path is exported as `WEZTERM_CONFIG_FILE`.
A running GUI and every later `wezterm start` compare that value before deciding
whether the new process can hand work to the existing one — if the paths differ,
`wezterm start` forks a whole new GUI instead of opening a tab in the running one.

So the *path* has to stay stable regardless of where the repo lives. Keeping
`$HOME/.wezterm.lua` as a two-line loader means the repo can be moved, re-cloned,
or is absent entirely without changing the config path.

### Don't point a config path at the repo directory

Because the repo is named `.wezterm.lua`, it is tempting to either

- clone it straight to `$HOME/.wezterm.lua`, or
- clone it to `$HOME/.config/wezterm/wezterm.lua`.

Both break, quietly. A **directory** sitting at a config path is not an error:
WezTerm's loader only distinguishes `NotFound` from other errors, and an
`--config-file` that is a directory is simply skipped. Verified on
`20261129`: config fell back to the built-in defaults with no message on stderr
and no log line, so the symptom is "my whole config stopped working".

The same reasoning rules out replacing the stub with a symlink to the repo's
`wezterm.lua`: creating symlinks needs Developer Mode or elevation on Windows,
and this machine has neither — WezTerm itself fails with `os error 1314` trying
to create its own agent symlink.

## Bindings

`CTRL+ALT+SHIFT` behaves as `ALTGR+SHIFT` on Windows.

| Binding | Action |
| --- | --- |
| `CTRL+ALT+SHIFT+'` (Windows) | split vertically (new pane below) |
| `CTRL+ALT+SHIFT+5` (Windows) | split horizontally (new pane to the right) |
| `CTRL+ALT+SHIFT+V` (Linux) | split vertically (new pane below) |
| `CTRL+ALT+SHIFT+H` (Linux) | split horizontally (new pane to the right) |
| `CTRL+ALT+SHIFT+W` | close current pane |
| `CTRL+SHIFT+←/→/↑/↓` | move between panes (default) |
| `CTRL+SHIFT+Z` | zoom pane (default) |

Linux uses letters because `CTRL+ALT+SHIFT` there is `ALTGR+SHIFT` only when
RALT is not level3; on the `us`/`alt-intl` layout it is, so the quote key never
arrives as a modified key.

## Fonts

Needs [CaskaydiaCove Nerd Font](https://github.com/ryanoasis/nerd-fonts). Without
it WezTerm falls back silently and the tab bar glyphs break. On Linux it is
picked up by fontconfig, so a drop-in under `~/.local/share/fonts/` is enough
(`fc-list : family | grep Caskaydia` to confirm).

## Wallpaper

`window_background_image` points at
`$HOME/Documents/Tino/CORSAIR_2022_Wallpaper_01_dark.jpg`, falling back to
`$HOME/Pictures/...`. It is only set if the file exists, so a clone on another
machine starts without a broken background.

## Debugging a frozen window

Known symptom: the window stays visible but never draws again. Root cause
found, see [Fullscreen and DPI changes](#fullscreen-and-dpi-changes).
`tools/` has three scripts for capturing and attempting a recovery.

### `start-debug.ps1`

`WEZTERM_LOG` is an environment variable read at process start; it cannot be set
from `wezterm.lua` and cannot be applied to a running instance.

```powershell
powershell -ExecutionPolicy Bypass -File tools\start-debug.ps1
```

Sets `WEZTERM_LOG=wezterm_gui::termwindow=debug,info` and starts a new GUI. The
log lands in `%USERPROFILE%\.local\share\wezterm\wezterm-gui.exe-log-<pid>.txt`
and is created only once something is logged. Without `-Quiet` it records every
`WindowEvent`, which is what distinguishes "the mux stopped delivering content"
from "DWM stopped presenting".

### `capture-freeze.ps1`

Run it while the window is stuck. Records window responsiveness
(`WM_NULL`/`SMTO_ABORTIFHUNG`), the DWM cloaked state, which monitor the window
believes it is on, per-thread CPU, and two noninvasive `cdb` stack samples a few
seconds apart.

### `revive-window.ps1`

Tries `AttachThreadInput` + `SetForegroundWindow`, then a resize, then
`DwmFlush`, verifying each step by hashing `PrintWindow` output.

## Fullscreen and DPI changes

Windows only. `wezterm.lua` skips the whole workaround when
`wezterm.target_triple` is not Windows.

Do not run this config fullscreen. Use the borderless window mode below instead.

Entering `FULL_SCREEN` or `MAXIMIZED` and then hitting a DPI change leaves
WezTerm permanently unable to repaint: the window stays visible, keeps
responding to input, and logs `NeedRepaint` on every invalidation, but draws
nothing. The only way out is to close it.

Cause, confirmed from a debug log of a real occurrence and from the source:

- `TermWindow::set_inner_size` (wezterm-gui/src/termwindow/mod.rs) increments
  `resizes_pending` and expects the window backend to decrement it by
  dispatching `WindowEvent::SetInnerSizeCompleted`.
- On Windows, `WindowOps::set_inner_size` (window/src/os/windows/window.rs) only
  dispatches that event on the `window_state.can_resize()` branch. `FULL_SCREEN`
  and `MAXIMIZED` both fail `can_resize()`, so the event is never sent and the
  counter never returns to zero.
- While `resizes_pending > 0`, `WindowEvent::NeedRepaint` is deflected into
  `is_repaint_pending` and no paint is started. Forever.

The trigger is `scaling_changed` deciding it is a `simple_dpi_change` and asking
`apply_dimensions` to preserve rows/cols at the new DPI. `apply_dimensions`
refuses the size change correctly (it would resize a fullscreen window), but the
bookkeeping is left unbalanced.

In the captured log this looked like 50 consecutive `NeedRepaint` events and 94
paints per second dropping to zero, with `FocusChanged(false)` from WIN+L right
after the DPI change.

Fix proposed in `ZioTino/wezterm`, branch
`fix/windows-set-inner-size-completed`: dispatch the completion event in the
refused branch too, so every request is settled exactly once. macOS, X11 and
Wayland already do this unconditionally.

### Workaround used here

`wezterm.lua` sets `window_decorations = 'NONE'` and sizes the window to
`screen.height - 1`. Fullscreen-looking, but the window rect never equals the
monitor rect, so `get_window_state()` does not report `FULL_SCREEN` and a DPI
change takes the normal resize path.

The one pixel matters: WezTerm classifies the window as fullscreen only when its
rect exactly matches the monitor rect. `1536x959` on a `1536x960` panel is
indistinguishable from fullscreen with no decorations, without the flag.

Set `WEZTERM_FULLSCREEN=1` to get real fullscreen back once a fixed build is
installed.
