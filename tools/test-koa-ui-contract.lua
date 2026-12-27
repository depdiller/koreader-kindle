-- Run from the repository root with luajit tools/test-koa-ui-contract.lua.
local tools = arg[0]:match("^(.*[/])") or "./"
package.path = tools .. "../addons/plugins/koassistant.koplugin/?.lua;" .. package.path

local function testReasoning()
    local apply = require("koassistant.dialogs.reasoning")
    local constraints = {
        reasoning_defaults = {
            anthropic = { budget = 8192 }, anthropic_adaptive = { effort = "low" },
            openai = { effort = "high" },
            gemini = { level = "high", budget = "auto", budget_map = { small = 512 } },
            openrouter = { effort = "high" },
        },
        supportsCapability = function(_, model, capability) return model[capability] end,
    }
    local function params(provider, caps, features, action)
        local cfg = { default_provider = provider, model = caps, api_params = { temperature = 0.1 } }
        apply(cfg, features, action, constraints)
        assert(cfg.api_params.temperature == 0.1)
        return cfg.api_params
    end

    local adaptive = { adaptive_thinking = true }
    local on = { enable_reasoning = true }
    local off = { reasoning_config = "off", reasoning = "on" }
    local budget = { reasoning_config = { anthropic = { budget = 12 } } }
    assert(params("anthropic", adaptive, {}, budget).thinking.budget_tokens == 1024)
    assert(params("anthropic", adaptive, on, budget).thinking.type == "adaptive")
    assert(params("anthropic", adaptive, { enable_reasoning = true, anthropic_adaptive = false },
        { extended_thinking = "on" }).output_config.effort == "low")
    assert(not params("anthropic", adaptive, on, off).thinking)
    local ai = { reasoning = true }
    assert(params("openai", ai, {}, {}).reasoning.effort == "medium")
    ai.reasoning_gated = true
    assert(not params("openai", ai, {}, {}).reasoning)
    assert(params("openai", ai, on).reasoning.effort == "high")
    local gemini = { thinking = true, thinking_budget = true }
    assert(params("gemini", gemini, {}, {}).thinking_budget == nil)
    assert(params("gemini", gemini, {}, off).thinking_budget == 0)
    local mapped = params("gemini", gemini, {}, { reasoning_config = { gemini = { budget = "small" } } })
    assert(mapped.thinking_budget == 512 and mapped.thinking_level == "HIGH")
    for _, name in ipairs({ "zai", "deepseek", "sambanova" }) do
        local key = name .. "_thinking"
        assert(not params(name, gemini, {})[key])
        local enabled, disabled = params(name, gemini, on)[key], params(name, gemini, on, off)[key]
        if name == "sambanova" then
            assert(enabled == true and disabled == nil)
        else
            assert(enabled.type == "enabled" and disabled.type == "disabled")
        end
    end
    for _, name in ipairs({ "groq", "together", "fireworks", "xai", "perplexity", "openrouter" }) do
        local key = name .. "_reasoning"
        assert(not params(name, ai, on, off)[key])
        local override = { reasoning_config = { [name] = { effort = "max" } } }
        assert(params(name, ai, {}, override)[key].effort == "max")
        local from_default = params(name, ai, { [name .. "_effort"] = "medium" })[key]
        assert((from_default == nil) == (name == "openrouter"))
    end
end

local function testContent()
    local direction = require("koassistant.viewer.direction")
    local plain = require("koassistant.viewer.plain")
    local html = require("koassistant.viewer.html_direction")
    local tables = require("koassistant.viewer.tables")
    local identify = require("koassistant.dialogs.book_metadata")
    local book = identify("", "Alice\nBob", "/books/Book_1-revised.epub")
    assert(book.title == "Book 1 revised" and book.author == "Alice, Bob")
    assert(plain("**word** `a * b`") == "\u{FFF1}\u{FFF2}word\u{FFF3}\u{200E} 'a * b'\n")
    assert(plain("KOASSISTANTCODEPLACEHOLDER `**raw**`") == "\u{FFF1}KOASSISTANTCODEPLACEHOLDER '**raw**'\n")
    assert(direction.latest({ messages = {
        { role = "assistant", content = "prev" }, { role = "assistant", content = "last" },
        { role = "user", content = "question" },
    } }) == "last")
    assert(direction.dominant("مرحبا a") and not direction.dominant("hello ع"))
    assert(html("<p>مرحبا</p><p>word</p>") == '<p style="text-align: right;">\u{200F}مرحبا</p><p>word</p>')
    local rendered = tables("| A | B |\n| --- | --- |\n| C | D |")
    assert(rendered:find('<th style="text-align:left">A</th>', 1, true))
    assert(rendered:find('<td style="text-align:left">D</td>', 1, true))
end

local function testRows()
    local group = require("koassistant.dialogs.button_rows")
    for n = 0, 7 do
        local top, actions, artifact = { {} }, {}, {}
        for i = 1, n do actions[i] = { id = i } end
        local rows = group(top, actions, artifact)
        assert(rows[1] == top and top[1].font_bold == false)
        assert(#rows == 1 + math.ceil((n + 1) / 2))
        assert(rows[#rows][n % 2 + 1] == artifact and artifact.font_bold == false)
        for i, button in ipairs(actions) do
            assert(rows[1 + math.ceil(i / 2)][(i - 1) % 2 + 1] == button and button.font_bold == false)
        end
        assert(#group(top, actions, nil) == 1 + math.ceil(n / 2) and #actions == n)
    end
end

-- Drive the installed viewer methods with only the host window queue simulated.
local function testOwnership()
    local fixture = dofile(tools .. "test-assistant-fixture.lua")
    local tasks = {}
    local function noop() end
    local function identity(v) return v end
    local ui = { setDirty = noop }
    function ui:nextTick(callback) tasks[#tasks + 1] = callback end
    function ui:scheduleIn(_, callback) self:nextTick(callback) end
    function ui:isWidgetShown(window) return window.shown end
    function ui:show(window) window.shown = true end
    function ui:close(window)
        window.shown = false
        window:onCloseWidget()
    end
    local function extend(_, class)
        class.__index = class
        function class:new(fields) return setmetatable(fields, self) end
        return class
    end
    local modules = {
        ["ui/uimanager"] = ui, ["ui/widget/container/inputcontainer"] = { extend = extend },
        ["ui/widget/textviewer"] = { extend = extend }, ["ui/font"] = { getFace = noop },
        ["ui/widget/inputdialog"] = { extend = extend }, ["ui/size"] = { padding = {}, margin = {} },
        device = { screen = {} }, logger = {}, koassistant_languages = {}, koassistant_gettext = identity,
    }
    local env = fixture(modules, {})
    local viewer = env.require("koassistant_chatgptviewer")
    assert(env.require("koassistant_chatgptviewer") == viewer)
    local active = env.require("koassistant.viewer.active")
    local recreate = env.require("koassistant.dialogs.recreate")({}, "passage")
    local parent = viewer:new{
        _recreate_func = recreate,
        captureState = function() return { text = "answer", configuration = {}, reply_draft = "draft" } end,
    }
    active.show(parent)
    local child = viewer:new{ _vocabulary_parent = parent }
    active.show(child)
    assert(parent:onScreenResize() and parent:onSetRotationMode(1))
    assert(#tasks == 0 and parent.shown and parent._pending_screen_change)
    ui:close(child)
    assert(#tasks == 1 and active.current() == parent)
    table.remove(tasks, 1)()
    assert(#tasks == 1 and not parent.shown and parent._recreating)
    table.remove(tasks, 1)()
    local restored = active.current()
    assert(restored ~= parent and restored.shown and restored.text == "answer" and restored.reply_draft == "draft")
    assert(#tasks == 0 and not parent._recreating)
    local newer = viewer:new{}
    active.show(newer)
    restored.close_callback()
    recreate({}, restored)
    assert(active.current() == newer and newer.shown)
    modules.koassistant_chatgptviewer = nil
    local reloaded = env.require("koassistant_chatgptviewer")
    assert(reloaded ~= viewer and reloaded.onCloseWidget ~= viewer.onCloseWidget)
    assert(active.current() == newer)
end

testReasoning()
testContent()
testRows()
testOwnership()
print("KOAssistant provider controls, displayed content, action rows and nested viewer ownership OK")
