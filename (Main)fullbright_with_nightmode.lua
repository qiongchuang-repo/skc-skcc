local ui_new_checkbox = ui.new_checkbox
local ui_reference = ui.reference
local ui_set = ui.set
local ui_set_visible = ui.set_visible
local ui_get = ui.get
local cvar = client.set_cvar
local client_set_event_callback = client.set_event_callback

local brightnight = ui_new_checkbox("Lua","A","FullBright with NightMode")
local BrightnessA = ui_reference("Visuals", "Effects", "Brightness adjustment")

local function on_paint(ctx)
    local brightnightis = ui_get(brightnight)
    if brightnightis == true then
        cvar("mat_fullbright", 1)
        ui_set_visible(BrightnessA, false)
        ui_set(BrightnessA, "Night mode")
    elseif brightnightis == false then
        cvar("mat_fullbright", 0)
        ui_set_visible(BrightnessA, true)
    end
end
client_set_event_callback("paint", on_paint)