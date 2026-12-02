-- WezTerm configuration
-- https://github.com/ZioTino/wezterm-config
--
-- This file lives in a git repo and is loaded through ~/.wezterm.lua,
-- which keeps the config path stable for the wezterm client/gui handshake.

local wezterm = require 'wezterm'
local act = wezterm.action
local mux = wezterm.mux

local config = wezterm.config_builder()

-- ---------------------------------------------------------------- shell
config.default_prog = { 'wsl.exe', '--cd', '~' }

-- ----------------------------------------------------------- appearance
config.font = wezterm.font 'CaskaydiaCove Nerd Font'
config.font_size = 10.5
config.color_scheme = 'Catppuccin Macchiato'
config.window_padding = {
  left = 15,
  right = 15,
  top = 10,
  bottom = 0,
}
-- Explicitly required by bar.wezterm (also on by default).
config.enable_tab_bar = true
config.show_new_tab_button_in_tab_bar = false
config.window_close_confirmation = 'NeverPrompt'

-- Wallpaper is resolved from HOME instead of being hardcoded to one machine.
-- Only set it if the file is actually there, so a fresh clone doesn't break.
local wallpaper = wezterm.home_dir .. '/Documents/Tino/CORSAIR_2022_Wallpaper_01_dark.jpg'
if #wezterm.glob(wallpaper) > 0 then
  config.window_background_image = wallpaper
end

-- ---------------------------------------------------------------- launch
wezterm.on('gui-startup', function(cmd)
  local _, _, window = mux.spawn_window(cmd or {})
  window:gui_window():toggle_fullscreen()
end)

-- ------------------------------------------------------------------ keys
-- Splits on the same shortcuts as the wezterm defaults:
--   CTRL+ALT+SHIFT+'  split vertically   (new pane below)
--   CTRL+ALT+SHIFT+5  split horizontally (new pane to the right)
--
-- They are bound to *physical* keys on purpose. On an en-GB layout
-- ALTGR+SHIFT+' is the dead diaeresis key and ALTGR+SHIFT+5 is dead '^',
-- and ctrl+alt+shift is really altgr+shift on Windows. wezterm probes dead
-- keys for SHIFT|CTRL, ALT and RIGHT_ALT, but not for SHIFT|RIGHT_ALT, so a
-- keyed-by-character binding never fires and the dead key is dropped instead:
--   ERROR unexpected dead key expansion: modifiers=SHIFT | ALT | CTRL vk=222
-- A phys: binding is matched against the raw key event before ToUnicode()
-- runs, so the dead-key path is never reached. Upstream: wezterm#3809.
--
-- Tradeoff: these two combos can no longer start the dead keys above, so
-- typing e-umlaut / a-circumflex etc. through them is gone. If you'd rather
-- keep those dead keys, comment out the two entries below and use the
-- letter-based alternatives at the bottom of this block instead.
config.keys = {
  {
    key = 'phys:Quote',
    mods = 'CTRL|ALT|SHIFT',
    action = act.SplitVertical { domain = 'CurrentPaneDomain' },
  },
  {
    key = 'phys:5',
    mods = 'CTRL|ALT|SHIFT',
    action = act.SplitHorizontal { domain = 'CurrentPaneDomain' },
  },
  -- Companion to the two above: close a pane without the command palette.
  -- CTRL+SHIFT+W (the default) closes the whole tab.
  {
    key = 'phys:W',
    mods = 'CTRL|ALT|SHIFT',
    action = act.CloseCurrentPane { confirm = false },
  },

  -- Dead-key-safe alternatives, unused by default.
  -- {
  --   key = 'phys:V',
  --   mods = 'CTRL|ALT|SHIFT',
  --   action = act.SplitVertical { domain = 'CurrentPaneDomain' },
  -- },
  -- {
  --   key = 'phys:H',
  --   mods = 'CTRL|ALT|SHIFT',
  --   action = act.SplitHorizontal { domain = 'CurrentPaneDomain' },
  -- },
}

-- --------------------------------------------------------------- bar.wezterm
local bar = wezterm.plugin.require 'https://github.com/adriankarlen/bar.wezterm'
bar.apply_to_config(config, {
  padding = {
    left = 1,
    right = 2,
  },
  modules = {
    username = { enabled = false },
  },
})

-- ----------------------------------------------------------- diagnostics
-- Undocking while fullscreen leaves the window visually stuck. Set
-- WEZTERM_DIAG=1 before starting wezterm to record what the window does
-- across display changes; the log goes to the file named below.
if os.getenv 'WEZTERM_DIAG' == '1' then
  local log_path = wezterm.home_dir .. '/wezterm-diag.log'
  local function log(line)
    local fh = io.open(log_path, 'a')
    if fh then
      fh:write(os.date '%Y-%m-%d %H:%M:%S ' .. line .. '\n')
      fh:close()
    end
  end

  wezterm.on('window-resized', function(window)
    local d = window:get_dimensions()
    log(string.format(
      'resized  %dx%d dpi=%d fullscreen=%s',
      d.pixel_width,
      d.pixel_height,
      d.dpi,
      tostring(d.is_full_screen)
    ))
  end)

  wezterm.on('window-focus-changed', function(window)
    local d = window:get_dimensions()
    log(string.format(
      'focus=%s %dx%d dpi=%d fullscreen=%s',
      tostring(window:is_focused()),
      d.pixel_width,
      d.pixel_height,
      d.dpi,
      tostring(d.is_full_screen)
    ))
  end)

  log '--- wezterm started ---'
end

return config
