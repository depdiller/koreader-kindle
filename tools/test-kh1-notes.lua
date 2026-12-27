-- Exercise the rules and use cases without loading Reader, UIManager or MuPDF.
local function load(name)
    local chunk = assert(loadfile("addons/modules/kindlehf/" .. name .. ".lua"))
    return setfenv(chunk, {
        pairs = pairs, ipairs = ipairs, type = type, pcall = pcall, error = error,
    })()
end

local annotations = load("notes/annotations")
local navigate = load("notes/navigation")
local editor = load("notes/editor")
local selection = load("pdf/selection")

local function matchDuplicates()
    local function marker(note)
        return { drawer = "none", note = note, text = "quote", page = 5 }
    end
    local function row()
        return { drawer = "none", note = "same", text_orig = "quote", page = 5, dim = true }
    end
    local first, second, other = marker("same"), marker("same"), marker("different")
    local items = { other, first, second }
    local a, b, extra = row(), row(), row()
    local targets = annotations.snapshot({ a, b, extra }, items,
        function(x, y) return x.page == y.page end, function() return 1 end)
    assert(targets[a] == first and targets[b] == second and not targets[extra])
    table.remove(items, 2)
    assert(annotations.indexOf(items, targets[b], 3) == 2)
    assert(not annotations.indexOf(items, targets[a], 2))
end

local function navigateAfterEdits()
    local a, b, c = { note = "a" }, { note = "b" }, { note = "c" }
    local items = { a, b, c }
    assert(annotations.allNoted(items, { 1, 2, 3 }))
    assert(not annotations.allNoted(items, { 2 }))
    local calls = 0
    local note = navigate(annotations, {
        annotations = function() return items end,
        open = function(indices, position)
            assert(#indices == 2 and indices[1] == 3 and indices[2] == 1 and position == 2)
            calls = calls + 1
        end,
    }, { 1, 2, 3 }, 1)
    items = { c, b, a }
    b.note = nil
    assert(not annotations.allNoted(items, { 1, 2 }))
    assert(note.currentIndex() == 3 and note.isPresent())
    note.go(1)
    note.go(-1)
    items = { b }
    assert(not note.isPresent())
    note.go(1)
    assert(calls == 2)
    assert(annotations.previewPosition({ page = 8, pos0 = { page = 3 } }, true, false) == 3)
    assert(annotations.previewPosition({ page = 8, pos0 = "start" }, false, true) == "start")
end

local function exerciseDraft()
    assert(editor.action("", true, false, nil) == "save")
    assert(editor.action("", true, true, nil) == "cancel")
    assert(editor.action("", false, false, "old") == "clear-text")
    assert(editor.action("", false, true, "old") == "remove-marker")
    local annotation = { drawer = "none" }
    local discard = function() error("dropped draft") end
    local armed, confirmed, removed, closed, warned = discard
    local failure = {}
    local ports = {
        discard = discard,
        setDiscard = function(fn) armed = fn end,
        warn = function(problem)
            assert(problem == failure and armed == discard)
            warned = true
        end,
        isOpen = function() return not closed end,
        close = function() closed = true end,
        save = function()
            assert(not armed)
            error(failure)
        end,
        confirm = function(marker, accept)
            assert(marker)
            confirmed = accept
        end,
        removeFromDetails = function(ok)
            assert(ok and closed)
            removed = true
        end,
    }
    editor.submit(ports, annotation, nil, true, "draft")
    assert(warned and not closed and armed == discard and not annotation.note)
    ports.save = function()
        assert(not armed)
        annotation.note = "draft"
    end
    editor.submit(ports, annotation, nil, true, "draft")
    assert(not armed and annotation.note == "draft")
    editor.submit(ports, annotation, "draft", false, "")
    assert(not closed and not removed)
    confirmed()
    assert(removed and closed)

    -- A failed publication after persistence must not discard the saved note.
    closed, warned = false, false
    ports.save = function()
        annotation.note = "published"
        error(failure)
    end
    local ok, err = pcall(editor.submit, ports, annotation, "draft", false, "published")
    assert(not ok and err == failure and closed and not armed and not warned)
end

local function exercisePdf()
    local start, finish = { page = 2, x = 7, y = 8 }, { page = 4, x = 9, y = 10 }
    local boxes = { { { x0 = 1, y0 = 2 } }, { { x1 = 3, y1 = 4 } } }
    local first, last = selection.bounds(start, finish, 2, boxes)
    assert(first.x == 7 and first.y == 8 and last.x == 3 and last.y == 4)
    first, last = selection.bounds(start, finish, 4, boxes)
    assert(first.x == 1 and first.y == 2 and last.x == 9 and last.y == 10)
    assert(not selection.bounds(start, finish, 3, {}))
    local blank = selection.blankPage(3)
    assert(blank.text == "" and #blank.pboxes == 0 and blank.pos0.page == 3 and blank.pos1.page == 3)
    local visible = { pboxes = { {} } }
    local item = { pos0 = start, pos1 = finish, ext = { [2] = visible, [3] = blank, [4] = visible } }
    local pages = selection.visiblePages(item)
    assert(#pages == 2 and pages[1] == 2 and pages[2] == 4)
    item.ext[3] = visible
    assert(not selection.visiblePages(item))
end

-- Load the production hook and its editor with KOReader-like inherited methods.
local function exerciseOverrides(own, failure)
    local function noop() end
    local problem, parent, display = {}, {}, {}
    local input = setmetatable({}, { __index = parent })
    local screen = setmetatable({}, { __index = display })
    function screen:getWidth() return 600 end
    function screen:scaleBySize(value) return value end
    function display:getHeight() return 800 end
    function input:extend(opts) return setmetatable(opts, { __index = self }) end
    local during, height
    function parent:new(opts)
        during = rawget(input, "new")
        local dialog = setmetatable(opts, { __index = self })
        dialog:init()
        return dialog
    end
    function input:init()
        height = screen:getHeight()
        if failure == "init" then error(problem) end
        self[1] = { dimen = {} }
    end
    if own then
        input.new = parent.new
        screen.getHeight = display.getHeight
    end
    local savedNew, savedHeight = rawget(input, "new"), rawget(screen, "getHeight")
    local bookmark = { ui = { annotation = { annotations = { {} } } } }
    function bookmark:setBookmarkNote()
        if failure == "open" then error(problem) end
        local dialog = input:new{ buttons = { { {}, {}, {} } } }
        assert(dialog.screen_height == 800 and dialog[1].dimen.h == 800)
    end
    local imports = {
        logger = { info = noop },
        device = { screen = screen },
        datastorage = { getDataDir = function() return "addons" end },
        kindle_action_layout = { target = function() return 48 end },
        kindle_dialog_ownership = { track = noop },
        gettext = function(value) return value end,
        ["ui/widget/inputdialog"] = input,
        ["apps/reader/modules/readerbookmark"] = bookmark,
    }
    local env = setmetatable({ require = function(name) return imports[name] or {} end }, { __index = _G })
    function env.dofile(path)
        local file = path:gsub("^addons/patches/kindlehf/", "addons/modules/kindlehf/")
        return setfenv(assert(loadfile(file)), env)()
    end
    env.dofile("addons/patches/25-editnote-margins.lua")
    local ok, err = pcall(bookmark.setBookmarkNote, bookmark, 1, true, nil, nil, bookmark.ui)
    assert(ok == not failure and (ok or err == problem), tostring(err))
    if failure ~= "open" then
        assert(height == 770)
        assert(during == savedNew, "nested construction saw a pinned constructor")
    end
    assert(rawget(input, "new") == savedNew, "constructor ownership changed")
    assert(rawget(screen, "getHeight") == savedHeight, "height ownership changed")
    parent.new = noop
    function display:getHeight() return 900 end
    assert(input.new == (savedNew or noop))
    assert(screen:getHeight() == (own and 800 or 900))
end

for _, own in ipairs({ false, true }) do
    exerciseOverrides(own)
    exerciseOverrides(own, "open")
    exerciseOverrides(own, "init")
end

matchDuplicates()
navigateAfterEdits()
exerciseDraft()
exercisePdf()
print("Notes duplicate identity, navigation, draft recovery, PDF ranges and method restoration passed")
