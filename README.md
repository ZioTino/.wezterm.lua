# wezterm-config

Personal [WezTerm](https://wezterm.org) configuration.

Windows 11 + WSL. Nightly `20261129-230159`. Not a general-purpose starter config —
it is tuned to one machine and one keyboard layout (en-GB).

## Layout

| File | Role |
| --- | --- |
| `wezterm.lua` | The actual configuration. This is the file to edit. |
| `~/.wezterm.lua` | Entry point that loads this repo. Lives outside the repo on purpose, see below. |

## Install

```powershell
git clone https://github.com/ZioTino/wezterm-config.git "$HOME\.config\wezterm"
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

Not fully diagnosed. What is known from reading
`wezterm-gui/src/termwindow/{resize.rs,mod.rs}` and
`window/src/os/windows/window.rs` (`20261129`):

1. The window is on a docked monitor. Fullscreen is tracked by a non-empty
   `saved_placement`, and `window_state` is `FULL_SCREEN`.
2. The monitor disappears. Windows moves the window to a remaining monitor,
   which fires `WM_WINDOWPOSCHANGED` → `wm_size` → `WindowEvent::Resized`.
3. `TermWindow::resize` runs `scaling_changed`. If the new monitor has a
   different scale factor, the dpi change makes this a `simple_dpi_change`, so
   `apply_dimensions` gets `scale_changed_cells = Some(..)` and calls
   `set_inner_size` to preserve rows/cols at the new dpi.
4. `apply_dimensions` bails out with
   `cannot resize window to match .. because window_state is FULL_SCREEN`, but
   `TermWindow::set_inner_size` already did `self.resizes_pending += 1`.
5. `SetInnerSizeCompleted` is only dispatched by the window layer *inside* the
   `can_resize()` branch that was skipped. The counter never returns to zero.
6. With `resizes_pending > 0`, every `WindowEvent::NeedRepaint` takes the
   `is_repaint_pending = true` path and never paints again. The window still
   processes input and still owns the pty, so it looks frozen rather than
   crashed.
7. `apply_pending_scale_changes` loops `while self.resizes_pending == 0`, i.e.
   the condition is inverted — it runs its body only when the counter is zero.
   This blocks font-scale changes in the same state.

This is a code-reading hypothesis, not yet confirmed against a live repro —
the point of `WEZTERM_DIAG=1` below is to confirm or kill it.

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
