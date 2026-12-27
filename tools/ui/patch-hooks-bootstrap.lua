-- Runs in the late phase immediately before bundled patches.
local PluginLoader = require("pluginloader")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local userpatch = require("userpatch")
local lfs = require("libs/libkoreader-lfs")
local data_dir = require("datastorage"):getDataDir()
assert(data_dir == os.getenv("KO_HOME") and data_dir ~= lfs.currentdir(),
    "The audit must run with a profile outside the KOReader installation")

local trace = assert(io.open(assert(os.getenv("KINDLE_TEST_OUTPUT")) .. "/patch-hooks.tsv", "w"))
trace:setvbuf("no")
trace:write("event\tstage\towner\tdetail\n")
local audit = { stage = "book-a", registration = {}, calls = {}, created = {}, closed = {}, show = UIManager.show }
_G.KINDLE_PATCH_AUDIT = audit

function audit.record(event, owner, detail)
    trace:write(event, "\t", audit.stage, "\t", owner, "\t", detail, "\n")
end

function audit.finish()
    trace:close()
end

local register = userpatch.registerPatchPluginFunc
function userpatch.registerPatchPluginFunc(name, callback)
    local file = assert(debug.getinfo(callback, "S").source:match("([^/]+%.lua)$"))
    assert(not audit.registration[file], "Plugin callback was registered twice: " .. file)
    audit.registration[file] = name
    audit.record("register", name, file)
    return register(name, function(plugin)
        local stage = audit.calls[audit.stage]
        if not stage then
            stage = {}
            audit.calls[audit.stage] = stage
        end
        assert(plugin.name == name and not stage[file], "Callback reached wrong class or repeated")
        stage[file] = plugin
        audit.record("callback", name, file)
        return callback(plugin)
    end)
end

local create = PluginLoader.createPluginInstance
function PluginLoader:createPluginInstance(plugin, attr)
    local name = plugin.name
    if name ~= "vocabbuilder" and name ~= "koassistant" then
        return create(self, plugin, attr)
    end

    local own_constructor = rawget(plugin, "new")
    local constructor = plugin.new
    local calls = 0
    plugin.new = function(receiver, props)
        assert(receiver == plugin and props == attr, "The original constructor lost its class or arguments")
        calls = calls + 1
        return constructor(receiver, props)
    end
    local finished, valid, instance = pcall(create, self, plugin, attr)
    plugin.new = own_constructor
    if not finished then error(valid, 0) end
    assert(calls == 1 and valid and self:getPluginInstance(name) == instance, "Wrong original constructor result")
    local stage = audit.created[audit.stage] or {}
    audit.created[audit.stage] = stage
    assert(not stage[name], "Plugin was constructed twice for one owner")
    stage[name] = { instance = instance, class = plugin }
    audit.record("construct", name, "original-once")
    return valid, instance
end

local close_reader = ReaderUI.onClose
function ReaderUI:onClose(full_refresh)
    local count = audit.closed[self] or 0
    assert(count == 0, "ReaderUI:onClose reached the original twice")
    audit.closed[self] = count + 1
    audit.record("close", "reader", tostring(full_refresh))
    return close_reader(self, full_refresh)
end
