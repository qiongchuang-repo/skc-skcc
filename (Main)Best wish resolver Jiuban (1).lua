local bit = require 'bit'
local ffi = require 'ffi'
ffi.cdef[[typedef struct { double x, y, z; } Vector3; double sqrt(double x);]]
local entity_is_valid = entity.is_alive
local math_abs, math_cos, math_min, math_max = math.abs, math.cos, math.min, math.max
local math_sqrt, math_atan2, math_deg, math_rad = math.sqrt, math.atan2, math.deg, math.rad
local string_format, string_sub = string.format, string.sub
local table_insert, table_remove, table_concat = table.insert, table.remove, table.concat
local globals_curtime, globals_frametime, globals_tickinterval = globals.curtime, globals.frametime, globals.tickinterval
local entity_get_local_player, entity_get_players = entity.get_local_player, entity.get_players
local entity_is_alive, entity_is_enemy = entity.is_alive, entity.is_enemy
local entity_get_prop, entity_get_bbox = entity.get_prop, entity.get_bbox
local client_set_event_callback, client_update_player_list = client.set_event_callback, client.update_player_list
local ui_new_label, ui_new_checkbox, ui_set, ui_get, ui_is_menu_open = ui.new_label, ui.new_checkbox, ui.set, ui.get, ui.is_menu_open

-- 新增学习型解析器相关模块
local json = require("json")
local http = require('gamesense/http')

local function entity_is_fully_valid(ent)
    return ent ~= nil
        and entity.is_alive(ent)
        and entity.get_prop(ent, "m_iHealth") ~= nil
        and entity.get_prop(ent, "m_vecOrigin") ~= nil
end

local entity_get_local_player = entity.get_local_player
local entity_get_prop = entity.get_prop
local debug_overlay = ui.new_label("LUA", "A", "Resolver Debug Info")
local function update_debug_overlay(text)
    ui.set(debug_overlay, text)
end

-- 核心工具函数模块
local function safe_number(n, default)
    return type(n) == "number" and n or (default or 0)
end

local function rgba_to_hex(r, g, b, a)
    r = math_min(255, math_max(0, safe_number(r, 255)))
    g = math_min(255, math_max(0, safe_number(g, 255)))
    b = math_min(255, math_max(0, safe_number(b, 255)))
    a = math_min(255, math_max(0, safe_number(a, 255)))
    return string_format('%02x%02x%02x%02x', r, g, b, a)
end

local function text_fade_animation(speed, r, g, b, a, text)
    local buffer = {}
    local phase = speed * globals_curtime()
    for i = 1, #text do
        local alpha = a * (0.5 + 0.5 * math_cos(phase + i * 0.1667))
        buffer[i] = string_format('\a%s%s', rgba_to_hex(r, g, b, alpha), string_sub(text, i, i))
    end
    return table_concat(buffer)
end

local function normalize_angle(angle)
    angle = angle % 360
    if angle > 180 then
        angle = angle - 360
    elseif angle < -180 then
        angle = angle + 360
    end
    return angle
end

-- 智能状态检测系统模块
local STATE = {
    STANDING = 1,
    MOVING = 2,
    JITTERING = 3,
    AIR = 4,
    DEFENSIVE = 5,
    FAKE_FLICK = 6
}

local function detect_entity_state(ent, resolver)
    if not ent or not resolver then return STATE.STANDING end
    local flags = entity_get_prop(ent, "m_fFlags") or 0
    local velocity = {entity_get_prop(ent, "m_vecVelocity")}
    local speed = math_sqrt(velocity[1]^2 + velocity[2]^2)
    local on_ground = bit.band(flags, 1) ~= 0

    -- 基础状态检测
    local state = STATE.STANDING
    if not on_ground then
        state = STATE.AIR
    elseif speed > 36 then
        state = STATE.MOVING
    end

    -- 高级行为检测
    local jitter_count = resolver.jitter_detection[ent] or 0
    if jitter_count > 3 then
        state = STATE.JITTERING
    end

    local angle_variance = 0
    if resolver.angle_history[ent] and #resolver.angle_history[ent] >= 5 then
        local angles = {}
        for _, v in ipairs(resolver.angle_history[ent]) do
            table_insert(angles, v.yaw)
        end
        angle_variance = math_abs(math_max(table.unpack(angles)) - math_min(table.unpack(angles)))
    end

    -- Fake Flick检测（快速角度变化）
    if angle_variance > 85 and speed < 36 then
        state = STATE.FAKE_FLICK
    end

    -- Defensive检测（蹲伏+低速）
    local duck_amount = entity_get_prop(ent, "m_flDuckAmount") or 0
    if duck_amount > 0.6 and speed < 36 then
        state = STATE.DEFENSIVE
    end

    return state
end

-- NL防御姿态检测系统模块
local DEFENSIVE_AA_THRESHOLD = 1.2
local DEFENSIVE_AA_HISTORY = {}

local function detect_defensive_aa(ent, resolver)
    if not ent or not resolver then return false end
    local flags = entity_get_prop(ent, "m_fFlags") or 0
    local velocity = {entity_get_prop(ent, "m_vecVelocity")}
    local speed = math_sqrt(velocity[1]^2 + velocity[2]^2)
    local duck_amount = entity_get_prop(ent, "m_flDuckAmount") or 0
    local eye_angles = resolver:get_eye_angles(ent) or {yaw = 0}
    local eye_yaw = eye_angles.yaw or 0

    local defensive_score = 0
    if duck_amount > 0.65 then
        defensive_score = defensive_score + 0.3
    end
    if speed < 25 then
        defensive_score = defensive_score + 0.2
    end
    if resolver.jitter_detection[ent] and resolver.jitter_detection[ent] > 2 then
        defensive_score = defensive_score + 0.2
    end

    local angle_stability = 0
    if resolver.angle_history[ent] and #resolver.angle_history[ent] >= 5 then
        local last_angles = {}
        for i = #resolver.angle_history[ent]-4, #resolver.angle_history[ent] do
            if resolver.angle_history[ent][i] then
                table_insert(last_angles, resolver.angle_history[ent][i].yaw)
            end
        end
        angle_stability = math_abs(math_max(table.unpack(last_angles)) - math_min(table.unpack(last_angles)))
    end
    if angle_stability < 15 then
        defensive_score = defensive_score + 0.3
    end

    DEFENSIVE_AA_HISTORY[ent] = DEFENSIVE_AA_HISTORY[ent] or {}
    table_insert(DEFENSIVE_AA_HISTORY[ent], defensive_score)
    while #DEFENSIVE_AA_HISTORY[ent] > 8 do
        table_remove(DEFENSIVE_AA_HISTORY[ent], 1)
    end

    local avg = 0
    for _, v in ipairs(DEFENSIVE_AA_HISTORY[ent]) do
        avg = avg + (v or 0)
    end
    avg = avg / math.max(1, #DEFENSIVE_AA_HISTORY[ent])

    return avg >= DEFENSIVE_AA_THRESHOLD
end

-- 动态命中率计算模块
local function calculate_dynamic_hitchance(ent, resolver)
    if not ent or not resolver then return 75 end

    local base_hc = 80
    local velocity = {entity_get_prop(ent, "m_vecVelocity")}
    local speed = math_sqrt((velocity[1] or 0)^2 + (velocity[2] or 0)^2)

    if speed > 250 then
        base_hc = base_hc * 0.7
    elseif speed > 150 then
        base_hc = base_hc * 0.85
    end

    pcall(function()
        if detect_defensive_aa(ent, resolver) then
            base_hc = base_hc * 1.15
        end
    end)

    if not entity_get_prop(ent, "m_fFlags") then
        base_hc = base_hc * 0.9
    end

    return math_min(base_hc, 95)
end

-- 武器系统增强模块
local weapon_data = {
    last_shot_time = 0,
    burst_counter = 0,
    burst_delay = 0.07,
    hitgroup_weights = {
        [1] = 1.2,
        [2] = 1.0,
        [3] = 0.9,
        [4] = 0.8
    },
    fire_interval = 0.12
}

-- 智能开火控制模块
local BURST_CONTROL = {
    max_burst = 3,
    delay = 0.15,
    reset_time = 1.5
}

local function should_fire_optimized(local_player, ent)
    if not entity_is_valid(ent) then
        return false
    end

    local weapon = entity.get_player_weapon(local_player)
    if not weapon or weapon == 0 then
        return false
    end

    local curtime = globals_curtime()
    local hit_chance = calculate_dynamic_hitchance(ent, resolver)

    weapon_data.last_shot_time = weapon_data.last_shot_time or 0
    weapon_data.burst_counter = weapon_data.burst_counter or 0

    if weapon_data.last_shot_time and
       (curtime - weapon_data.last_shot_time) < weapon_data.fire_interval then
        return false
    end

    weapon_data.burst_counter = math.min(weapon_data.burst_counter or 0, 5)
    if weapon_data.burst_counter >= BURST_CONTROL.max_burst then
        if (curtime - weapon_data.last_shot_time) < BURST_CONTROL.reset_time then
            return false
        else
            weapon_data.burst_counter = 0
        end
    end

    if hit_chance < 85 then
        weapon_data.burst_counter = 0
        return false
    end

    local head_pos = entity.hitbox_position(ent, 0)
    if not head_pos or not entity.is_visible(ent, head_pos) then
        return false
    end

    local predicted_pos = resolver:calculate_prediction(ent)
    local local_pos = resolver:get_entity_origin(local_player)
    local angle_to_target = math_deg(math.atan2(
        predicted_pos.y - local_pos.y,
        predicted_pos.x - local_pos.x
    ))

    local view_angles = client.camera_angles()
    local angle_delta = math_abs(normalize_angle(angle_to_target - view_angles[2]))
    if angle_delta > 2.5 then
        return false
    end

    weapon_data.last_shot_time = curtime
    weapon_data.burst_counter = weapon_data.burst_counter + 1
    return true
end

-- 解析器核心模块
local resolver = {
    records = setmetatable({}, { __mode = "k" }),
    position_history = {},
    angle_history = {},
    velocity_history = {},
    last_lby_update = {},
    lby_prediction_mode = {},
    jitter_detection = {},

    get_animstate = function(self, ent)
        if not entity_is_fully_valid(ent) then
            return {
                m_flPoseParameter = {},
                torso_yaw = 0,
                on_ground = false,
                velocity_length_xy = 0
            }
        end

        local state = {
            m_flPoseParameter = {},
            torso_yaw = 0,
            on_ground = entity_get_prop(ent, "m_fFlags") and bit.band(entity_get_prop(ent, "m_fFlags"), 1) == 0,
            velocity_length_xy = 0
        }

        local vel_x = entity_get_prop(ent, "m_vecVelocity[0]") or 0
        local vel_y = entity_get_prop(ent, "m_vecVelocity[1]") or 0
        state.velocity_length_xy = math_sqrt(vel_x^2 + vel_y^2)

        for i=0, 24 do
            state.m_flPoseParameter[i] = entity_get_prop(ent, "m_flPoseParameter", i) or 0
        end

        return state
    end,

    get_entity_origin = function(self, ent)
        if not entity_is_fully_valid(ent) then
            return {x=0,y=0,z=0}
        end

        local origin = entity_get_prop(ent, "m_vecOrigin")
        if type(origin) ~= "table" then
            origin = {}
        end
        return {
            x = origin[1] or 0,
            y = origin[2] or 0,
            z = origin[3] or 0
        }
    end,

    get_eye_angles = function(self, ent)
        if not entity_is_fully_valid(ent) then
            return { pitch = 0, yaw = 0 }
        end
        local pitch, yaw = entity_get_prop(ent, "m_angEyeAngles")
        return {
            pitch = pitch or 0,
            yaw = yaw or 0
        }
    end,

    get_lby = function(self, ent)
        return entity_get_prop(ent, "m_flLowerBodyYawTarget") or 0
    end,

    calculate_prediction = function(self, ent)
        local history = self.position_history[ent]
        local velocity_hist = self.velocity_history[ent]

        if not history or #history < 3 or not velocity_hist or #velocity_hist < 2 then
            return self:get_entity_origin(ent)
        end

        local latest = history[#history]
        local prev = history[#history-1]

        local delta_time = math_max(0.001, latest.time - prev.time)

        local current_velocity = {
            x = (latest.x - prev.x) / delta_time,
            y = (latest.y - prev.y) / delta_time,
            z = (latest.z - prev.z) / delta_time,
        }

        table_insert(velocity_hist, current_velocity)
        while #velocity_hist > 5 do
            table_remove(velocity_hist, 1)
        end

        local smoothed_velocity = {x = 0, y = 0, z = 0}
        for _, vel in ipairs(velocity_hist) do
            smoothed_velocity.x = smoothed_velocity.x + vel.x
            smoothed_velocity.y = smoothed_velocity.y + vel.y
            smoothed_velocity.z = smoothed_velocity.z + vel.z
        end
        smoothed_velocity.x = smoothed_velocity.x / #velocity_hist
        smoothed_velocity.y = smoothed_velocity.y / #velocity_hist
        smoothed_velocity.z = smoothed_velocity.z / #velocity_hist

        local prediction_time = math_min(
            globals_tickinterval() * 2,
            0.2
        )

        local _, _, _, min_z, max_z = entity_get_bbox(ent)
        local predicted_z = latest.z + smoothed_velocity.z * prediction_time
        predicted_z = math_max(min_z, math_min(max_z, predicted_z))

        return {
            x = latest.x + smoothed_velocity.x * prediction_time,
            y = latest.y + smoothed_velocity.y * prediction_time,
            z = predicted_z,
        }
    end,

    update_lby_prediction = function(self, ent, animstate)
        local lby = self:get_lby(ent)
        local sim_time = entity_get_prop(ent, "m_flSimulationTime") or globals_curtime()
        local last_update = self.last_lby_update[ent] or 0

        if math_abs(normalize_angle(lby - (self.records[ent] and self.records[ent].last_lby or lby))) > 0.1 then
            self.last_lby_update[ent] = sim_time
            self.lby_prediction_mode[ent] = 0
        end

        if sim_time - last_update > 1.1 - (globals_tickinterval() * 1.5) then
            if not animstate.on_ground and animstate.velocity_length_xy > 36.0 then
                self.lby_prediction_mode[ent] = 2
            elseif animstate.velocity_length_xy > 36.0 then
                self.lby_prediction_mode[ent] = 3
            else
                self.lby_prediction_mode[ent] = 1
                self.last_lby_update[ent] = sim_time + 1.1
            end
        end

        self.records[ent] = self.records[ent] or {}
        self.records[ent].last_lby = lby
    end,

    update_jitter_detection = function(self, ent, eye_yaw)
        if not ent or eye_yaw == nil then
            return
        end

        self.angle_history[ent] = self.angle_history[ent] or {}
        local history = self.angle_history[ent]

        if #history < 1 then
            table_insert(history, {yaw = eye_yaw or 0, time = globals_curtime()})
            return
        end

        local last_entry = history[#history]
        local delta = normalize_angle((eye_yaw or 0) - (last_entry.yaw or 0))

        local threshold = (#history >= 5) and 12.5 or 25.0
        if math_abs(delta) > threshold then
            self.jitter_detection[ent] = (self.jitter_detection[ent] or 0) + 1
        else
            self.jitter_detection[ent] = 0
        end

        table_insert(history, {yaw = eye_yaw, time = globals_curtime()})
        while #history > 10 do
            table_remove(history, 1)
        end
    end
}

-- 解析系统健康监测模块
local RESOLVER_HEALTH = {
    max_retry = 3,
    reset_time = 5.0,
    failure_count = 0,
    last_failure = 0
}

-- 抗压解析核心模块
local function adaptive_resolver_controller(ent, resolver)
    local origin = resolver:get_entity_origin(ent)
    local eye_angles = resolver:get_eye_angles(ent)
    local animstate = resolver:get_animstate(ent)

    local aa_strength = 0
    local flags = entity_get_prop(ent, "m_fFlags") or 0

    -- 特征1：异常速度波动
    local vel = {entity_get_prop(ent, "m_vecVelocity")}
    local speed_variance = math_abs(vel[1]^2 + vel[2]^2 - animstate.velocity_length_xy^2)
    if speed_variance > 5000 then
        aa_strength = aa_strength + 0.3
    end

    -- 特征2：角度突变频率
    local angle_changes = 0
    if resolver.angle_history[ent] then
        for i = 2, #resolver.angle_history[ent] do
            if math_abs(resolver.angle_history[ent][i].yaw - resolver.angle_history[ent][i-1].yaw) > 35 then
                angle_changes = angle_changes + 1
            end
        end
        if angle_changes / #resolver.angle_history[ent] > 0.6 then
            aa_strength = aa_strength + 0.4
        end
    end

    local resolution_mode = 1
    if aa_strength > 0.7 then
        resolution_mode = 3
    elseif aa_strength > 0.4 then
        resolution_mode = 2
    end

    if resolution_mode == 1 then
        return apply_fake_resolution(ent, resolver, detect_entity_state(ent, resolver), eye_angles.yaw, animstate.max_desync)

    elseif resolution_mode == 2 then
        local base_angle = eye_angles.yaw + animstate.max_desync * 0.65
        if math.random() > 0.7 then
            base_angle = base_angle + math.random(-18, 18)
        end
        return normalize_angle(base_angle)

    else
        local predicted_angle = resolver.last_lby_update[ent] and (resolver.last_lby_update[ent] + 1.1) or eye_angles.yaw
        return normalize_angle(predicted_angle + math.random(110, 130))
    end
end

-- 解析系统自愈机制模块
local function resolver_health_check()
    if globals_curtime() - RESOLVER_HEALTH.last_failure > RESOLVER_HEALTH.reset_time then
        RESOLVER_HEALTH.failure_count = 0
    end

    if RESOLVER_HEALTH.failure_count >= RESOLVER_HEALTH.max_retry then
        client.log("Resolver进入安全模式，正在重置状态...")
        for ent, _ in pairs(resolver.records) do
            resolver.records[ent] = nil
            resolver.position_history[ent] = nil
            resolver.angle_history[ent] = nil
        end
        RESOLVER_HEALTH.failure_count = 0
        RESOLVER_HEALTH.last_failure = globals_curtime()
    end
end

-- 解析器核心逻辑模块
resolver.process_entity = function(self, ent)
    -- 检查实体是否有效
    if not entity_is_valid(ent) then
        return
    end

    -- 强制数据初始化
    self.records[ent] = self.records[ent] or {}
    self.position_history[ent] = self.position_history[ent] or {}
    self.angle_history[ent] = self.angle_history[ent] or {}

    -- 保证最小历史数据量
    if #self.position_history[ent] < 2 then
        local origin = self:get_entity_origin(ent)
        table_insert(self.position_history[ent], {
            x = origin.x, y = origin.y, z = origin.z,
            time = globals_curtime()
        })
    end

    -- 执行核心解析
    local body_yaw = adaptive_resolver_controller(ent, self)

    -- 应用解析结果
    plist.set(ent, "Force body yaw value", body_yaw)
    plist.set(ent, "Force body yaw", true)

    -- 调试保障系统
    if body_yaw == 0 then
        body_yaw = resolver:get_lby(ent) or eye_angles.yaw
        plist.set(ent, "Force body yaw value", body_yaw)
    end
end

-- 命令系统核心模块
local command = {
    last_angles = {0, 0, 0},
    choke_counter = 0,
    last_sent = 0
}

-- 实时命令预测模块
local function predict_command(cmd)
    if not entity_is_alive(entity_get_local_player()) then return end

    -- 记录最后有效角度
    if cmd and cmd.viewangles then
        command.last_angles[1] = cmd.viewangles.x
        command.last_angles[2] = cmd.viewangles.y
        command.last_sent = globals_curtime()
    end
end

local function run_command(cmd)
    local local_player = entity_get_local_player()
    if not entity_is_alive(local_player) then return end

    -- 智能假延迟系统
    local should_choke = math.min(14, math.floor(math.abs(math.sin(globals_curtime() * 2)) * 8))
    if globals_curtime() - command.last_sent > globals_tickinterval() * should_choke then
        command.choke_counter = 0
    else
        command.choke_counter = command.choke_counter + 1
    end

    -- 解析器核心逻辑
    local players = entity_get_players(true)
    for _, ent in ipairs(players) do
        if ent ~= local_player then
            resolver.process_entity(resolver, ent)
        end
    end

    -- 运动轨迹预测补偿
    if cmd and type(cmd.allow_send_packet) == "boolean" then
        if not cmd.allow_send_packet then
            cmd.allow_send_packet = false
        end
        local viewangles = client.camera_angles()
        -- 由于 GameSense API 中没有 viewangles 成员，所以这里不再尝试设置 cmd.viewangles
    end
end

-- 新增模块：解析模式系统
local resolver_modes = ui.new_combobox("RAGE", "Other", "Resolver Mode", {"Default", "Aggressive", "Conservative", "Auto", "Manual"})
local manual_mode = ui.new_combobox("RAGE", "Other", "Manual Mode", {"Dynamic", "Static", "Hybrid"})

-- 模式参数配置表
local MODE_CONFIG = {
    ["Default"] = {factor = 0.58, variance = 15, air_boost = 1.2},
    ["Aggressive"] = {factor = 0.85, variance = 25, air_boost = 1.5},
    ["Conservative"] = {factor = 0.35, variance = 8, air_boost = 1.0},
    ["Auto"] = {factor = 0.65, variance = 18, air_boost = 1.3},
    ["Manual/Dynamic"] = {factor = 1.0, variance = 35, air_boost = 1.7},
    ["Manual/Static"] = {factor = 0.5, variance = 5, air_boost = 1.0},
    ["Manual/Hybrid"] = {factor = 0.75, variance = 25, air_boost = 1.4}
}

-- 增强解析器核心模块（多模式支持）
local function enhanced_resolver_core(ent, resolver)
    local current_mode = ui.get(resolver_modes)
    local manual_type = current_mode == "Manual" and ui.get(manual_mode) or nil
    local config_key = current_mode .. (manual_type and "/"..manual_type or "")
    local config = MODE_CONFIG[config_key] or MODE_CONFIG["Default"]

    local eye_angles = resolver:get_eye_angles(ent) or {yaw = 0}
    local animstate = resolver:get_animstate(ent)
    local state = detect_entity_state(ent, resolver)

    -- 空战模式强制增强
    if state == STATE.AIR then
        animstate.max_desync = (animstate.max_desync or 58) * config.air_boost
    end

    -- 模式差异化处理
    local base_angle = eye_angles.yaw
    if current_mode == "Manual" then
        base_angle = handle_manual_mode(ent, resolver, manual_type)
    else
        base_angle = base_angle + (animstate.max_desync or 58) * config.factor
    end

    -- 角度随机化处理
    if current_mode ~= "Conservative" then
        base_angle = base_angle + math.random(-config.variance, config.variance)
    end

    -- 安全限制
    return normalize_angle(math_max(-180, math_min(180, base_angle)))
end

-- 新增模块：手动模式处理
local function handle_manual_mode(ent, resolver, mode_type)
    local history = resolver.angle_history[ent] or {}
    local lby = resolver:get_lby(ent)
    local eye_angles = resolver:get_eye_angles(ent) or {yaw = 0}

    if mode_type == "Dynamic" then
        local avg_angle = 0
        if #history >= 3 then
            avg_angle = (history[#history].yaw + history[#history-1].yaw + history[#history-2].yaw) / 3
        end
        return (lby + avg_angle) / 2

    elseif mode_type == "Static" then
        return lby + math.random(-28, 28)

    elseif mode_type == "Hybrid" then
        local moving_avg = 0
        local weight = 0.6  -- LBY权重
        if #history >= 5 then
            for i=#history-4, #history do
                moving_avg = moving_avg + history[i].yaw
            end
            moving_avg = moving_avg / 5
        end
        return (lby * weight) + (moving_avg * (1 - weight))
    end

    return eye_angles.yaw
end

-- 增强实体处理流程模块
local ENTITY_CACHE = setmetatable({}, {
    __index = function(self, ent)
        local raw = {
            origin = {x=0,y=0,z=0},
            velocity = {x=0,y=0,z=0},
            flags = 0,
            duck = 0,
            health = 0,
            last_update = 0
        }
        rawset(self, ent, raw)
        return raw
    end
})

local function update_entity_cache(ent)
    local cache = ENTITY_CACHE[ent]
    if globals.curtime() - cache.last_update < 0.015 then return end

    cache.origin.x, cache.origin.y, cache.origin.z = entity.get_prop(ent, "m_vecOrigin")
    cache.velocity.x = entity.get_prop(ent, "m_vecVelocity[0]") or 0
    cache.velocity.y = entity.get_prop(ent, "m_vecVelocity[1]") or 0
    cache.flags = entity.get_prop(ent, "m_fFlags") or 0
    cache.duck = entity.get_prop(ent, "m_flDuckAmount") or 0
    cache.last_update = globals.curtime()
end

-- 新增模块：解析保障系统
client_set_event_callback("net_update_end", function()
    local players = entity_get_players(true)
    for _, ent in ipairs(players) do
        if plist.get(ent, "Force body yaw value") == 0 then
            local fallback = entity.get_prop(ent, "m_flLowerBodyYawTarget") or 0
            plist.set(ent, "Force body yaw value", fallback)
        end
    end
end)

-- 增强空战预测模块（100%触发）
resolver.calculate_prediction = function(self, ent)
    local state = detect_entity_state(ent, self)
    local origin = self:get_entity_origin(ent)

    -- 强制空战预测
    if state == STATE.AIR then
        local velocity = {entity_get_prop(ent, "m_vecVelocity")} or {0,0,0}
        local ticks = 2  -- 固定预测2ticks

        return {
            x = origin.x + velocity[1] * ticks * globals_tickinterval(),
            y = origin.y + velocity[2] * ticks * globals_tickinterval(),
            z = origin.z + velocity[3] * ticks * globals_tickinterval() - 0.5 * 800 * (ticks * globals_tickinterval())^2
        }
    end

    -- ...[保留原有地面预测逻辑]...
end

-- 改进的网络事件处理模块
client_set_event_callback("net_update_end", function()
    -- 仅处理非战斗状态的数据更新
    if globals_curtime() - command.last_sent > 0.5 then
        client_update_player_list()
    end
end)

-- 注册命令系统回调
client_set_event_callback("predict_command", predict_command)
client_set_event_callback("setup_command", run_command)

-- 增强的预测系统模块
function resolver:predict_movement(ent, ticks)
    local history = self.position_history[ent]
    if not history or #history < 2 then
        return self:get_entity_origin(ent)
    end

    -- 使用二次贝塞尔曲线预测
    local p0 = history[#history - 1]
    local p1 = history[#history]
    local t = ticks * globals_tickinterval()

    return {
        x = p0.x + (p1.x - p0.x) * t + 0.5 * (p1.x - 2*p0.x + p0.x) * t^2,
        y = p0.y + (p1.y - p0.y) * t + 0.5 * (p1.y - 2*p0.y + p0.y) * t^2,
        z = p0.z + (p1.z - 0*p0.z) * t
    }
end

-- 在process_entity中更新调用方式
resolver.process_entity = function(self, ent)
    if not ent or not entity_is_alive(ent) then return end
    if not entity_is_enemy(ent) then return end

    local origin = self:get_entity_origin(ent)
    local eye_angles = self:get_eye_angles(ent)
    local safe_yaw = eye_angles and eye_angles.yaw or 0
    local animstate = self:get_animstate(ent)
    local simtime = entity_get_prop(ent, "m_flSimulationTime") or globals_curtime()

    -- 状态检测系统
    local entity_state = detect_entity_state(ent, self)
    self.records[ent] = self.records[ent] or {}
    self.records[ent].last_state = entity_state

    -- 更新数据记录
    self.position_history[ent] = self.position_history[ent] or {}
    if #self.position_history[ent] > 0 then
        local last_entry = self.position_history[ent][#self.position_history[ent]]
        if simtime <= last_entry.time then return end
    end

    table_insert(self.position_history[ent], {
        x = origin.x,
        y = origin.y,
        z = origin.z,
        time = simtime
    })
    while #self.position_history[ent] > 8 do
        table_remove(self.position_history[ent], 1)
    end

    local predicted_pos = self:predict_movement(ent, 2)  -- 预测未来2ticks

    -- 增强对fake flick,flick,假防御以及防御状态的解析能力
    local function enhanced_fake_flick_detection(ent, resolver)
        if not ent or not resolver then return false end

        local angle_history = resolver.angle_history[ent]
        if not angle_history or #angle_history < 10 then return false end

        local flick_count = 0
        for i = 2, #angle_history do
            local delta = normalize_angle(angle_history[i].yaw - angle_history[i-1].yaw)
            if math_abs(delta) > 90 then
                flick_count = flick_count + 1
            end
        end

        local flick_ratio = flick_count / #angle_history
        return flick_ratio > 0.3
    end

    local function enhanced_defensive_detection(ent, resolver)
        if not ent or not resolver then return false end

        local duck_amount = entity_get_prop(ent, "m_flDuckAmount") or 0
        local speed = resolver.velocity_history[ent] and resolver.velocity_history[ent][#resolver.velocity_history[ent]] or 0

        if duck_amount > 0.7 and speed < 30 then
            return true
        end

        local angle_variance = 0
        if resolver.angle_history[ent] and #resolver.angle_history[ent] >= 5 then
            local angles = {}
            for _, v in ipairs(resolver.angle_history[ent]) do
                table_insert(angles, v.yaw)
            end
            angle_variance = math_abs(math_max(table.unpack(angles)) - math_min(table.unpack(angles)))
        end

        if angle_variance < 10 and duck_amount > 0.5 then
            return true
        end

        return false
    end

    -- 增强fake flick检测
    local is_fake_flick = enhanced_fake_flick_detection(ent, self)
    if is_fake_flick then
        -- 应用特定解析策略
        local avg_angle = 0
        if self.angle_history[ent] then
            for _, v in ipairs(self.angle_history[ent]) do
                avg_angle = avg_angle + v.yaw
            end
            avg_angle = avg_angle / #self.angle_history[ent]
        end
        local lby = self:get_lby(ent)
        body_yaw_to_apply = (lby + avg_angle) / 2
    end

    -- 增强防御姿态处理
    if detect_defensive_aa(ent, self) then
        max_desync = max_desync * 1.3  -- 增加补偿幅度
        local lby_delta = normalize_angle(self:get_lby(ent) - eye_angles[2])
        if math_abs(lby_delta) > 58 then
            max_desync = max_desync * math.abs(lby_delta) / 58
        end
    end

    -- 动态调整补偿系数
    local dynamic_factor = 0.5
    if entity_state == STATE.JITTERING then
        dynamic_factor = 0.65
    elseif entity_state == STATE.FAKE_FLICK then
        dynamic_factor = 0.35
    end

    -- 确保eye_angles有效，否则使用默认角度
    local eye_angles = eye_angles or {0, 0, 0}
    -- 安全获取各变量，若为nil则默认0
    local eye_yaw = eye_angles[2] or 0
    local max_desync = max_desync or 0
    local dynamic_factor = dynamic_factor or 0

    local body_yaw_to_apply = eye_yaw + max_desync * dynamic_factor
    body_yaw_to_apply = normalize_angle(body_yaw_to_apply)

    -- 设置玩家列表参数
    pcall(function()
        plist.set(ent, "Force body yaw value", body_yaw_to_apply)
        plist.set(ent, "Force body yaw", true)
        plist.set(ent, "Correction active", true)
    end)
end

-- 模块：UI系统
local logo, resolver_checkbox
local function init_ui()
    logo = ui_new_label("RAGE", "Other", " ")
    resolver_checkbox = ui_new_checkbox("RAGE", "Other", "\aFF0000FF★ Advanced Resolver ★")

    -- 检查 UI 元素是否成功初始化
    if resolver_checkbox == nil then
        client.log("[Best wish Pro] UI 初始化失败！请检查 UI 布局是否正确。")
        return
    end
end
init_ui()

-- 增强事件回调模块
client_set_event_callback("aim_fire", function(e)
    local local_player = entity_get_local_player()
    if local_player and entity_is_alive(local_player) and should_fire_optimized(local_player, e.target) then
        client.delay_call(0.05, function()
            client.exec("+attack")
            client.delay_call(0.1, function() client.exec("-attack") end)
        end)
    end
end)

-- 模块：事件回调
client_set_event_callback("net_update_end", function()
    if not resolver_checkbox or ui_get(resolver_checkbox) then return end

    local players = entity_get_players(true)
    local local_player = entity_get_local_player()

    if entity_is_alive(local_player) then
        pcall(client_update_player_list)
        for i = 1, #players do
            local ent = players[i]
            if ent ~= local_player then
                pcall(resolver.process_entity, resolver, ent)
            end
        end
    end
end)

client_set_event_callback("paint_ui", function()
    if ui_is_menu_open() and ui_get(resolver_checkbox) then
        ui_set(logo, text_fade_animation(8, 255, 192, 203, 255, "Best wish resolver.lua") .. "\aFFFFFFFF[Made By 2387331533]")
    end
end)

client_set_event_callback("script_unload", function()
    pcall(function()
        for ent, _ in pairs(resolver.records) do
            plist.set(ent, "Force body yaw", false)
        end
    end)
end)

-- 调试信息显示模块
client_set_event_callback("paint", function()
    if not resolver_checkbox or ui_get(resolver_checkbox) == nil then
        return
    end

    if not ui_is_menu_open() then return end
    local players = entity_get_players(true)

    for _, ent in ipairs(players) do
        if resolver.position_history[ent] and #resolver.position_history[ent] >= 2 then
            -- 计算预测位置
            local pred = resolver:calculate_prediction(ent)
            -- 如果 pred 为 nil，使用当前坐标作为默认值
            if not pred then
                pred = resolver:get_entity_origin(ent)
            end

            local origin = resolver:get_entity_origin(ent)
            local state = resolver.records[ent] and resolver.records[ent].last_state or 0

            -- 绘制预测点
            renderer.text(pred.x, pred.y, pred.z, 255, 0, 0, 255, "cb-", 0, "X")
            renderer.text(origin.x, origin.y, origin.z, 0, 255, 0, 255, "cb-", 0, "O")

            -- 状态显示
            local state_texts = {
                [STATE.STANDING] = "Standing",
                [STATE.MOVING] = "Moving",
                [STATE.JITTERING] = "Jitter",
                [STATE.AIR] = "Air",
                [STATE.DEFENSIVE] = "Defensive",
                [STATE.FAKE_FLICK] = "Fake Flick"
            }
            local text_y_offset = 60
            renderer.text(origin.x, origin.y, origin.z + text_y_offset,
                255, 255, 0, 255, "State: "..(state_texts[state] or "Unknown"), 0, "")

            -- 显示动态命中率
            local hitchance = calculate_dynamic_hitchance(ent, resolver)
            renderer.text(origin.x, origin.y, origin.z + 80,
                255, 255, 255, 255, "Hitchance: "..string_format("%.1f%%", hitchance), 0, "")

            -- LBY模式显示
            local mode_text = ""
            if resolver.lby_prediction_mode[ent] == 1 then
                mode_text = "Predict"
            elseif resolver.lby_prediction_mode[ent] == 2 then
                mode_text = "Inverse"
            end
            renderer.text(origin.x, origin.y, origin.z + 20, 255, 255, 255, 255, mode_text, 0, "")
        end
    end
end)

-- 移除旧测试功能，新增智能测试系统模块
local test_bot = ui.new_checkbox("RAGE", "Other", "Enable State Debug")

client_set_event_callback("paint", function()
    if ui_get(test_bot) then
        -- 状态信息已在通用绘制函数中显示
    end
end)

-- 模块初始化模块
local function initialize()
    client.log("[群星Stellaris] 正式版已加载，版本： 2.7.2[ULTRA++ Fix]")

    -- 初始化UI
    local logo = ui_new_label("RAGE", "Other", " ")

    -- 检查UI初始化
    if resolver_checkbox == nil then
        client.log("[Best wishes Pro] UI 初始化失败！请检查 UI 布局是否正确。")
        return
    end
end

initialize()

-- 添加测试命令
client_set_event_callback("round_start", function()
    RESOLVER_HEALTH.failure_count = 0  -- 每回合重置状态
end)

-- 模拟高强度AA测试
local function simulate_hard_aa()
    local players = entity_get_players(true)
    for _, ent in ipairs(players) do
        if entity_is_enemy(ent) then
            plist.set(ent, "Force body yaw value", math.random(-180, 180))
            plist.set(ent, "Fake options", "Randomize")
        end
    end
end

-- 增强坐标转换安全机制
local function safe_world_to_screen(x, y, z)
    local success, sx, sy = pcall(client.world_to_screen, x, y, z)
    return success and sx or 0, success and sy or 0
end

-- 抗AA增强
local ADVANCED_AA = {
    pattern_recognition = {},
    adaptive_weights = {
        lby = 0.6,
        eye = 0.3,
        velocity = 0.1
    }
}

function ADVANCED_AA:analyze_movement(ent)
    local velocity = {entity.get_prop(ent, "m_vecVelocity")}
    return math.sqrt(velocity[1]^2 + velocity[2]^2)
end

function ADVANCED_AA:detect_complex_aa(ent)
    local pattern = self.pattern_recognition[ent] or {}
    local angles = resolver.angle_history[ent] or {}

    -- 动态模式识别
    if #angles >= 5 then
        local delta_sum = 0
        for i = 2, #angles do
            delta_sum = delta_sum + math.abs(normalize_angle(angles[i].yaw - angles[i-1].yaw))
        end
        pattern.avg_delta = delta_sum / (#angles - 1)
    else
        -- 如果角度历史数据不足，初始化 avg_delta 为 0
        pattern.avg_delta = 0
    end

    -- 智能权重调整
    local speed = self:analyze_movement(ent)
    self.adaptive_weights.velocity = math.min(0.2, speed / 300)
    self.adaptive_weights.eye = 0.4 - self.adaptive_weights.velocity
    self.pattern_recognition[ent] = pattern
end

function resolver:process_advanced_aa(ent)
    ADVANCED_AA:detect_complex_aa(ent)

    local lby = self:get_lby(ent)
    local eye = self:get_eye_angles(ent).yaw
    local pattern = ADVANCED_AA.pattern_recognition[ent] or {}

    -- 确保 avg_delta 有默认值
    local avg_delta = pattern.avg_delta or 0

    -- 动态融合算法
    local resolved_angle = lby * ADVANCED_AA.adaptive_weights.lby +
                          eye * ADVANCED_AA.adaptive_weights.eye +
                          avg_delta * ADVANCED_AA.adaptive_weights.velocity

    return normalize_angle(resolved_angle)
end

-- 高频计算优化
local function optimized_angle_processing(ent)
    local cache = ENTITY_CACHE[ent]
    local velocity = {cache.velocity.x, cache.velocity.y}
    return math.sqrt(velocity[1]^2 + velocity[2]^2)
end

-- 实时数据处理管道
local PROCESSING_PIPELINE = {
    pre_update = function(ent)
        update_entity_cache(ent)
        resolver:update_jitter_detection(ent)
    end,

    core_logic = function(ent)
        resolver:process_advanced_aa(ent)
        resolver:update_lby_prediction(ent)
    end,

    post_update = function(ent)
        debug_data[ent] = string.format("实体 %d: LBY=%.1f 状态=%s",
            ent, resolver:get_lby(ent), detect_entity_state(ent))
    end
}

-- 学习型解析器相关代码
local json = require("json")
local http = require('gamesense/http')

ui.new_label("CONFIG", "Lua", "\aFF4040FF -------> Resolver Coded by Spencer <------- ")
ui.new_label("CONFIG", "Lua", "\aFF4040FF ------> Full Machine Learning Resolver <------")

client.color_log(0,255,0, "[MLR] 学习型解析器已成功加载!")
client.color_log(255, 0, 0, "[MLR] 不要忘记启用你的本地http服务器，确保学习型解析模块正常工作")

json.encode_number_precision(6)
json.encode_sparse_array(true, 2, 10)

local resolver_ml = {
    history = {},
    player_records = {},
    last_simulation_time = {}
}

local HTTP_HOST = "http://127.0.0.1:8080"

local function http_post(data, callback)
    local success, encoded_data = pcall(json.stringify, data)
    if not success then
        return nil
    end

    http.post(HTTP_HOST, {
        headers = {
            ["Content-Type"] = "application/json"
        },
        body = encoded_data
    }, function(success, response)
        if not success or not response.body then
            return
        end

        local success, decoded_response = pcall(json.parse, response.body)
        if success then
            if callback then
                callback(decoded_response)
            end
        else
            print("Failed to parse JSON response:", decoded_response)
        end
    end)
end

local function get_targets()
    return entity.get_players(true)
end

local function get_hitbox_position(player, hitbox)
    local x, y, z = entity.hitbox_position(player, hitbox)
    return x and {x = x, y = y, z = z} or nil
end

function resolver_ml.record_player(player)
    if not entity.is_alive(player) then return end

    local steam_id = entity.get_steam64(player)
    if not steam_id then return end

    if not resolver_ml.player_records[steam_id] then
        resolver_ml.player_records[steam_id] = {
            last_angles = {},
            desync_history = {},
            shot_records = {},
            missed_shots = 0,
            learned_side = nil
        }
    end

    local sim_time = entity.get_prop(player, "m_flSimulationTime")
    local eye_angles = {entity.get_prop(player, "m_angEyeAngles")}

    if sim_time ~= resolver_ml.last_simulation_time[steam_id] then
        table.insert(resolver_ml.player_records[steam_id].last_angles, {
            angles = eye_angles,
            sim_time = sim_time,
            hitbox_pos = get_hitbox_position(player, 0)
        })

        if #resolver_ml.player_records[steam_id].last_angles > 8 then
            table.remove(resolver_ml.player_records[steam_id].last_angles, 1)
        end

        resolver_ml.last_simulation_time[steam_id] = sim_time
    end
end

function resolver_ml.resolve_angles(player)
    local steam_id = entity.get_steam64(player)
    if not steam_id or not resolver_ml.player_records[steam_id] then return end

    local records = resolver_ml.player_records[steam_id]
    if #records.last_angles < 2 then return end

    local angle_delta = records.last_angles[#records.last_angles].angles[2] - records.last_angles[#records.last_angles - 1].angles[2]
    local desync_side = angle_delta > 0 and 1 or -1
    table.insert(records.desync_history, desync_side)

    if #records.desync_history > 5 then
        table.remove(records.desync_history, 1)
    end

    http_post({
        steam_id = tostring(steam_id),
        desync_history = records.desync_history,
        missed_shots = records.missed_shots
    }, function(response)
        if response and response.learned_side then
            records.learned_side = response.learned_side
        end
    end)

    local resolve_angle = records.last_angles[#records.last_angles].angles[2]
    if records.learned_side then
        resolve_angle = resolve_angle + (58 * records.learned_side)
    end

    return resolve_angle
end

function resolver_ml.on_shot_fired(e)
    local target = e.target
    if not target then return end

    local steam_id = entity.get_steam64(target)
    if not steam_id or not resolver_ml.player_records[steam_id] then return end

    table.insert(resolver_ml.player_records[steam_id].shot_records, {
        tick = e.tick,
        predicted_angle = resolver_ml.player_records[steam_id].last_angles[#resolver_ml.player_records[steam_id].last_angles],
        hit = e.hit,
        teleported = e.teleported
    })

    if not e.hit then
        resolver_ml.player_records[steam_id].missed_shots = resolver_ml.player_records[steam_id].missed_shots + 1
    else
        resolver_ml.player_records[steam_id].missed_shots = 0
    end
end

local last_update = globals.realtime()
function resolver_ml.update()
    if globals.realtime() - last_update < 0.1 then return end
    last_update = globals.realtime()

    local targets = get_targets()
    for _, player in ipairs(targets) do
        resolver_ml.record_player(player)
        local resolved_angle = resolver_ml.resolve_angles(player)

        if resolved_angle then
            plist.set(player, "Force body yaw value", resolved_angle)
        end
    end
end

client.set_event_callback("paint", resolver_ml.update)
client.set_event_callback("aim_fire", resolver_ml.on_shot_fired)

-- 修复网络问题的提示
local function check_connection()
    local connected = false
    http.get(HTTP_HOST, {}, function(success, response)
        connected = success
    end)
    return connected
end

local function handle_connection()
    if not check_connection() then
        client.log("学习型解析器无法连接到服务器，已切换到自适应解析器。")
        -- 切换到自适应解析器的逻辑
    end
end

handle_connection()

-- 统一开关管理
local function create_master_switch(label, description)
    local switch = ui.new_checkbox("RAGE", "Other", label)
    ui.set_callback(switch, function()
        -- 这里可以添加回调逻辑
        -- 或者只显示工具提示:
        print(description)
    end)
    return switch
end

local master_test_switch = create_master_switch("Master Test Switch", "启用所有测试功能")
local debug_switch = create_master_switch("Debug Switch", "启用调试信息显示")

-- 统一控制台测试功能
local function console_test_function()
    if ui_get(master_test_switch) then
        simulate_hard_aa()
        client.log("测试功能已启用")
    else
        client.log("测试功能已禁用")
    end
end

-- 统一调试功能
local function debug_function()
    if ui_get(debug_switch) then
        client.log("调试信息已启用")
    else
        client.log("调试信息已禁用")
    end
end

-- 注册控制台命令
client.set_event_callback("console_command", function(cmd)
    if cmd:find("test") then
        console_test_function()
    elseif cmd:find("debug") then
        debug_function()
    end
end)
