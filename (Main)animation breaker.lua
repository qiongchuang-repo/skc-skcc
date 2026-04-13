-- [[
--     dnx#0001 +/- dnx#3240
-- ]]

local requirments = {
    'ffi',
    'bit',
    'gamesense/entity'
}

local ffi, bit, ext_entity = require (requirments[1]), require (requirments[2]), require (requirments[3])

local register_callback = function (_event, _function, _state)
    local protected = function ()
        if _state == nil then
            client.set_event_callback(_event, _function)
        else
            if _state then
                client.set_event_callback(_event, _function)
            else
                client.unset_event_callback(_event, _function)
            end
        end
    end

    local status, _ = pcall(protected)

    if not status then
        print('Failed to register callback due to ' .. _)
        return
    end
end

local menu = {
    ui.new_checkbox('LUA', 'B', '\aD6BE73FFEnabled', true),

    ui.new_combobox('LUA', 'B', 'Legs on ground', { '-', 'Backward [Pose 0, slide]', 'Jitter [Pose 1, slide]', 'Moonwalk [Pose 7, walk]' }),
    ui.new_combobox('LUA', 'B', 'Legs in air', { '-', 'Static [Pose 6]', 'Moonwalk [Layer 6]' }),

    ui.new_combobox('LUA', 'B', 'Legs on slow-motion', { '-', 'Static [Pose 9]' }),

    ui.new_checkbox('LUA', 'B', 'Body lean [Layer 12]'),

    ui.new_checkbox('LUA', 'B', 'Pitch 0 on land [Pose 12]'),
}

-- CAnimationLayer = entaddr+10640
-- m_flPoseParameter = entaddr+10104

local ground_ticks, end_time = 0, 0

register_callback(
    'pre_render',

    function ()
        if (ui.get(menu[1]) == false) then return end

        local lp, lp_ptr = entity.get_local_player(), ext_entity.get_local_player()

        if not lp or not lp_ptr then return end

        local on_ground = bit.band(lp_ptr:get_prop("m_fFlags"), 1)

        if (entity.is_alive(lp) == false) then return end

        if (ui.get(menu[2]) == '-') then
        elseif (ui.get(menu[2]) == 'Backward [Pose 0, slide]') then
            entity.set_prop(lp, "m_flPoseParameter", 8, 0)
        elseif (ui.get(menu[2]) == 'Jitter [Pose 1, slide]') then
            entity.set_prop(lp, "m_flPoseParameter", 1, (globals.tickcount() % 4 > 1 and 0.5 or 1))
        elseif (ui.get(menu[2]) == 'Moonwalk [Pose 7, walk]') then
            entity.set_prop(lp, "m_flPoseParameter", 1, 7)
        end

        if (ui.get(menu[3]) == '-') then
        elseif (ui.get(menu[3]) == 'Static [Pose 6]') then
            entity.set_prop(lp, "m_flPoseParameter", 1, 6)
        elseif (ui.get(menu[3]) == 'Moonwalk [Layer 6]') then
            if on_ground == 0 then
                lp_ptr:get_anim_overlay(6).weight = 1
            end
        end

        if (ui.get(menu[4]) == '-') then
        elseif (ui.get(menu[4]) == 'Static [Pose 9]') then
            entity.set_prop(lp, "m_flPoseParameter", 0, 9)
        end

        if (ui.get(menu[5])) then
            lp_ptr:get_anim_overlay(12).weight = 1
        end

        if (ui.get(menu[6])) then
            if on_ground == 1 then
				ground_ticks = ground_ticks + 1
			else
				ground_ticks = 0
				end_time = globals.curtime() + 1
			end

			if ground_ticks > globals.chokedcommands() + 1 and end_time > globals.curtime() then
				entity.set_prop(lp, "m_flPoseParameter", 0.5, 12)
			end
        end
    end,
    
    true
)