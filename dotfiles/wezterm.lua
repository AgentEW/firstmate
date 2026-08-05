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

-- On launch: arm Telegram polling, ensure the poll window is running, then attach to main session
local fm_home = '/mnt/c/Users/eric.woon/firstmate'
local poll_loop = 'while true; do FM_HOME=' .. fm_home .. ' ' .. fm_home .. '/bin/fm-procevent.sh start telegram-captain 2>/dev/null; sleep 5; done'
config.default_prog = { 'wsl.exe', '--', 'bash', '-c',
  -- 1. Arm the Telegram procevent source (idempotent)
  'FM_HOME=' .. fm_home .. ' ' .. fm_home .. '/bin/fm-procevent-telegram.sh arm 2>/dev/null; ' ..
  -- 2. Create main session in detached mode if it does not exist yet
  'tmux new-session -d -s main 2>/dev/null; ' ..
  -- 3. Add a tg-poll window if not already present
  'tmux list-windows -t main -F "#{window_name}" | grep -qx tg-poll ' ..
  '|| tmux new-window -t main: -n tg-poll -d "' .. poll_loop .. '"; ' ..
  -- 4. Attach (or re-attach) to main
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
