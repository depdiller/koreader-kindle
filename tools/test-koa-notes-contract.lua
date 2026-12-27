-- Run from the repository root with LuaJIT. No files or KOReader installation required.
package.path = "addons/plugins/koassistant.koplugin/?.lua;" .. package.path

local function noop() end
local function identity(v) return v end
local loaded = package.loaded
loaded.logger = { info = noop, warn = noop, err = noop, dbg = noop }
loaded.koassistant_gettext = identity
loaded.koassistant_debug_utils = { truncate = function(s) return s:sub(1, 3) end }
loaded.datastorage = { getDataDir = function() return "/data" end }
loaded.util = {}
loaded["ffi/util"] = {}
loaded.koassistant_file_storage = {}
loaded["libs/libkoreader-lfs"] = {
    attributes = function(path)
        if path == "book.pdf" then return "file" end
    end,
}
loaded.docsettings = {
    open = function()
        return { readSetting = function() return {} end }
    end,
}

local function settings(data)
    local store = { data = data, writes = {} }
    function store:readSetting(k, fallback)
        if self.data[k] == nil then return fallback end
        return self.data[k]
    end
    function store:saveSetting(k, value)
        self.data[k] = value
        table.insert(self.writes, k)
    end
    function store:flush() table.insert(self.writes, "flush") end
    return store
end

local Service = require("action_service")
local function service(data)
    local s = Service:new(settings(data))
    local explain = { id = "explain", text = "Explain", in_highlight_menu = 2, use_notebook = true }
    local translate = { id = "translate", text = "Translate", in_highlight_menu = 1, in_dictionary_popup = 1 }
    local book = { id = "book_info", text = "Book", in_quick_actions = 1, in_file_browser = 1 }
    local plain = { id = "ask", text = "Ask", in_general_menu = 1 }
    local contexts = { highlight = { explain, translate }, book = { book }, general = { plain } }
    s.Actions = {
        highlight = { explain }, special = { translate }, book = { book }, general = { plain },
        checkRequirements = function() return true end,
        getForContext = function(name) return contexts[name] or {} end,
    }
    s.getCustomActionsPath = noop
    s:loadActions()
    return s
end

local first = service{
    highlight_menu_actions = { "obsolete", "explain" },
    _dismissed_highlight_menu_actions = { "translate" },
    disabled_actions = { ["highlight:explain"] = true },
    builtin_action_overrides = { ["highlight:explain"] = { use_notebook = false } },
    file_browser_actions = { { id = "book_info", text = "My label" } },
}
assert(first:getAction("highlight", "explain").use_notebook == false)
assert(table.concat(first:getHighlightMenuActions()) == "explain")
assert(#first:getHighlightMenuActionObjects(true) == 0)
assert(first:toggleHighlightMenuAction("translate"))
assert(#first.settings.data._dismissed_highlight_menu_actions == 0)
first:moveHighlightMenuAction("translate", "up")
local rows = first:getAllHighlightActionsWithMenuState()
assert(rows[1].action.id == "translate" and rows[2].in_menu and rows[2].menu_position == 2)
assert(first:toggleDictionaryPopupAction("translate") == false)
assert(first:getFileBrowserActions()[1].text == "My label")
assert(first:getQuickActions()[1] == "book_info" and first:getGeneralMenuActions()[1] == "ask")
assert(table.concat(first:getInputActions("highlight")) == "translate")
local second = service{}
assert(second:getAction("highlight", "explain").use_notebook == true)
assert(#second:getHighlightMenuActionObjects(true) == 2)
assert(second:isInDictionaryPopup("translate") and not first:isInDictionaryPopup("translate"))

local Export = require("koassistant_export")
local data = {
    title = "Explain", date = "Today", model = "M", book_title = "Book",
    messages = {
        { role = "user", is_context = true, content = "Context" },
        { role = "assistant", content = "Answer" },
    },
}
assert(Export.format(data, "everything", "markdown") == table.concat({
    "# Explain", "**Date:** Today", '**Book:** "Book"', "**Model:** M", "",
    "### User", "Con", "", "### KOAssistant", "Answer", "",
}, "\n"))
assert(Export.format(data, "qa", "text") == "[Explain • M]\n\nKOAssistant:\nAnswer\n")
assert(Export.formatCacheContent("Body", { cache_type = "pinned", progress_decimal = 0.125 }, "markdown")
    == "# Pinned Artifact\n\n**Coverage:** 13%\n\n---\n\nBody")

local Notebook = require("koassistant_notebook")
Notebook.init(settings{ features = { notebook_save_location = "central" } })
assert(Notebook.getBaseDir() == "/data/koassistant_notebooks")
Notebook.init(settings{ features = { notebook_save_location = "custom", notebook_custom_path = "/vault" } })
assert(Notebook.getBaseDir() == "/vault")
assert(Notebook.generateFilename("book.pdf", { title = " A/B ", authors = "X" }) == "X — AB.md")
local history = { prompt_action = "Explain" }
function history:getMessages()
    return {
        { role = "user", content = 'Selected text:\n"Line 1\nLine 2"\n[User Question]\n Why? ' },
        { role = "assistant", content = "First" },
        { role = "assistant", content = "Last" },
    }
end
local created, fail = false, true
Notebook.getPath = function() return created and "resolved.md" or "tentative.md" end
Notebook.exists = function() return created end
Notebook.create = function()
    if fail then return false, "full" end
    created = true
    return true
end
Notebook.getPageInfo = function() return { timestamp = "T" } end
Notebook.append = function(path, text)
    assert(path == "resolved.md")
    assert(text == table.concat({
        "**[T]**", "", "**Explain**", "", "**Highlighted:**", "> Line 1", "> Line 2", "",
        "**User:** Why?", "", "**KOAssistant:**", "Last", "", "---", "",
    }, "\n"))
    return true
end
local ok, err = Notebook.saveChat("book.pdf", history, 'Book: "Example"')
assert(not ok and err == "full" and not created)
fail = false
assert(Notebook.saveChat("book.pdf", history, 'Book: "Example"'))

local pins = { ["book.pdf"] = { count = 2, modified = 5 }, ["other.pdf"] = { count = 1, modified = 3 } }
loaded.koassistant_pinned_manager = { getPinnedIndex = function() return pins end }
loaded.koassistant_action_cache = { getPath = identity }
local index = settings{
    koassistant_artifact_index_version = 1,
    koassistant_artifact_index = { ["book.pdf"] = { count = 1, modified = 2 }, stale = {} },
}
local Index = require("koassistant.notes.artifact_index")
local docs = Index.read({}, index)
assert(#docs == 2 and docs[1].path == "book.pdf" and docs[1].modified == 5)
assert(docs[1].count == 1 and docs[1].pinned_count == 2 and docs[2].count == 0)
assert(index.data.koassistant_artifact_index.stale == nil)
assert(table.concat(index.writes, ",") == "koassistant_artifact_index,flush")

index.data.koassistant_pinned_index = pins
index.writes = {}
Index.forget(index, "book.pdf")
assert(index.data.koassistant_artifact_index["book.pdf"] == nil)
assert(pins["book.pdf"] == nil and pins["other.pdf"].count == 1)
assert(table.concat(index.writes, ",") == "koassistant_artifact_index,flush,koassistant_pinned_index,flush")
index.writes = {}
Index.forget(index, "book.pdf")
assert(table.concat(index.writes, ",") == "koassistant_artifact_index,flush")

local screen = { getWidth = function() return 600 end, getHeight = function() return 900 end }
local widget = { new = function(_, config) return config end }
local closed, dialog, tick = {}
local reader = { instance = {} }
loaded.device = { screen = screen }
loaded["ui/widget/buttondialog"] = widget
loaded["ui/widget/menu"] = widget
loaded["apps/filemanager/filemanager"] = {}
loaded["apps/reader/readerui"] = reader
loaded["koassistant_ui.action_menu"] = { showTitleMenu = function(_, view) dialog = view end }
loaded["ui/uimanager"] = {
    close = function(_, window) table.insert(closed, window) end,
    show = noop,
    nextTick = function(_, cb) tick = cb end,
}
local Browser = require("koassistant.notes.browser_menu")
local owner = { child = {}, getAskGPTInstance = function() return Browser.instance("Notebook") end }
Browser.show(owner, "Books", {})
local old = owner.current_menu
Browser.show(owner, "Books", {})
old.close_callback()
local current, child = owner.current_menu, owner.child
assert(closed[1] == old and current and current ~= old)
local destination
Browser.navigate(owner, "child", "Next", function(plugin) destination = plugin end)
dialog.buttons[2][1].callback()
assert(closed[2] == dialog and closed[3] == child and not closed[4])
assert(not owner.current_menu and not owner.child and not destination)
reader.instance.koassistant = {}
tick()
assert(closed[4] == current and destination == reader.instance.koassistant)
print("KOAssistant: action menus, export, notebook retry and artifact browser passed")
