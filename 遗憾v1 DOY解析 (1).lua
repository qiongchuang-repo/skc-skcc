-- 载入 Gamesense UI API
local ui_enable_enemy_detection = ui.new_checkbox("Misc", "Settings", "Regret parser")

-- 解析部位选项
local ui_hitbox_group = ui.new_label("Misc", "Settings", "解析部位器")
local ui_hitbox_head = ui.new_checkbox("Misc", "Settings", "Head")
local ui_hitbox_chest = ui.new_checkbox("Misc", "Settings", "Chest")
local ui_hitbox_stomach = ui.new_checkbox("Misc", "Settings", "Stomach")
local ui_hitbox_arms = ui.new_checkbox("Misc", "Settings", "Arms")
local ui_hitbox_legs = ui.new_checkbox("Misc", "Settings", "Legs")
local ui_hitbox_feet = ui.new_checkbox("Misc", "Settings", "Feet")

-- UI 其他选项
local ui_display_distance = ui.new_checkbox("Misc", "Settings", "显示敌人距离")
local ui_highlight_visible = ui.new_checkbox("Misc", "Settings", "高亮可见敌人")

-- 获取选中的解析部位
local function get_selected_hitboxes()
    local hitboxes = {}
    if ui.get(ui_hitbox_head) then table.insert(hitboxes, 0) end     -- 头部
    if ui.get(ui_hitbox_chest) then table.insert(hitboxes, 2) end    -- 胸部
    if ui.get(ui_hitbox_stomach) then table.insert(hitboxes, 3) end  -- 腹部
    if ui.get(ui_hitbox_arms) then table.insert(hitboxes, 4) end     -- 手臂
    if ui.get(ui_hitbox_legs) then table.insert(hitboxes, 5) end     -- 腿部
    if ui.get(ui_hitbox_feet) then table.insert(hitboxes, 6) end     -- 脚部
    return hitboxes
end

-- 计算两点之间的距离
local function get_distance(x1, y1, z1, x2, y2, z2)
    return math.sqrt((x2 - x1)^2 + (y2 - y1)^2 + (z2 - z1)^2)
end

-- 检测敌人可见的部位
local function get_visible_hitboxes(enemy)
    local visible_hitboxes = {}
    local hitboxes = get_selected_hitboxes()

    for _, hitbox in ipairs(hitboxes) do
        local cx, cy, cz = entity.hitbox_position(enemy, hitbox)
        if cx and cy and cz and client.visible(cx, cy, cz) then
            table.insert(visible_hitboxes, hitbox)
        end
    end
    return visible_hitboxes
end

-- 检测敌人是否开枪
local function is_enemy_shooting(enemy)
    local weapon = entity.get_prop(enemy, "m_hActiveWeapon")
    if not weapon then return false end
    local shots_fired = entity.get_prop(enemy, "m_iShotsFired") or 0
    return shots_fired > 0
end

-- 计算命中率（优化逻辑）
local function calculate_hit_chance(local_player, enemy, distance)
    local base_hit_chance = 85 -- 基础命中率

    -- 相对速度影响
    local enemy_speed = entity.get_prop(enemy, "m_vecVelocity") or 0
    local local_speed = entity.get_prop(local_player, "m_vecVelocity") or 0
    local relative_speed = math.abs(enemy_speed - local_speed) / 300  -- 归一化，300为经验值

    -- 距离影响（距离越远，命中率降低越多）
    local distance_penalty = math.min(distance / 800, 15) -- 最大惩罚 15%

    -- 武器扩散影响（模拟子弹扩散）
    local spread_penalty = math.random(5, 10) -- 模拟扩散影响

    -- 计算最终命中率
    local final_hit_chance = base_hit_chance - (relative_speed * 20) - distance_penalty - spread_penalty
    return math.max(0, math.min(100, final_hit_chance)) -- 确保命中率在 0-100 之间
end

-- 解析所有敌人
local function parse_enemies()
    if not ui.get(ui_enable_enemy_detection) then return end

    local local_player = entity.get_local_player()
    if not local_player then return end

    local lx, ly, lz = entity.get_prop(local_player, "m_vecOrigin")
    local enemies = entity.get_players(true)

    for _, enemy in ipairs(enemies) do
        local ex, ey, ez = entity.get_prop(enemy, "m_vecOrigin")
        if ex and ey and ez then
            local distance = get_distance(lx, ly, lz, ex, ey, ez)
            local name = entity.get_player_name(enemy)
            local visible_hitboxes = get_visible_hitboxes(enemy)

            -- 使用增强的命中率逻辑
            local hit_chance = calculate_hit_chance(local_player, enemy, distance)

            -- 处理 UI 和绘制
            local screen_x, screen_y = client.screen_size()
            renderer.text(20, 100 + (_ * 15), 255, 255, 255, 255, "", 0, name .. " - 距离: " .. math.floor(distance) .. "m")

            if #visible_hitboxes > 0 then
                renderer.text(20, 120 + (_ * 15), 0, 255, 0, 255, "", 0, "可见部位: " .. #visible_hitboxes)
            else
                renderer.text(20, 120 + (_ * 15), 255, 255, 0, 255, "", 0, "未检测到可见部位")
            end

            if is_enemy_shooting(enemy) then
                renderer.text(20, 140 + (_ * 15), 255, 0, 0, 255, "", 0, "⚠ 敌人正在开枪！")
            end

            -- 显示命中率
            renderer.text(20, 160 + (_ * 15), 0, 255, 255, 255, "", 0, "命中率: " .. math.floor(hit_chance) .. "%")
        end
    end
end

client.set_event_callback("paint", parse_enemies)
