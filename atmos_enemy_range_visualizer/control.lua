local util = require("util")
local mod_gui = require("mod-gui")

local PANEL_NAME = "atmos-enemy-range-panel"
local TOP_BUTTON_NAME = "atmos-enemy-range-top-button"
local SHORTCUT_NAME = "atmos-enemy-range-toggle"
local UPDATE_NTH_TICK = 20
local MOVE_EPS2 = 0.25 -- squared tiles; skip rescans for tiny movement

local CATEGORY_BY_TYPE = {
  ["turret"] = "worms",
  ["ammo-turret"] = "ammo",
  ["electric-turret"] = "electric",
  ["fluid-turret"] = "fluid",
  ["artillery-turret"] = "artillery",
}

local SHOW_SETTING = {
  worms = "atmos-enemy-range-show-worms",
  ammo = "atmos-enemy-range-show-ammo-turrets",
  electric = "atmos-enemy-range-show-electric-turrets",
  fluid = "atmos-enemy-range-show-fluid-turrets",
  artillery = "atmos-enemy-range-show-artillery",
}

local COLOR_SETTING = {
  worms = "atmos-enemy-range-color-worms",
  ammo = "atmos-enemy-range-color-ammo",
  electric = "atmos-enemy-range-color-electric",
  fluid = "atmos-enemy-range-color-fluid",
  artillery = "atmos-enemy-range-color-artillery",
}

local CATEGORY_ORDER = { "worms", "ammo", "electric", "fluid", "artillery" }

local ENTITY_TYPES = {
  "turret",
  "ammo-turret",
  "electric-turret",
  "fluid-turret",
  "artillery-turret",
}

local STYLES = { "filled", "outline", "filled-outline" }

-- Prototype name -> attack range cache (immutable for a game load).
local range_cache = {}

local function player_state(player_index)
  local players = storage.players
  local state = players[player_index]
  if state then
    return state
  end
  state = {
    enabled = false,
    overlays = {},
    panel_open = false,
    style = nil,
    display_mode = nil,
    hover_radius = nil,
    categories = nil,
    render_cache = nil,
    last_x = nil,
    last_y = nil,
    last_surface_index = nil,
    force_version = 0,
    enemy_forces = nil,
  }
  players[player_index] = state
  return state
end

local function destroy_entry(entry)
  if entry.fill and entry.fill.valid then
    entry.fill.destroy()
  end
  if entry.outline and entry.outline.valid then
    entry.outline.destroy()
  end
  if entry.line and entry.line.valid then
    entry.line.destroy()
  end
end

local function clear_overlays(state)
  for _, entry in pairs(state.overlays) do
    destroy_entry(entry)
  end
  state.overlays = {}
end

local function get_show_lines(player, state)
  if state.show_lines == nil then
    state.show_lines = player.mod_settings["atmos-enemy-range-show-lines"].value
  end
  return state.show_lines
end

local function get_display_mode(player, state)
  if state.display_mode == nil then
    state.display_mode = player.mod_settings["atmos-enemy-range-display-mode"].value
  end
  return state.display_mode
end

local function get_hover_radius(player, state)
  if state.hover_radius == nil then
    state.hover_radius = player.mod_settings["atmos-enemy-range-hover-radius"].value
  end
  return state.hover_radius
end

local function format_hover_radius(radius)
  if radius <= 0 then
    return { "atmos-enemy-range.hover-radius-exact" }
  end
  return { "atmos-enemy-range.hover-radius-value", string.format("%.1f", radius) }
end

local function settings_sprite_for_mode(mode)
  if mode == "hover" then
    return "virtual-signal/atmos-enemy-range-settings-hover"
  end
  return "virtual-signal/atmos-enemy-range-settings-area"
end

local function ensure_category_overrides(player, state)
  if state.categories then
    return
  end
  local categories = {}
  local settings = player.mod_settings
  for category, setting_name in pairs(SHOW_SETTING) do
    categories[category] = settings[setting_name].value
  end
  state.categories = categories
end

local function style_flags(style_name)
  if style_name == "filled" then
    return true, false
  end
  if style_name == "filled-outline" then
    return true, true
  end
  return false, true
end

local function rebuild_render_cache(player, state)
  local settings = player.mod_settings
  local style = state.style or settings["atmos-enemy-range-style"].value
  local want_fill, want_outline = style_flags(style)
  local colors = {}
  local line_colors = {}
  local line_alpha = settings["atmos-enemy-range-line-alpha"].value
  for category, setting_name in pairs(COLOR_SETTING) do
    local raw = settings[setting_name].value
    colors[category] = util.premul_color(raw)
    line_colors[category] = util.premul_color({ r = raw.r, g = raw.g, b = raw.b, a = line_alpha })
  end
  local outline_colors = {}
  for category, color in pairs(colors) do
    outline_colors[category] = {
      r = color.r,
      g = color.g,
      b = color.b,
      a = math.min(1, (color.a or 0.35) + 0.35),
    }
  end

  local types = {}
  ensure_category_overrides(player, state)
  for i = 1, #ENTITY_TYPES do
    local entity_type = ENTITY_TYPES[i]
    if state.categories[CATEGORY_BY_TYPE[entity_type]] then
      types[#types + 1] = entity_type
    end
  end

  state.render_cache = {
    style = style,
    want_fill = want_fill,
    want_outline = want_outline,
    width = settings["atmos-enemy-range-outline-width"].value,
    radius = settings["atmos-enemy-range-search-radius"].value,
    colors = colors,
    outline_colors = outline_colors,
    show_lines = get_show_lines(player, state),
    line_colors = line_colors,
    line_width = settings["atmos-enemy-range-line-width"].value,
    types = types,
    display_mode = get_display_mode(player, state),
  }
end

local function get_render_cache(player, state)
  if not state.render_cache then
    rebuild_render_cache(player, state)
  end
  return state.render_cache
end

-- Reading a key the prototype type does not have raises an error, so callers wrap this in pcall.
local function read_prototype_range(proto)
  local attack = proto.attack_parameters
  if attack and type(attack.range) == "number" and attack.range > 0 then
    return attack.range
  end

  -- Artillery turrets keep their range on the gun prototype (automatic range).
  local guns = proto.indexed_guns
  if guns then
    local best = 0
    for _, gun in pairs(guns) do
      local params = gun.attack_parameters
      if params and type(params.range) == "number" and params.range > best then
        best = params.range
      end
    end
    if best > 0 then
      return best
    end
  end

  return proto.turret_range or 0
end

local function get_attack_range(entity)
  local name = entity.name
  local cached = range_cache[name]
  if cached ~= nil then
    return cached
  end

  local proto = entity.prototype
  local range = 0
  if proto then
    local ok, result = pcall(read_prototype_range, proto)
    if ok and type(result) == "number" then
      range = result
    end
  end

  range_cache[name] = range
  return range
end

local function enemy_forces_for(player, state)
  -- Forces rarely change; rebuild when missing.
  local cached = state.enemy_forces
  if cached then
    return cached
  end
  local result = {}
  local player_force = player.force
  for _, force in pairs(game.forces) do
    if player_force.is_enemy(force) then
      result[#result + 1] = force
    end
  end
  state.enemy_forces = result
  return result
end

local function entity_matches_filters(player, entity, state)
  if not (entity and entity.valid) then
    return false, nil
  end
  local category = CATEGORY_BY_TYPE[entity.type]
  if not category or not state.categories[category] then
    return false, nil
  end
  local force = entity.force
  if not (force and force.valid and player.force.is_enemy(force)) then
    return false, nil
  end
  return true, category
end

-- Lines follow both ends automatically and die with the character, so they are recreated on demand.
local function ensure_line(player, entry, entity, character, cache)
  if not cache.show_lines or not character then
    return
  end
  if entry.line and entry.line.valid then
    return
  end
  entry.line = rendering.draw_line({
    color = cache.line_colors[entry.category],
    width = cache.line_width,
    from = character,
    to = entity,
    surface = entity.surface,
    players = { player.index },
  })
end

local function create_overlays(player, entity, category, cache)
  local range = get_attack_range(entity)
  if range <= 0 then
    return nil
  end

  local entry = { category = category, range = range, entity = entity }
  local surface = entity.surface
  local players = { player.index }

  if cache.want_fill then
    entry.fill = rendering.draw_circle({
      color = cache.colors[category],
      radius = range,
      filled = true,
      target = entity,
      surface = surface,
      players = players,
      draw_on_ground = true,
    })
  end

  if cache.want_outline then
    entry.outline = rendering.draw_circle({
      color = cache.outline_colors[category],
      radius = range,
      filled = false,
      width = cache.width,
      target = entity,
      surface = surface,
      players = players,
      draw_on_ground = true,
    })
  end

  return entry
end

local function sync_overlays(player, state, entities, character, cache)
  local seen = {}
  local overlays = state.overlays
  for i = 1, #entities do
    local entity = entities[i]
    local ok, category = entity_matches_filters(player, entity, state)
    if ok then
      local unit = entity.unit_number
      if unit then
        seen[unit] = true
        local entry = overlays[unit]
        if not entry then
          entry = create_overlays(player, entity, category, cache)
          if entry then
            overlays[unit] = entry
          end
        end
        if entry then
          ensure_line(player, entry, entity, character, cache)
        end
      end
    end
  end

  for unit, entry in pairs(overlays) do
    if not seen[unit] then
      destroy_entry(entry)
      overlays[unit] = nil
    end
  end
end

local function player_position_and_character(player)
  local character = player.character
  local position = player.position
  local surface = player.surface
  if character and character.valid then
    position = character.position
    surface = character.surface
  else
    character = nil
  end
  return position, surface, character
end

-- Factorio has no continuous mouse world position. Anchors, in order:
-- 1) where the player is currently shooting (shooting_state.position)
-- 2) player.selected (entity under the cursor)
local function find_nearest_at(player, state, surface, center, radius, cache)
  local forces = enemy_forces_for(player, state)
  if #forces == 0 or radius < 0 then
    return nil
  end
  local found = surface.find_entities_filtered({
    position = center,
    radius = radius,
    type = cache.types,
    force = forces,
  })
  local best
  local best_d2
  local cx, cy = center.x, center.y
  for i = 1, #found do
    local entity = found[i]
    local ok = entity_matches_filters(player, entity, state)
    if ok then
      local p = entity.position
      local dx = p.x - cx
      local dy = p.y - cy
      local d2 = dx * dx + dy * dy
      if not best_d2 or d2 < best_d2 then
        best = entity
        best_d2 = d2
      end
    end
  end
  return best
end

-- Returns aim MapPosition, surface, and whether the aim came from active shooting.
local function get_aim_anchor(player, surface)
  local ss = player.shooting_state
  if ss and ss.state and ss.state ~= defines.shooting.not_shooting and ss.position then
    return ss.position, surface, true
  end
  local selected = player.selected
  if selected and selected.valid then
    return selected.position, selected.surface, false
  end
  return nil, nil, false
end

local function refresh_hover(player, state)
  ensure_category_overrides(player, state)
  local cache = get_render_cache(player, state)
  if #cache.types == 0 then
    clear_overlays(state)
    return
  end

  local _, surface, character = player_position_and_character(player)
  local entities = {}
  local selected = player.selected
  local snap_radius = get_hover_radius(player, state)
  local aim, aim_surface, from_shooting = get_aim_anchor(player, surface)

  if snap_radius <= 0 then
    -- Exact hover: matching selected entity, or (while shooting) nearest at the aim point.
    if selected and selected.valid then
      local ok = entity_matches_filters(player, selected, state)
      if ok then
        entities[1] = selected
      end
    end
    if not entities[1] and from_shooting and aim and aim_surface then
      -- Small fuzz so the shot aim point can lock a worm/turret without a snap slider.
      local nearest = find_nearest_at(player, state, aim_surface, aim, 0.75, cache)
      if nearest then
        entities[1] = nearest
      end
    end
  elseif aim and aim_surface then
    local nearest = find_nearest_at(player, state, aim_surface, aim, snap_radius, cache)
    if nearest then
      entities[1] = nearest
    end
  end

  sync_overlays(player, state, entities, character, cache)
end

local function refresh_area(player, state, force_rescan)
  local position, surface, character = player_position_and_character(player)
  local cache = get_render_cache(player, state)
  if #cache.types == 0 then
    clear_overlays(state)
    return
  end

  local forces = enemy_forces_for(player, state)
  if #forces == 0 then
    clear_overlays(state)
    return
  end

  local x, y = position.x, position.y
  local surface_index = surface.index
  if not force_rescan
    and state.last_x
    and state.last_surface_index == surface_index
  then
    local dx = x - state.last_x
    local dy = y - state.last_y
    if (dx * dx + dy * dy) < MOVE_EPS2 and next(state.overlays) ~= nil then
      -- Still prune destroyed entities cheaply.
      for unit, entry in pairs(state.overlays) do
        local fill_ok = (not entry.fill) or entry.fill.valid
        local outline_ok = (not entry.outline) or entry.outline.valid
        local entity_ok = entry.entity and entry.entity.valid
        if not (fill_ok and outline_ok and entity_ok) then
          destroy_entry(entry)
          state.overlays[unit] = nil
        else
          ensure_line(player, entry, entry.entity, character, cache)
        end
      end
      return
    end
  end

  state.last_x = x
  state.last_y = y
  state.last_surface_index = surface_index

  local entities = surface.find_entities_filtered({
    position = position,
    radius = cache.radius,
    type = cache.types,
    force = forces,
  })
  sync_overlays(player, state, entities, character, cache)
end

local function refresh_player(player, force_rescan)
  local state = player_state(player.index)
  if not state.enabled or not player.connected then
    clear_overlays(state)
    return
  end

  ensure_category_overrides(player, state)
  if get_display_mode(player, state) == "hover" then
    refresh_hover(player, state)
  else
    refresh_area(player, state, force_rescan)
  end
end

local function any_tick_refresh_needed()
  -- Must not touch `game` — called from on_load where it is nil.
  -- Hover also ticks: aim point (shooting_state) changes without selection events.
  for _, state in pairs(storage.players) do
    if state.enabled then
      return true
    end
  end
  return false
end

local function on_tick()
  for _, player in pairs(game.connected_players) do
    local state = storage.players[player.index]
    if state and state.enabled then
      refresh_player(player, false)
    end
  end
end

local function sync_tick_handler()
  if any_tick_refresh_needed() then
    script.on_nth_tick(UPDATE_NTH_TICK, on_tick)
  else
    script.on_nth_tick(UPDATE_NTH_TICK, nil)
  end
end

local function invalidate_visuals(player, state)
  state.render_cache = nil
  state.enemy_forces = nil
  state.last_x = nil
  clear_overlays(state)
end

local function sync_panel_enabled(player, enabled)
  local panel = player.gui.screen[PANEL_NAME]
  if panel and panel.enabled_box and panel.enabled_box.valid then
    panel.enabled_box.state = enabled
  end
end

local function want_top_button(player)
  return player.mod_settings["atmos-enemy-range-show-top-button"].value
end

local function ensure_top_button(player)
  local flow = mod_gui.get_button_flow(player)
  local button = flow[TOP_BUTTON_NAME]
  if not want_top_button(player) then
    if button then
      button.destroy()
    end
    return
  end
  if not button then
    button = flow.add({
      type = "sprite-button",
      name = TOP_BUTTON_NAME,
      style = mod_gui.button_style,
      tooltip = { "atmos-enemy-range.open-settings" },
      tags = { aerv = "panel-button" },
    })
  end
  local state = player_state(player.index)
  button.sprite = settings_sprite_for_mode(get_display_mode(player, state))
end

local function set_enabled(player, enabled)
  local state = player_state(player.index)
  state.enabled = not not enabled
  ensure_category_overrides(player, state)
  if not state.style then
    state.style = player.mod_settings["atmos-enemy-range-style"].value
  end
  get_display_mode(player, state)
  player.set_shortcut_toggled(SHORTCUT_NAME, state.enabled)
  if not state.enabled then
    invalidate_visuals(player, state)
  else
    state.render_cache = nil
    refresh_player(player, true)
  end
  sync_tick_handler()
  sync_panel_enabled(player, state.enabled)
  ensure_top_button(player)
end

local function toggle_enabled(player)
  set_enabled(player, not player_state(player.index).enabled)
end

local function destroy_panel(player)
  local panel = player.gui.screen[PANEL_NAME]
  if panel then
    panel.destroy()
  end
  player_state(player.index).panel_open = false
end

local function build_panel(player)
  destroy_panel(player)
  local state = player_state(player.index)
  ensure_category_overrides(player, state)
  if not state.style then
    state.style = player.mod_settings["atmos-enemy-range-style"].value
  end
  local mode = get_display_mode(player, state)
  state.panel_open = true

  local frame = player.gui.screen.add({
    type = "frame",
    name = PANEL_NAME,
    direction = "vertical",
    caption = { "atmos-enemy-range.panel-title" },
  })
  frame.auto_center = true

  local enabled_box = frame.add({
    type = "checkbox",
    name = "enabled_box",
    caption = { "atmos-enemy-range.enable" },
    state = state.enabled,
  })
  enabled_box.tags = { aerv = "enabled" }

  frame.add({
    type = "label",
    caption = { "atmos-enemy-range.mode-label" },
  })

  local mode_row = frame.add({
    type = "flow",
    name = "mode_row",
    direction = "horizontal",
  })
  local area_btn = mode_row.add({
    type = "sprite-button",
    name = "mode_area",
    sprite = "virtual-signal/atmos-enemy-range-mode-area",
    tooltip = { "atmos-enemy-range.mode-area-tooltip" },
    tags = { aerv = "mode", mode = "area" },
  })
  area_btn.toggled = mode == "area"
  local hover_btn = mode_row.add({
    type = "sprite-button",
    name = "mode_hover",
    sprite = "virtual-signal/atmos-enemy-range-mode-hover",
    tooltip = { "atmos-enemy-range.mode-hover-tooltip" },
    tags = { aerv = "mode", mode = "hover" },
  })
  hover_btn.toggled = mode == "hover"
  mode_row.add({
    type = "label",
    caption = { "atmos-enemy-range.mode-" .. mode },
  })

  local hover_radius = get_hover_radius(player, state)
  frame.add({
    type = "label",
    name = "hover_radius_label",
    caption = { "atmos-enemy-range.hover-radius-label" },
    tooltip = { "atmos-enemy-range.hover-radius-tooltip" },
  })
  local hover_radius_row = frame.add({
    type = "flow",
    name = "hover_radius_row",
    direction = "horizontal",
  })
  local hover_slider = hover_radius_row.add({
    type = "slider",
    name = "hover_radius_slider",
    minimum_value = 0,
    maximum_value = 32,
    value = hover_radius,
    value_step = 0.5,
    discrete_slider = true,
    discrete_values = true,
    tooltip = { "atmos-enemy-range.hover-radius-tooltip" },
    tags = { aerv = "hover-radius" },
  })
  hover_slider.style.minimal_width = 180
  hover_radius_row.add({
    type = "label",
    name = "hover_radius_value",
    caption = format_hover_radius(hover_radius),
  })
  -- Slider only applies in Hover mode; keep visible but note via tooltip.
  hover_radius_row.enabled = mode == "hover"
  frame.hover_radius_label.enabled = mode == "hover"

  frame.add({
    type = "label",
    caption = { "atmos-enemy-range.style-label" },
  })

  local style_box = frame.add({
    type = "drop-down",
    name = "style_box",
    items = {
      { "string-mod-setting.atmos-enemy-range-style-filled" },
      { "string-mod-setting.atmos-enemy-range-style-outline" },
      { "string-mod-setting.atmos-enemy-range-style-filled-outline" },
    },
  })
  local selected = 2
  for i = 1, #STYLES do
    if STYLES[i] == state.style then
      selected = i
      break
    end
  end
  style_box.selected_index = selected
  style_box.tags = { aerv = "style" }

  frame.add({
    type = "checkbox",
    caption = { "atmos-enemy-range.show-lines" },
    tooltip = { "atmos-enemy-range.show-lines-tooltip" },
    state = get_show_lines(player, state),
    tags = { aerv = "lines" },
  })

  frame.add({ type = "line" })
  frame.add({
    type = "label",
    caption = { "atmos-enemy-range.categories-label" },
  })

  local captions = {
    worms = { "atmos-enemy-range.cat-worms" },
    ammo = { "atmos-enemy-range.cat-ammo" },
    electric = { "atmos-enemy-range.cat-electric" },
    fluid = { "atmos-enemy-range.cat-fluid" },
    artillery = { "atmos-enemy-range.cat-artillery" },
  }

  for i = 1, #CATEGORY_ORDER do
    local key = CATEGORY_ORDER[i]
    local box = frame.add({
      type = "checkbox",
      name = "cat_" .. key,
      caption = captions[key],
      state = not not state.categories[key],
    })
    box.tags = { aerv = "category", category = key }
  end

  frame.add({ type = "line" })
  frame.add({
    type = "label",
    caption = { "atmos-enemy-range.hint-colors" },
  })

  local buttons = frame.add({ type = "flow", direction = "horizontal" })
  buttons.add({
    type = "button",
    name = "aerv_close",
    caption = { "atmos-enemy-range.close" },
    tags = { aerv = "close" },
  })
  buttons.add({
    type = "button",
    name = "aerv_refresh",
    caption = { "atmos-enemy-range.refresh" },
    tags = { aerv = "refresh" },
  })
end

local function toggle_panel(player)
  local state = player_state(player.index)
  if state.panel_open and player.gui.screen[PANEL_NAME] then
    destroy_panel(player)
  else
    build_panel(player)
  end
end

local function restyle_player(player)
  local state = player_state(player.index)
  invalidate_visuals(player, state)
  ensure_top_button(player)
  if state.enabled then
    refresh_player(player, true)
  end
  sync_tick_handler()
end

local function set_display_mode(player, mode)
  if mode ~= "area" and mode ~= "hover" then
    return
  end
  local state = player_state(player.index)
  state.display_mode = mode
  restyle_player(player)
  if state.panel_open then
    build_panel(player)
  end
end

script.on_init(function()
  storage.players = {}
  for _, player in pairs(game.players) do
    ensure_top_button(player)
  end
end)

script.on_load(function()
  storage.players = storage.players or {}
  sync_tick_handler()
end)

script.on_configuration_changed(function()
  storage.players = storage.players or {}
  range_cache = {}
  for _, player in pairs(game.players) do
    local state = player_state(player.index)
    state.enemy_forces = nil
    state.render_cache = nil
    player.set_shortcut_toggled(SHORTCUT_NAME, state.enabled)
    ensure_top_button(player)
    if state.enabled then
      refresh_player(player, true)
    else
      clear_overlays(state)
    end
  end
  sync_tick_handler()
end)

script.on_event("atmos-enemy-range-toggle", function(event)
  local player = game.get_player(event.player_index)
  if player then
    toggle_enabled(player)
  end
end)

script.on_event("atmos-enemy-range-panel", function(event)
  local player = game.get_player(event.player_index)
  if player then
    toggle_panel(player)
  end
end)

script.on_event(defines.events.on_lua_shortcut, function(event)
  if event.prototype_name ~= "atmos-enemy-range-toggle" then
    return
  end
  local player = game.get_player(event.player_index)
  if player then
    toggle_enabled(player)
  end
end)

script.on_event(defines.events.on_selected_entity_changed, function(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  local state = storage.players[player.index]
  if not (state and state.enabled and get_display_mode(player, state) == "hover") then
    return
  end
  refresh_hover(player, state)
end)

script.on_event(defines.events.on_gui_checked_state_changed, function(event)
  local element = event.element
  if not (element and element.valid and element.tags and element.tags.aerv) then
    return
  end
  local player = game.get_player(event.player_index)
  if not player then
    return
  end

  local state = player_state(player.index)
  if element.tags.aerv == "enabled" then
    set_enabled(player, element.state)
  elseif element.tags.aerv == "category" and element.tags.category then
    ensure_category_overrides(player, state)
    state.categories[element.tags.category] = element.state
    restyle_player(player)
  elseif element.tags.aerv == "lines" then
    state.show_lines = element.state
    restyle_player(player)
  end
end)

script.on_event(defines.events.on_gui_selection_state_changed, function(event)
  local element = event.element
  if not (element and element.valid and element.tags and element.tags.aerv == "style") then
    return
  end
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  local state = player_state(player.index)
  state.style = STYLES[element.selected_index] or "outline"
  restyle_player(player)
end)

script.on_event(defines.events.on_gui_value_changed, function(event)
  local element = event.element
  if not (element and element.valid and element.tags and element.tags.aerv == "hover-radius") then
    return
  end
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  local state = player_state(player.index)
  state.hover_radius = element.slider_value
  local panel = player.gui.screen[PANEL_NAME]
  if panel and panel.hover_radius_row and panel.hover_radius_row.hover_radius_value then
    panel.hover_radius_row.hover_radius_value.caption = format_hover_radius(state.hover_radius)
  end
  sync_tick_handler()
  if state.enabled then
    refresh_player(player, true)
  end
end)

script.on_event(defines.events.on_gui_click, function(event)
  local element = event.element
  if not (element and element.valid and element.tags and element.tags.aerv) then
    return
  end
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  if element.tags.aerv == "panel-button" then
    toggle_panel(player)
  elseif element.tags.aerv == "mode" and element.tags.mode then
    set_display_mode(player, element.tags.mode)
  elseif element.tags.aerv == "close" then
    destroy_panel(player)
  elseif element.tags.aerv == "refresh" then
    local state = player_state(player.index)
    state.enemy_forces = nil
    refresh_player(player, true)
  end
end)

script.on_event(defines.events.on_runtime_mod_setting_changed, function(event)
  if not event.player_index then
    return
  end
  if not string.find(event.setting, "atmos-enemy-range-", 1, true) then
    return
  end
  local player = game.get_player(event.player_index)
  if not player then
    return
  end

  local state = player_state(player.index)
  if event.setting == "atmos-enemy-range-show-top-button" then
    ensure_top_button(player)
    return
  end

  if event.setting == "atmos-enemy-range-style" then
    state.style = player.mod_settings["atmos-enemy-range-style"].value
  elseif event.setting == "atmos-enemy-range-display-mode" then
    state.display_mode = player.mod_settings["atmos-enemy-range-display-mode"].value
  elseif event.setting == "atmos-enemy-range-hover-radius" then
    state.hover_radius = player.mod_settings["atmos-enemy-range-hover-radius"].value
  elseif event.setting == "atmos-enemy-range-show-lines" then
    state.show_lines = player.mod_settings["atmos-enemy-range-show-lines"].value
  else
    for category, setting_name in pairs(SHOW_SETTING) do
      if event.setting == setting_name then
        ensure_category_overrides(player, state)
        state.categories[category] = player.mod_settings[setting_name].value
        break
      end
    end
  end

  restyle_player(player)
  if state.panel_open then
    build_panel(player)
  end
end)

script.on_event(defines.events.on_forces_merged, function()
  for _, state in pairs(storage.players) do
    state.enemy_forces = nil
  end
end)

script.on_event(defines.events.on_player_removed, function(event)
  local state = storage.players[event.player_index]
  if state then
    clear_overlays(state)
    storage.players[event.player_index] = nil
    sync_tick_handler()
  end
end)

script.on_event(defines.events.on_player_left_game, function(event)
  local state = storage.players[event.player_index]
  if state then
    clear_overlays(state)
  end
end)

script.on_event(defines.events.on_player_joined_game, function(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  local state = player_state(player.index)
  state.enemy_forces = nil
  player.set_shortcut_toggled(SHORTCUT_NAME, state.enabled)
  ensure_top_button(player)
  if state.enabled then
    refresh_player(player, true)
    sync_tick_handler()
  end
end)

script.on_event(defines.events.on_player_respawned, function(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  local state = player_state(player.index)
  if state.enabled then
    refresh_player(player, true)
  end
end)

script.on_event(defines.events.on_player_changed_surface, function(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  local state = player_state(player.index)
  clear_overlays(state)
  state.last_x = nil
  if state.enabled then
    refresh_player(player, true)
  end
end)
