-- Pull in the wezterm API
local wezterm = require 'wezterm'
local config = wezterm.config_builder()

-- Geometry
config.initial_cols = 120
config.initial_rows = 28

-- Appearance
config.font_size = 11
config.color_scheme = 'Catppuccin Mocha'
config.font = wezterm.font('JetBrains Mono')

-- On launch: arm Telegram polling + watcher, ensure background windows are running, then attach
local fm_home      = '/mnt/c/Users/eric.woon/firstmate'
local fm_state     = '/home/ericwoon/.firstmate/state'  -- native Linux FS: permissions work in WSL2
local env_prefix   = 'FM_HOME=' .. fm_home .. ' FM_STATE_OVERRIDE=' .. fm_state .. ' '
local poll_loop    = 'while true; do ' .. env_prefix .. fm_home .. '/bin/fm-procevent.sh start telegram-captain 2>/dev/null; sleep 5; done'
local watch_loop   = 'while true; do ' .. env_prefix .. fm_home .. '/bin/fm-watch-arm.sh; sleep 5; done'

local function ensure_window(name, cmd)
  return 'tmux list-windows -t main -F "#{window_name}" | grep -qx ' .. name ..
         ' || tmux new-window -t main: -n ' .. name .. ' -d "' .. cmd .. '"; '
end

config.default_prog = { 'wsl.exe', '--', 'bash', '-c',
  -- 1. Export FM_STATE_OVERRIDE into the tmux global environment so all windows inherit it
  'tmux new-session -d -s main 2>/dev/null; ' ..
  'tmux set-environment -g FM_STATE_OVERRIDE ' .. fm_state .. '; ' ..
  'tmux set-environment -g FM_HOME ' .. fm_home .. '; ' ..
  -- 2. Arm the Telegram procevent source (idempotent)
  env_prefix .. fm_home .. '/bin/fm-procevent-telegram.sh arm 2>/dev/null; ' ..
  -- 3. Ensure tg-poll window (Telegram inbox capture)
  ensure_window('tg-poll',  poll_loop) ..
  -- 4. Ensure fm-watch window (watcher loop — surfaces inbox wakes to Claude when active)
  ensure_window('fm-watch', watch_loop) ..
  -- 5. Attach (or re-attach) to main
  'exec tmux new-session -A -s main'
}

-- Right click to paste from clipboard
config.mouse_bindings = {
  {
    event = { Down = { streak = 1, button = 'Right' } },
    mods = 'NONE',
    action = wezterm.action.PasteFrom 'Clipboard',
  },
}

-- New window (Ctrl+Shift+N): fresh tmux session rather than re-attaching to main
config.keys = {
  {
    key = 'n',
    mods = 'CTRL|SHIFT',
    action = wezterm.action.SpawnCommandInNewWindow {
      args = { 'wsl.exe', '--', 'bash', '-c', 'tmux new-session' },
    },
  },
}

return config
