# .wezterm.lua

Personal [WezTerm](https://wezterm.org) configuration.

Windows 11 + WSL. Nightly `20261129-230159`. Not a general-purpose starter config —
it is tuned to one machine and one keyboard layout (en-GB).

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

```powershell
git clone https://github.com/ZioTino/.wezterm.lua.git "$HOME\.config\wezterm"
```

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
| `CTRL+ALT+SHIFT+'` | split vertically (new pane below) |
| `CTRL+ALT+SHIFT+5` | split horizontally (new pane to the right) |
| `CTRL+ALT+SHIFT+W` | close current pane |
| `CTRL+SHIFT+←/→/↑/↓` | move between panes (default) |
| `CTRL+SHIFT+Z` | zoom pane (default) |

## Fonts

Needs [CaskaydiaCove Nerd Font](https://github.com/ryanoasis/nerd-fonts). Without
it WezTerm falls back silently and the tab bar glyphs break.

## Wallpaper

`window_background_image` points at
`$HOME\Documents\Tino\CORSAIR_2022_Wallpaper_01_dark.jpg`. It is only set if the
file exists, so a clone on another machine starts without a broken background.

## Debugging the post-suspend freeze

Known symptom: after a Modern Standby (sleep/lock) cycle the window stays
visible but never draws again. `tools/` has three scripts for it.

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
