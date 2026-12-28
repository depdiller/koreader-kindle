-- Probe actual menu overflow thresholds, then inject a transient read
-- failure while a different window has a saved custom layout.
return function(press, get, saved, dialog, advance)
    local settings = G_reader_settings
    local getSetting = settings.readSetting
    local failed
    function settings:readSetting(key, ...)
        if not failed then
            failed = true
            error("simulated transient read failure")
        end
        return getSetting(self, key, ...)
    end
    press("apply")
    settings.readSetting = getSetting
    assert(failed and dialog().title:find("Could not read") and getSetting() == saved)
    press("back", "preview")
    if advance == 10 then assert(get("sample_copy"), "Copy moved into More before it had to") end
    press("edit")
end
