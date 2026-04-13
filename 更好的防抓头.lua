local reset_onshot = ui.new_checkbox("AA", "Fake lag", "Reset on-shot")
local reset_mode = ui.new_combobox("AA", "Fake lag", "\nMode", {"Break LC", "No Choke", "FL mode"})

local ref = {
	fl_enabled = ui.reference("AA", "Fake lag", "Enabled") ,
	fl_limit = ui.reference("AA", "Fake lag", "Limit"),
	fl_mode = ui.reference("AA", "Fake lag", "Amount"),
	fl_var = ui.reference("AA", "Fake lag", "Variance"),
	body_mode = ui.reference("AA", "Anti-aimbot angles", "Body yaw"),
	pitch = ui.reference("AA", "Anti-aimbot angles", "Pitch"),
	yaw = ui.reference("AA", "Anti-aimbot angles", "Yaw"),
	fakeduck = ui.reference("Rage", "Other", "Duck peek assist"),
	holdaim = ui.reference("Misc", "Settings", "sv_maxusrcmdprocessticks_holdaim")
}

client.set_event_callback("setup_command", function(cmd)
	local local_player = entity.get_local_player()
	local fakeduck = ui.reference("Rage", "Other", "Duck peek assist")

	if local_player == nil then
		return
	end

	local local_weapon = entity.get_prop(local_player, "m_hActiveWeapon")

	if not ui.get(reset_onshot) then
        return
	end

	if local_weapon then
		local last_shot_time = entity.get_prop(local_weapon, "m_fLastShotTime")
		
	    if last_shot_time == nil then 
			return
		end

		if ui.get(fakeduck) then
			return
		end

        local time_difference = globals.curtime() - last_shot_time

		   if time_difference <= 0.0413 then

		    if ui.get(reset_mode) == "Break LC" then
				ui.set(ref.fl_limit, 2)
				ui.set(ref.fl_var, 0)

	        elseif ui.get(reset_mode) == "No Choke" then
                cmd.no_choke = true
			
		    elseif ui.get(reset_mode) == "FL mode" then
				cmd.no_choke = 1
				cmd.allow_send_packet = 1
				ui.set(ref.fl_limit, 15)
                ui.set(ref.fl_mode, "Maximum")
			    ui.set(ref.fl_var, 2)
            end

        else
			cmd.no_choke = 0
			cmd.allow_send_packet = 1
			ui.set(ref.fl_enabled, true)
			ui.set(ref.fl_limit, 15)
			--ui.set(ref.fl_mode, "Maximum")
			ui.set(ref.fl_mode, "Fluctuate")
			ui.set(ref.fl_var, 2)
			ui.set(ref.holdaim, true)
			--ui.set(ref.body_mode, "Static")
			return
        end
	end
end)
