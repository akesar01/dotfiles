local wezterm = require("wezterm")

local config = wezterm.config_builder()

config.color_scheme = "rose-pine-moon"
config.font = wezterm.font("Hack Nerd Font")
config.font_size = 15.0
config.window_background_opacity = 0.8
config.macos_window_background_blur = 50
config.hide_tab_bar_if_only_one_tab = true
config.window_decorations = "RESIZE"
config.animation_fps = 1
-- Both Option keys act as Alt (for herdr shortcuts) instead of typing special characters.
config.send_composed_key_when_left_alt_is_pressed = false
config.send_composed_key_when_right_alt_is_pressed = false

local act = wezterm.action

config.keys = {
    -- Split panes (iTerm style)
    { key = "d", mods = "CMD", action = act.SplitHorizontal({ domain = "CurrentPaneDomain" }) },
    { key = "d", mods = "CMD|SHIFT", action = act.SplitVertical({ domain = "CurrentPaneDomain" }) },
    -- Close the current pane instead of the whole tab
    { key = "w", mods = "CMD", action = act.CloseCurrentPane({ confirm = true }) },
    -- Move between panes
    { key = "LeftArrow", mods = "CMD|ALT", action = act.ActivatePaneDirection("Left") },
    { key = "RightArrow", mods = "CMD|ALT", action = act.ActivatePaneDirection("Right") },
    { key = "UpArrow", mods = "CMD|ALT", action = act.ActivatePaneDirection("Up") },
    { key = "DownArrow", mods = "CMD|ALT", action = act.ActivatePaneDirection("Down") },
}

-- Dim unfocused windows so the focused one is obvious at a glance.
local UNFOCUSED_FOREGROUND_TEXT_HSB = { hue = 1.0, saturation = 0.25, brightness = 0.45 }
local UNFOCUSED_WINDOW_BACKGROUND_OPACITY = 0.62

-- get_config_overrides() hands back a copy, so the current value is never the
-- same table we last stored; compare the fields instead of the identity.
local function same_text_hsb(actual, expected)
    if actual == nil or expected == nil then
        return actual == expected
    end
    return actual.hue == expected.hue
        and actual.saturation == expected.saturation
        and actual.brightness == expected.brightness
end

wezterm.on("window-focus-changed", function(window)
    local overrides = window:get_config_overrides() or {}
    local text_hsb, opacity
    if not window:is_focused() then
        text_hsb = UNFOCUSED_FOREGROUND_TEXT_HSB
        opacity = UNFOCUSED_WINDOW_BACKGROUND_OPACITY
    end

    -- Only write when one of the two values we own actually changes; a redundant
    -- set_config_overrides() call would trigger another config reload.
    if same_text_hsb(overrides.foreground_text_hsb, text_hsb) and overrides.window_background_opacity == opacity then
        return
    end

    overrides.foreground_text_hsb = text_hsb
    overrides.window_background_opacity = opacity
    window:set_config_overrides(overrides)
end)

return config
