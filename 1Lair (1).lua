--[[
  If you have any questions, write here on Discord: askedtomy
--]]

local bit = require 'bit'
local vector = require("vector")

local air_strafe = ui.reference("Misc", "Movement", "Air strafe")
anti_knife_dist = function (a, b, c, d, e, f)
    return math.sqrt((d - a)^2 + (e - b)^2 + (f - c)^2)
end
---@param player number
---@return boolean
local function is_ssg08(player)
    local weapon = entity.get_player_weapon(player)
    if not weapon then return false end

    local weapon_id = entity.get_prop(weapon, "m_iItemDefinitionIndex")
    return weapon_id == 40
end
local feature = {
	def_hc = ui.new_slider('rage', 'aimbot', 'Default hit chance', 0, 100, 50, true, '%'),
	hc_in_air = ui.new_checkbox('rage', 'aimbot', 'Hit chance in air'),
	hit_chance_in_air = ui.new_slider('rage', 'aimbot', '\ninairhc', 0, 100, 50, true, '%'),
	hit_chance_ovr = ui.new_slider('rage', 'aimbot', 'Hit chance override', 0, 100, 50, true, '%'),
	hc_ovr_key = ui.new_hotkey('rage', 'other', 'Hit chance override', false)
}
---@param cmd table
---@param player number
-- local function adaptive_auto_stop(cmd, player)
    -- local velocity = vector(entity.get_prop(player, "m_vecVelocity"))
    -- local speed = velocity:length2d()
	-- --print(speed)
    -- if speed > 60 then
        -- local forward_move = cmd.forwardmove
        -- local side_move = cmd.sidemove

        -- local direction = math.atan2(velocity.y, velocity.x)
        -- local move_angle = math.atan2(side_move, forward_move)

        -- local stop_angle = direction - move_angle
        -- cmd.forwardmove = -math.cos(stop_angle) * speed
        -- cmd.sidemove = -math.sin(stop_angle) * speed
		-- ui.set(air_strafe, false)
    -- end

    -- --cmd.buttons = bit.bor(cmd.buttons, bit.lshift(1, 17))
-- end
local function adaptive_auto_stop(cmd, player)
    -- 直接获取速度分量避免创建vector对象
    local vx, vy = entity.get_prop(player, "m_vecVelocity")
    if not vx or not vy then return end
    -- 使用平方速度比较避免sqrt计算
    local speed_sq = vx*vx + vy*vy
    if speed_sq > 3600 then -- 60^2 = 3600
        -- 计算实际速度并取倒数
        local inv_speed = 32767 / math.sqrt(speed_sq)
        
        -- 关闭空中转向
        cmd.buttons = bit.bor(cmd.buttons, bit.lshift(1, 17))
    end
end
local function indicator()
renderer.indicator(255, 255, 255, 255, "airstop")
end

---@param target number
---@return number|nil
local function select_visible_hitbox(target)
    if not target or not entity.is_alive(target) then return nil end

    for hitbox = 0, 8 do
        local x, y, z = entity.hitbox_position(target, hitbox)
        if x and y and z and client.visible(x, y, z) then
            return hitbox
        end
    end
    return nil
end

---@param player_index number
---@param origin_pos vector
---@param enemy_pos vector
---@return boolean
local function fraction_detection(player_index, origin_pos, enemy_pos)
    local fraction = client.trace_line(player_index, origin_pos.x, origin_pos.y, origin_pos.z, enemy_pos.x, enemy_pos.y, enemy_pos.z)
    return fraction == 0.99 or fraction == 1
end

---@param player_index number
---@param origin_pos vector
---@param enemy_pos vector
---@return boolean
local function damage_detection(player_index, origin_pos, enemy_pos)
    local _, damage = client.trace_bullet(player_index, origin_pos.x, origin_pos.y, origin_pos.z, enemy_pos.x, enemy_pos.y, enemy_pos.z)
    return damage > 0
end

local min_value, max_value = math.huge, -math.huge

---@param spread number
---@param accuracy_penalty number
local function update_min_max_values(current_value)
    if current_value < min_value then
        min_value = current_value
    end
    if current_value > max_value then
        max_value = current_value
    end
end

local flags = {
    ['H'] = { 0, 1 },
    ['K'] = { 1, 2 },
    ['HK'] = { 2, 4 },
    ['ZOOM'] = { 3, 8 },
    ['BLIND'] = { 4, 16 },
    ['RELOAD'] = { 5, 32 },
    ['C4'] = { 6, 64 },
    ['VIP'] = { 7, 128 },
    ['DEFUSE'] = { 8, 256 },
    ['FD'] = { 9, 512 },
    ['PIN'] = { 10, 1024 },
    ['HIT'] = { 11, 2048 },
    ['O'] = { 12, 4096 },
    ['X'] = { 13, 8192 },
    ['DEF'] = { 17, 131072 }
}
local function has_flag(entindex, flag_name)
    if not entindex or not flag_name then
        return false
    end

    local flag_data = flags[flag_name]

    if flag_data == nil then
        return false
    end

    local esp_data = entity.get_esp_data(entindex) or {}

    return bit.band(esp_data.flags or 0, bit.lshift(1, flag_data[1])) == flag_data[2]
end


client.set_event_callback('setup_command', function(cmd)
    local lp = entity.get_local_player()
    if not lp  then return end
		local x, y,z = entity.get_prop(lp, "m_vecVelocity")
	        --print(z)
--cmd.forwardmove =  30000
    local weapon = entity.get_player_weapon(lp)
    if not weapon then return end
			ui.set(air_strafe, true)
    local spread = entity.get_prop(weapon, "m_fAccuracyPenalty") or 0
    local inaccuracy = entity.get_prop(weapon, "m_fSpread") or 0

    local current_value = spread + inaccuracy
    update_min_max_values(current_value)

    if not is_ssg08(lp) then return end

    local target = client.current_threat()
    if not target or not entity.is_alive(target) then return end
    local selected_hitbox = select_visible_hitbox(target)
    local flags = entity.get_prop(lp, 'm_fFlags')
    local in_air = bit.band(flags, 1) ~= 1
    local fraction_result = fraction_detection(target, vector(entity.get_origin(lp)), vector(entity.get_origin(target)))
    local damage_result = damage_detection(target, vector(entity.get_origin(lp)), vector(entity.get_origin(target)))
	--print (current_value)
    --if damage_result and fraction_result and in_air  and current_value > 0.00873 then
	--if damage_result and fraction_result and in_air  and z < 150 and z > -100 then
    --if damage_result and fraction_result and in_air and current_value < 0.0443 then
	    local players = entity.get_players(true)
	    local lpvec = vector(entity.get_prop(lp, "m_vecOrigin"))
		    for i=1, #players do
        if players == nil then return end
		local xx, yy, zz = entity.get_prop(players[i], "m_vecOrigin")
	 local dist = anti_knife_dist(lpvec.x, lpvec.y, lpvec.z, xx, yy, zz)
     local high = lpvec.z - zz
     local distance = dist <= 800 or high >= 100
	if  distance and cmd.quick_stop and in_air  and z < 150 and z > 0 then
        --ui.set(hc_ref, ui.get(feature.hit_chance_in_air))
        adaptive_auto_stop(cmd, lp)
    end
	end
end)

-- client.set_event_callback('paint', function()
    	-- if stop == 1 then
        -- renderer.indicator(255, 255, 255, 255, "HC")
    -- end
-- end)







local hc_ref = ui.reference('rage', 'aimbot', 'minimum hit chance')
ui.set_visible(hc_ref, false)

local w, h = client.screen_size()

client.set_event_callback('setup_command', function()
	local lp = entity.get_local_player(); if lp == nil or (not entity.is_alive(lp)) then return end
	local flags = entity.get_prop(lp, 'm_fFlags')
	local in_air = bit.band(flags, 1) ~= 1

	
	ui.set(hc_ref, ui.get(feature.def_hc))
	if in_air and ui.get(feature.hc_in_air) then
		ui.set(hc_ref, ui.get(feature.hit_chance_in_air))
	end
if ui.get(feature.hc_ovr_key) then
		ui.set(hc_ref, ui.get(feature.hit_chance_ovr))
	end

	
end)

client.set_event_callback('paint', function()
	if ui.get(feature.hc_ovr_key) then
		renderer.indicator(255,255,255,255, "HC OVERRIDE")
	end
end)

client.set_event_callback('shutdown', function()
	ui.set_visible(hc_ref, true)
end)

local ui_vis = function(self)
	ui.set_visible(feature.hit_chance_in_air, ui.get(self))
end
ui.set_callback(feature.hc_in_air, ui_vis); ui_vis(feature.hc_in_air)