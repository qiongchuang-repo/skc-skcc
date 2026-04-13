client.set_event_callback('pre_render', function ()
	cvar.sv_party_mode:set_int(1)
end)