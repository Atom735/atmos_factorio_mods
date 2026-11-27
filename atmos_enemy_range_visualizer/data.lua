local worm_base = {
  icon = "__base__/graphics/icons/small-worm.png",
  icon_size = 64,
  tint = { r = 1, g = 0.35, b = 0.35, a = 1 },
}

-- Area = plain worm; hover = worm + crosshair badge (прицел).
local hover_badge = "__base__/graphics/icons/shapes/shape-cross.png"

local function layered_icons(base, left_badge, with_gear)
  local icons = {
    { icon = base.icon, icon_size = 64, tint = base.tint },
  }
  if with_gear then
    local gear = "__base__/graphics/icons/iron-gear-wheel.png"
    icons[#icons + 1] = { icon = gear, icon_size = 64, scale = 0.3, shift = { 8, -8 }, tint = { r = 0, g = 0, b = 0, a = 0.85 } }
    icons[#icons + 1] = { icon = gear, icon_size = 64, scale = 0.24, shift = { 8, -8 } }
  end
  if left_badge then
    icons[#icons + 1] = { icon = left_badge, icon_size = 64, scale = 0.3, shift = { -8, -8 }, tint = { r = 0, g = 0, b = 0, a = 0.85 } }
    icons[#icons + 1] = { icon = left_badge, icon_size = 64, scale = 0.24, shift = { -8, -8 } }
  end
  return icons
end

-- GUI ignores sprite layer shifts, so compositions are icons of hidden virtual signals.
local function virtual_signal(name, icons)
  return {
    type = "virtual-signal",
    name = name,
    icons = icons,
    subgroup = "virtual-signal",
    order = "z[atmos]-" .. name,
    hidden = true,
    hidden_in_factoriopedia = true,
  }
end

data:extend({
  {
    type = "custom-input",
    name = "atmos-enemy-range-toggle",
    action = "lua",
    key_sequence = "CONTROL + SHIFT + R",
    order = "a",
  },
  {
    type = "custom-input",
    name = "atmos-enemy-range-panel",
    action = "lua",
    key_sequence = "CONTROL + SHIFT + E",
    order = "b",
  },
  {
    type = "shortcut",
    name = "atmos-enemy-range-toggle",
    localised_name = { "shortcut-name.atmos-enemy-range-toggle" },
    icons = layered_icons(worm_base, nil, false),
    small_icons = layered_icons(worm_base, nil, false),
    action = "lua",
    associated_control_input = "atmos-enemy-range-toggle",
    order = "c[toggles]-d[enemy-range]",
    toggleable = true,
  },
  -- Top-bar settings: gear top-right; hover gets crosshair top-left, area has no left badge.
  virtual_signal("atmos-enemy-range-settings-area", layered_icons(worm_base, nil, true)),
  virtual_signal("atmos-enemy-range-settings-hover", layered_icons(worm_base, hover_badge, true)),
  -- Legacy name used by older saves/scripts → same as area.
  virtual_signal("atmos-enemy-range-settings-button", layered_icons(worm_base, nil, true)),
  -- Panel mode buttons (no gear).
  virtual_signal("atmos-enemy-range-mode-area", layered_icons(worm_base, nil, false)),
  virtual_signal("atmos-enemy-range-mode-hover", layered_icons(worm_base, hover_badge, false)),
})
