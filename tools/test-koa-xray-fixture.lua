-- The browser, picker, distribution view and plugin lifecycle run their real handlers.
local tools = arg[0]:match("^(.*[/])") or "./"
local fixture = dofile(tools .. "test-assistant-fixture.lua")
local function identity(v) return v end
local function empty() return {} end

local Widget = {}
function Widget:extend(t) return setmetatable(t, { __index = self }) end
function Widget:new(t)
    t.paths = {}
    return self:extend(t)
end
function Widget:onCloseWidget() self.closed = true end
function Widget:free() end
function Widget:getSize() return { w = 100, h = 40 } end
function Widget:switchItemTable(title, items)
    self.title = title or self.title
    self.item_table = items
end

local function document(file, pdf)
    local doc = { file = file, info = { number_of_pages = 8, has_pages = pdf }, last_read = 0 }
    function doc:getPageText(page)
        self.last_read = math.max(self.last_read, page)
        return "Alice and Lila"
    end
    return doc
end

local function session()
    local ui = { tasks = {}, returns = 0, windows = {} }
    function ui:show(widget)
        if widget.notice then return end -- transient notification
        if widget.toast then self.returns = self.returns + 1 end
        self.last = widget
        self.windows[widget] = true
        widget.shown = true
    end
    function ui:close(widget)
        if not widget then return end
        assert(self.windows[widget], "closing a stale window")
        widget:onCloseWidget()
        self.windows[widget] = nil
        widget.shown = false
    end
    function ui:isWidgetShown(widget) return widget.shown end
    function ui:scheduleIn(delay, callback)
        self.tasks[#self.tasks + 1] = { delay = delay, run = callback }
    end
    function ui:take(delay)
        local job = assert(table.remove(self.tasks, 1), "missing scheduled action")
        assert(job.delay == delay)
        return job.run
    end

    local modules = {
        ["ui/uimanager"] = ui,
        ["ui/event"] = { new = function(_, name, page) return { name = name, page = page } end },
        ["ui/size"] = { radius = {}, padding = { fullscreen = 8 } },
        ["ui/bidi"] = { mirroredUILayout = function() return false end },
        ["ui/font"] = { getFace = empty },
        ["ui/widget/notification"] = Widget:extend{ notice = true },
        ["ffi/util"] = { template = identity },
        device = { screen = {
            scaleBySize = function(_, n) return n end,
            getWidth = function() return 600 end, getHeight = function() return 800 end,
            getSize = Widget.getSize,
        } },
        json = {}, logger = {}, koassistant_gettext = identity,
        koassistant_action_cache = { getUserAliases = empty, getAvailableArtifactsWithPinned = empty },
        koassistant_constants = { getEmojiText = function(_, text) return text end },
        ["koassistant_ui.action_grid"] = { buttonHeight = function() return 40 end },
        ["koassistant_ui.action_menu"] = {},
        ["koassistant_ui.xray_viewport"] = {
            watch = identity,
            Viewer = Widget:extend{ onClose = function(viewer) ui:close(viewer) end },
        },
        ["koassistant_ui.xray_connections"] = {},
    }
    for name in ("menu buttondialog button textwidget container/centercontainer infomessage"):gmatch("%S+") do
        modules["ui/widget/" .. name] = Widget
    end
    local load = fixture(modules).require
    local browser = load("koassistant_xray_browser")
    local reader = { search = { calls = {} } }
    function reader:handleEvent(event)
        assert(event.name == "GotoPage" and event.page == 3)
        self.jumped = true
    end
    function reader.search:searchCallback(direction, text)
        assert(direction == 0)
        self.calls[#self.calls + 1] = text
    end
    function reader.search:onShowSearchDialog(text, direction, regex, insensitive)
        assert(regex and insensitive and self.use_regex and self.last_search_text == text)
        self:searchCallback(direction, text)
    end
    local plugin = { ui = reader }
    load("koassistant.app.lifecycle")(plugin)
    local function open(label)
        local first = label == "first" and 1 or 3
        local scope = label and { start_page = first, end_page = first + 1, label = label, cache_key = label }
        browser:show({ characters = {{ name = "Alice" }} },
            { scope = scope, book_file = reader.document.file, plugin = plugin }, reader)
    end
    return ui, browser, reader, plugin, open
end

return { document = document, session = session }
