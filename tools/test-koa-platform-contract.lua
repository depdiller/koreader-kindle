-- Run from the repository root without KOReader, network or an API key.
package.path = "addons/plugins/koassistant.koplugin/?.lua;" .. package.path
local loaded = package.loaded
local function noop() end
local function identity(value) return value end
local function options(_, value) return value end
local function pack(...) return { n = select("#", ...), ... } end

loaded.logger = { warn = noop, info = noop, err = noop, dbg = noop }
loaded.koassistant_gettext = identity
loaded.apikeys = {}
for _, name in ipairs({ "ssl.https", "socket", "socket.http", "ltn12", "ffi/util" }) do
    loaded[name] = {}
end

local events = {
    start = { choices = {{ delta = { content = "<thi" } }} },
    answer = { choices = {{ delta = { content = "nk>why</think>yes" } }} },
    failure = { error = { message = "provider failed" } },
    ["{end}"] = { done = true, message = { content = "!" } },
}
loaded.json = { decode = function(raw) return assert(events[raw]) end }

local registry = require("koassistant.transport.provider_registry")
local handlers = registry.load()
for provider in pairs(require("koassistant_api.defaults").ProviderDefaults) do
    assert(handlers[provider], provider)
end
assert(handlers.custom_openai)
local config = { provider = "private" }
local settings = {
    readSetting = function()
        return { custom_providers = {{ id = "private", base_url = "local", api_key_required = false }} }
    end,
}
assert(registry.resolve(handlers, config, settings) == handlers.custom_openai and config.base_url == "local")
assert(not registry.resolve(handlers, { provider = "anthropic" }, settings))
assert(registry.resolve(handlers, { provider = "ollama" }) == handlers.ollama)

local body = require("koassistant_api.anthropic_request"):build{
    system = { text = "instructions", enable_caching = true },
    messages = {{ role = "system", content = "S" }, { role = "user", content = "question" }},
    features = { enable_web_search = true }, enable_web_search = false,
}
assert(body.system[1].cache_control.type == "ephemeral" and #body.messages == 1 and not body.tools)
local parser = require("koassistant_api.response_parser")
local ok, text, thought, searched = parser:parseResponse({
    choices = {{ message = { content = "<think>r</think>a" }, finish_reason = "length" }},
    citations = { "https://example.test/a" },
}, "perplexity")
assert(ok and thought == "r" and searched)
assert(text == "a" .. parser.TRUNCATION_NOTICE .. "\n\n---\n**Sources:**\n\n- [1] [example.test](https://example.test/a)")

local builder = require("message_builder")
local prompt, sources = builder.build{
    prompt = { prompt = "{book_text} {highlighted_text}" }, context = "highlight",
    data = { book_text = "literal {highlighted_text}", highlighted_text = "word", selection_source = "selection" },
}
assert(prompt == "[Request]\nliteral {highlighted_text} word")
assert(#sources == 2 and sources[1].kind == "book" and sources[2].kind == "selection")

-- Run the real stream controller with a deterministic read boundary and UI queue.
local tasks, visible = {}, {}
local ui = {}
function ui:scheduleIn(delay, callback) tasks[callback] = delay end
function ui:unschedule(callback) tasks[callback] = nil end
function ui:nextTick(callback) self:scheduleIn(0, callback) end
function ui:show(dialog) visible[dialog] = true end
function ui:isWidgetShown(dialog) return visible[dialog] end
function ui:close(dialog)
    assert(visible[dialog])
    dialog:onCloseWidget()
    visible[dialog] = nil
end
local function tick(delay)
    for callback, time in pairs(tasks) do
        if time == delay then
            tasks[callback] = nil
            callback()
            return
        end
    end
    error("missing scheduled callback for " .. delay)
end
loaded["ui/uimanager"] = ui
loaded.device = { screen = {} }
loaded["ui/font"] = { getFace = noop }
loaded["ui/widget/inputdialog"] = { onCloseWidget = noop }
loaded["ui/widget/infomessage"] = { new = options }
loaded["ui/widget/inputtext"] = {}
loaded["ui/size"] = {}
loaded["koassistant_ui.constants"] = {}
loaded["koassistant_ui.action_grid"] = {}
loaded.koassistant_child = noop
local latest
loaded["koassistant_ui.stream_window"] = {
    Text = {}, layout = noop, hookManualScroll = noop,
    Dialog = { new = function(_, dialog)
        dialog._input_widget = { setText = noop }
        latest = dialog
        return dialog
    end },
}
local closed = 0
loaded["koassistant.transport.stream_pipe"] = function()
    local read
    return {
        start = function(getChunk) read = getChunk return true end,
        poll = function(consume) consume(read()) end,
        close = function() closed = closed + 1 end,
    }
end

local versions = require("koassistant.transport.update_versions")
local releases = {
    { tag_name = "v2.0.0-beta", prerelease = true }, { tag_name = "v1.0.0" },
    { tag_name = "3.0.0", draft = true }, { tag_name = 42 },
}
assert(versions.latest(releases, false) == releases[2])
assert(versions.latest(releases, true) == releases[1])
assert(versions.compare("1.0.0", "1.0.0-rc") > 0)

local popups = 0
loaded["libs/libkoreader-lfs"] = {}
loaded["koassistant.transport.update_http"] = {}
loaded["koassistant.transport.update_install"] = function() error("unexpected installation") end
loaded["koassistant.transport.release_popup"] = function(info, meta, canInstall)
    assert(meta.project_managed and info.zip_url and not canInstall(info))
    popups = popups + 1
end
local updater = require("koassistant_update_checker")
assert(type(updater.getCurrentVersion()) == "string")
updater.pending_update = { zip_url = "test" }
local function stream(chunks)
    local result
    require("stream_handler"):new():showStreamDialog(function()
        return assert(table.remove(chunks, 1))
    end, "fixture", "model", {}, function(...)
        assert(not result, "duplicate completion")
        result = pack(...)
    end)
    return latest, function() return assert(result) end
end

local dialog, first = stream({ "data:st", "art\r\ndata:answer\n" })
tick(0.125)
tick(0.125)
local stop = dialog.buttons[1][1].callback
stop()
stop()
assert(first().n == 7 and first()[6] == "yes" and first()[7] == true and closed == 1)
local secondDialog, second = stream({ "data: start\ndata:answer\n{end}\ndata:failure\n" })
tick(0.3)
assert(popups == 0 and updater.pending_update)
tick(0.125)
assert(second()[1] and second()[2] == "yes!" and second()[4] == "why" and not visible[secondDialog])
tick(0.3)
assert(popups == 1 and not updater.pending_update)

local thirdDialog, third = stream({ "data:start\ndata:answer\ndata:failure\n" })
tick(0.125)
assert(not third()[1] and third()[3] == "provider failed" and third()[6] == "yes" and not third()[7])
assert(not visible[thirdDialog])
local waiting, fourth = stream({})
ui:close(waiting)
tick(0)
assert(fourth()[7] and not fourth()[6] and closed == 4)
-- An older dialog can outlive a reloaded plugin. Only the last stop may
-- release a pending update, even if an old Stop callback is invoked again.
local older, oldResult = stream({})
loaded.stream_handler = nil
local newer, newResult = stream({})
updater.pending_update = { zip_url = "next" }
older.buttons[1][1].callback()
older.buttons[1][1].callback()
assert(oldResult()[7] and visible[newer] and updater.pending_update and _G.KOAssistantStreaming)
newer.buttons[1][1].callback()
assert(newResult()[7] and not updater.pending_update and closed == 6)
tick(0.3)
assert(popups == 2)
assert(not next(tasks) and not next(visible) and not _G.KOAssistantStreaming)
print("KOAssistant provider, source, stream cancellation and deferred update contracts passed")
