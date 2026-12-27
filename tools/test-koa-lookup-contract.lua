-- Run from the repository root with luajit tools/test-koa-lookup-contract.lua.
package.path = "addons/plugins/koassistant.koplugin/?.lua;" .. package.path

local Records = require("koassistant.editors.profiles.records")
local Text = require("koassistant.editors.domain.text")
local Domains = require("koassistant.editors.domain.catalog")
local Values = require("koassistant.editors.settings.values")
local Drafts = require("koassistant.editors.prompts.drafts")
local Actions = require("koassistant.editors.prompts.action_data")
local Context = require("koassistant.editors.prompts.context_rules")
local Sharing = require("koassistant.editors.prompts.sharing")
local Catalog = require("koassistant.editors.prompts.catalog")
local Overrides = require("koassistant.editors.prompts.overrides")

local function profiles()
    local items = {
        { id = "custom_17", text = "old", metadata = 3 },
        { id = "custom_2", context = "example" },
    }
    assert(Records.nextId({}) == "custom_1")
    assert(Records.nextId(items) == "custom_18")
    assert(not Records.update(items, "missing", "new", "context", "value"))
    assert(Records.update(items, "custom_17", "new", "text", "body"))
    assert(items[1].metadata == 3 and items[1].text == "body")
    assert(Records.remove(items, "custom_17") and not Records.remove(items, "custom_17"))
    assert(items[1].context == "example" and Records.nextId(items) == "custom_3")
end

local function domains()
    assert(not Text.parse("# Empty\n<!-- Tokens: 0 -->\n ", "empty"))
    local folder = Text.parse("<!-- TOKENS: 12\n Notes: yes -->\n  Context ", "file_name")
    assert(folder.name == "File Name" and folder.context == "Context")
    assert(folder.metadata.tokens == "12" and folder.metadata.notes == "yes")
    local builtin = Text.parse("# Heading\nBook", "built_in", "builtin")
    local files = { builtin = builtin, file = folder }
    local ui = { { id = "custom_1", context = "UI" } }
    local sorted = Domains.sorted(Domains.collect(files, ui))
    assert(sorted[1].display_name == "Heading" and not sorted[1].external)
    assert(sorted[2].display_name == "File Name (file)" and sorted[2].external)
    assert(sorted[3].display_name == "custom_1 (custom)")
    ui[2] = { id = "file", name = "Duplicate", context = "Editor" }
    assert(Domains.collect(files, ui).file.context == "Editor")
    assert(Domains.find("file", files, ui).context == "Context")
    assert(not Domains.find("missing", files, ui))
end

local function settings()
    local data = { feature = "legacy" }
    local function read(path) return Values.get(data, path) end
    Values.set(data, "feature.enabled", false)
    assert(read("feature.enabled") == false and read("feature.enabled.more") == nil)
    local schema = {
        getItemPath = function(_, id) return "feature." .. id end,
        getItemById = function() return { default = true } end,
    }
    assert(Values.matches("feature.enabled", schema, read))
    local conditions = { { id = "enabled", value = false }, { id = "fallback", value = true } }
    assert(Values.matches(conditions, schema, read))
    Values.set(data, "feature.fallback", false)
    assert(not Values.matches(conditions, schema, read))
    assert(not Values.matches(conditions[2], schema, read))
end

local function prompts()
    local prompt = {
        id = "first", text = "Translate", source = "builtin", original_context = "both",
        skip_domain = true, template = "translate", api_params = { temperature = 0.3 },
    }
    local groups = {
        highlight = { prompt },
        book = { prompt, { text = prompt.text, source = "ui", prompt = "Book" } },
        multi_book = {},
        general = { { text = "Ask", prompt = "Question" } },
    }
    local overrides = {
        ["highlight:first"] = { skip_domain = false, temperature = 0 },
        ["book:first"] = { skip_domain = true },
    }
    local entries = Catalog.collect(groups, overrides, function(id)
        assert(id == "translate")
        return "Resolved"
    end)
    assert(#entries == 3 and entries[1].context == "both" and entries[1].prompt == "Resolved")
    assert(entries[1].has_override and entries[1].skip_domain == false and entries[1].temperature == 0)
    assert(entries[2].context == "book" and entries[3].context == "general")
    assert(prompt.skip_domain and prompt.api_params.temperature == 0.3)
end

local function edits()
    local prompt = { context = "highlight", text = "Test", enable_web_search = false, skip_domain = true }
    local draft = Drafts.wizard(prompt)
    assert(Drafts.wizard().include_book_context and not draft.include_book_context)
    assert(Drafts.quick(prompt).prompt_ref == prompt)
    draft.temperature = 0
    local data = Actions.fromState(draft)
    assert(data.text == "Test" and data.api_params.temperature == 0 and data.enable_web_search == false)
    assert(data.behavior_override == nil and data.include_book_context == nil)
    local copy = Actions.duplicate({ text = "Copy", max_tokens = 20, use_xray_cache = true })
    assert(copy.api_params.max_tokens == 20 and copy.prompt == "" and copy.use_xray_cache == nil)

    local state = Overrides.initial(prompt, prompt, "definition", false)
    local _, changed = Overrides.changes(state)
    assert(not changed and state.original_nearby == false)
    state.enable_web_search = nil
    state.skip_domain = false
    local changes, dirty = Overrides.changes(state)
    assert(dirty and changes.skip_domain == false and changes.enable_web_search == "global")
    assert(changes.nearby == nil and prompt.skip_domain == true)
end

local function reading()
    local action = { context = "book", requires_open_book = false }
    local function requiresBook(item) return item.requires_open_book end
    assert(not Context.allowExtraction(action, false, requiresBook))
    assert(Context.allowExtraction(action, true, requiresBook))
    assert(Context.allowExtraction("both+general"))
    assert(not Context.allowExtraction("multi_book", true))
    assert(Sharing.toggle(action, "use_annotations") and action.use_highlights)
    assert(not Sharing.toggle(action, "use_annotations") and action.use_highlights)
    assert(Sharing.notice("use_highlights", { enable_annotations_sharing = true }) == nil)
    assert(Sharing.notice("use_notebook", {}) == "notebook_permission")
    assert(Sharing.notice("use_book_text", { enable_book_text_extraction = true }) == "text_enabled")
end

profiles()
domains()
settings()
prompts()
edits()
reading()
print("KOAssistant profile, settings and prompt editor contracts passed")
