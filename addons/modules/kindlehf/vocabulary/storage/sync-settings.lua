local Font = require("ui/font")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local function show(owner, dialog)
    local windows = package.loaded.vocab_windows
    if windows then windows.show(owner, dialog) else UIManager:show(dialog) end
end

return function(ports)
    local settings, service = ports.settings, ports.service

    local function getSaveContextButton(self, close_menu)
        return {
            text = _("Save context"),
            checked_func = function() return settings.with_context ~= false end,
            callback = function()
                settings.with_context = settings.with_context == false
                ports.save()
                close_menu()
            end,
        }
    end

    local function chooseSyncServer(owner, on_confirm)
        local selector = service:new{}
        selector.onClose = function(this) UIManager:close(this) end
        selector.onConfirm = on_confirm
        show(owner, selector)
    end

    local function edit(owner, server)
        chooseSyncServer(owner, function(chosen)
            if ports.policy.changed(server, chosen) then service.removeLastSyncDB(ports.db.path) end
            settings.server = chosen
            ports.save()
        end)
    end

    local function serverButtons(owner, server, close)
        return { {
            {
                text = _("Delete"),
                callback = function()
                    settings.server = nil
                    ports.save()
                    service.removeLastSyncDB(ports.db.path)
                    close()
                end,
            },
            {
                text = _("Edit"),
                callback = function()
                    close()
                    edit(owner, server)
                end,
            },
            {
                text = _("Synchronize now"),
                callback = function()
                    close()
                    ports.sync(server, owner)
                end,
            },
        } }
    end

    local function showSyncSettings(self, close_menu)
        if close_menu then close_menu() end
        local server = settings.server
        if not server then
            chooseSyncServer(self, function(chosen)
                settings.server = chosen
                ports.save()
                ports.sync(chosen, self)
            end)
            return
        end

        local dialog
        local server_type = server.type == "dropbox" and " (Dropbox)" or " (WebDAV)"
        dialog = ports.ButtonDialog:new{
            title = T(_("Cloud storage:\n%1\n\nFolder path:\n%2\n\nSet up the same cloud folder on each device to sync across your devices."),
                      server.name .. " " .. server_type, service.getReadablePath(server)),
            info_face = Font:getFace("smallinfofont"),
            buttons = serverButtons(self, server, function() UIManager:close(dialog) end),
        }
        show(self, dialog)
    end

    return getSaveContextButton, showSyncSettings
end
