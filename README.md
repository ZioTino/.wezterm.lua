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

## The dead-key problem

On an en-GB layout `ALTGR+SHIFT+'` is the dead diaeresis key and `ALTGR+SHIFT+5`
is dead `^`. WezTerm's default split bindings are `CTRL+ALT+SHIFT+'` and
`CTRL+ALT+SHIFT+5` — the same physical keys.

WezTerm's Windows keyboard handling probes the layout for dead keys using
these modifier states (`KeyboardLayoutInfo::probe_dead_keys`):

```rust
Modifiers::NONE, Modifiers::SHIFT, Modifiers::SHIFT | Modifiers::CTRL,
Modifiers::ALT, Modifiers::RIGHT_ALT,   // AltGr
```

`SHIFT | RIGHT_ALT` is missing, so a dead key reachable only through
`ALTGR+SHIFT` is never registered. The key falls through to `ToUnicode()`, which
returns `-1`, the result is discarded, and the log gets:

```
ERROR window::os::windows::window > unexpected dead key expansion:
  modifiers=SHIFT | ALT | CTRL | LEFT_CTRL | LEFT_SHIFT vk=222 res=-1
```

Net effect: the split shortcut silently does nothing.

Binding the *physical* key instead of the character avoids the dead-key path
entirely. `RawKeyEvent` is matched before `ToUnicode()` is consulted, and
`window.rs` returns early when a raw binding handled the key, so the dead-key
logic never runs.

Trade-off: with these two bindings in place you can no longer type `ë`, `â`
etc. via those dead keys. The config has commented-out `V`/`H` alternatives at
the bottom of the `keys` block if you'd rather keep the dead keys.

Upstream: [wezterm#3809](https://github.com/wezterm/wezterm/issues/3809) (open;
fix attempted in [PR #7804](https://github.com/wezterm/wezterm/pull/7804),
closed unmerged). Once a release carries
`Modifiers::SHIFT | Modifiers::RIGHT_ALT` in `shift_states`, the `phys:` prefix
can be dropped and the default character bindings work again.

## Undocking while fullscreen

Symptom: with the window fullscreen, disconnecting the dock makes WezTerm stop
repainting; the only way out is to kill it.

**Not diagnosed.** I have not reproduced it, so everything below is from reading
`wezterm-gui/src/termwindow/{resize.rs,mod.rs}` and
`window/src/os/windows/window.rs` at `20261129`, plus the warnings in the local
logs. Treat the mechanism as a hypothesis, not a finding.

What is confirmed:

1. Fullscreen is tracked by a non-empty `saved_placement`, and `window_state` is
   `FULL_SCREEN`. `WindowState::can_resize()` is false for `FULL_SCREEN` and
   `MAXIMIZED`, so every resize request during fullscreen is refused.
2. When the monitor disappears Windows moves the window to a remaining monitor
   and fires `WM_WINDOWPOSCHANGED` → `wm_size` → `WindowEvent::Resized` →
   `TermWindow::resize` → `scaling_changed`.
3. If the surviving monitor has a different scale factor, the result is a
   `simple_dpi_change`, so `apply_dimensions` is asked to preserve rows/cols at
   the new dpi. It refuses and logs
   `cannot resize window to match .. because window_state is FULL_SCREEN`.
   Those exact warnings are in `wezterm-gui.exe-log-47940.txt` and `-568.txt`.
4. WezTerm does not handle `WM_DISPLAYCHANGE` or `WM_DPICHANGED` at all — the
   Windows `wnd_proc` match arms cover neither, and both fall through to
   `DefWindowProcW`. Recovery from a display change therefore depends entirely
   on the incidental `WM_WINDOWPOSCHANGED`.
5. `saved_placement` is only cleared by `toggle_fullscreen`. Nothing re-checks
   it after a display change, so after the monitor is gone the window is left
   with fullscreen bookkeeping for a monitor that no longer exists while
   `get_window_state` now reports a plain window.

Open question: none of the above stops painting by itself, and the obvious
counter-leak candidate is ruled out — `apply_dimensions` takes
`scale_changed_cells` before the resize branch, so `TermWindow::set_inner_size`
(and its `resizes_pending += 1`) is never reached on this path. The repaint stall
must come from somewhere else. Two candidates worth testing are a GPU surface
invalidated by the device change, and the window ending up sized against the
departed monitor.


### Capturing a repro

```powershell
$env:WEZTERM_DIAG = '1'
wezterm-gui.exe start --always-new-process
```

Every resize and focus change is appended to `%USERPROFILE%\wezterm-diag.log`
with pixel size, dpi and the fullscreen flag. On undock, expect to see a dpi
change on the final `resized` line; if the log stops there while the window is
still up, item 6 above is the cause.

A Windows-side check that does not depend on WezTerm's log: while it is stuck,
sample the window rect and dpi from PowerShell. A perpetual 1474x1222 ↔
1234x1011 flip between two dpis is the resize loop described in
[#8320](https://github.com/wezterm/wezterm/issues/8320).

### Workarounds

- `ALT+ENTER` out of fullscreen before undocking. `ToggleFullScreen` restores
  the saved placement and resize works again.
- Fullscreen is applied at `gui-startup` in this config. Nothing re-applies it
  after a display change, so the window comes back windowed and usable.
- If the GPU device is lost rather than just the monitor
  ([#8312](https://github.com/wezterm/wezterm/issues/8312), `Present failed
  0x887A0005`), the GUI exits instead of freezing; that is a separate bug and
  only affects the WebGpu front end.

## Fonts

Needs [CaskaydiaCove Nerd Font](https://github.com/ryanoasis/nerd-fonts). Without
it WezTerm falls back silently and the tab bar glyphs break.

## Wallpaper

`window_background_image` points at
`$HOME\Documents\Tino\CORSAIR_2022_Wallpaper_01_dark.jpg`. It is only set if the
file exists, so a clone on another machine starts without a broken background.
