local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local ChapterPicker = require("koassistant.reading.browser.menus").chapters
local Action = require("koassistant.reading.browser.chapter_action")
local Windows = require("koassistant.reading.browser.chapter_windows")
local Chapters = require("koassistant.reading.browser.chapters")
local Tree = require("koassistant.reading.chapters.tree")

local Picker = {}

local function buildRows(self, entries, toc_indent)
    -- Build full TOC array with indent, depth, page range fields
    local full_toc = {}
    for i, entry in ipairs(entries) do
        local d = entry.depth or 1
        local title = entry.title
        if not title or title == "" then title = T(_("Page %1"), entry.start_page) end
        -- Dim: unread (spoiler) or out_of_scope (section boundary)
        local is_dim = false
        if self.scope then
            is_dim = entry.out_of_scope and not self._scope_reveal_warned
        else
            is_dim = entry.unread and not self._mentions_spoiler_warned
        end
        table.insert(full_toc, {
            text = title,
            mandatory = entry.start_page,
            indent = toc_indent * (d - 1),
            depth = d,
            index = i,
            start_page = entry.start_page,
            end_page = entry.end_page,
            is_current = entry.is_current,
            unread = entry.unread,
            out_of_scope = entry.out_of_scope,
            dim = is_dim,
        })
    end
    return full_toc
end

local function bindGestures(self_ref, toc_menu, menu_container, BD)
    -- Override onMenuSelect: left-zone tap toggles expand/collapse, rest selects chapter
    function toc_menu:onMenuSelect(item, pos)
        -- Expand/collapse zone check (same as KOReader TOC)
        if item.state and pos and pos.x then
            local do_toggle = BD.mirroredUILayout() and pos.x > 0.7 or pos.x < 0.3
            if do_toggle then
                item.state.callback(item.index)
                return true
            end
        end
        Action.select(self_ref, menu_container, item)
        return true
    end

    -- Long-press: show full title (same as KOReader TOC)
    function toc_menu:onMenuHold(item)
        if not Device:isTouchDevice() and item.state then
            item.state.callback(item.index)
        else
            UIManager:show(InfoMessage:new{
                show_icon = false,
                text = item.text or "",
            })
        end
        return true
    end
end

function Picker:showChapterPicker(current_chapter)
    local BD = require("ui/bidi")
    local Button = require("ui/widget/button")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local Size = require("ui/size")
    local TextWidget = require("ui/widget/textwidget")

    local self_ref = self

    -- Get hierarchical TOC (all depths)
    local entries, max_depth = Chapters.hierarchy(self.ui, self.coverage_page, self.scope)
    if not entries or #entries == 0 then
        -- Fallback: page-range chunks (flat, no hierarchy)
        local chunks = Chapters.ranges(self.ui, self.coverage_page, self.scope)
        if not chunks or #chunks == 0 then return end
        self:_showFlatChapterPicker(chunks, current_chapter)
        return
    end

    -- Calculate indentation unit: width of 4 spaces (same as KOReader TOC)
    local items_font_size = 18
    local tmp = TextWidget:new{
        text = "    ",
        face = Font:getFace("smallinfofont", items_font_size),
    }
    local toc_indent = tmp:getSize().w
    tmp:free()

    local full_toc = buildRows(self, entries, toc_indent)

    -- Expand/collapse button sizing (same calculation as KOReader TOC)
    local items_per_page = 14
    local icon_size = math.floor(Screen:getHeight() / items_per_page * 2 / 5)
    local button_width = icon_size * 2

    -- Detect parent nodes (reverse pass: if depth < next entry's depth, it's a parent)
    local can_collapse = max_depth > 1
    local collapsed_toc = Tree.initial(full_toc, can_collapse)
    Action.prepend(self, collapsed_toc, current_chapter)

    -- Create the TOC menu (separate full-screen widget, not part of browser nav stack)
    local toc_menu = ChapterPicker:new{
        title = _("Table of Contents"),
        state_w = can_collapse and button_width or 0,
        is_borderless = true,
        is_popout = false,
        single_line = true,
        align_baselines = true,
        with_dots = true,
        items_per_page = items_per_page,
        items_font_size = items_font_size,
        items_mandatory_font_size = items_font_size - 4,
        items_padding = can_collapse and math.floor(Size.padding.fullscreen / 2) or nil,
    }

    local menu_container = CenterContainer:new{
        dimen = Screen:getSize(),
        covers_fullscreen = true,
        toc_menu,
    }

    -- Create expand/collapse buttons (after menu, for show_parent)
    local expand_button = Button:new{
        icon = "control.expand",
        icon_rotation_angle = BD.mirroredUILayout() and 180 or 0,
        width = button_width,
        icon_width = icon_size,
        icon_height = icon_size,
        bordersize = 0,
        show_parent = menu_container,
        callback = function() end, -- replaced below
        onTapSelectButton = function() end, -- pass through to onMenuSelect
    }
    local collapse_button = Button:new{
        icon = "control.collapse",
        width = button_width,
        icon_width = icon_size,
        icon_height = icon_size,
        bordersize = 0,
        show_parent = menu_container,
        callback = function() end,
        onTapSelectButton = function() end,
    }

    -- Assign expand/collapse state to parent nodes
    if can_collapse then
        for _idx, v in ipairs(full_toc) do
            if v._is_parent then
                v.state = expand_button:new{}
            end
        end
    end
    local function changeState(node, expanded)
        if node.state then node.state:free() end
        if expanded then
            node.state = collapse_button:new{}
        elseif node._is_parent then
            node.state = expand_button:new{}
        end
    end
    local function refresh()
        toc_menu:switchItemTable(nil, collapsed_toc, -1)
    end
    expand_button.callback, collapse_button.callback = Tree.bind(
        full_toc, collapsed_toc, can_collapse, current_chapter, changeState, refresh)

    bindGestures(self_ref, toc_menu, menu_container, BD)
    toc_menu.show_parent = menu_container

    toc_menu:switchItemTable(nil, collapsed_toc, collapsed_toc.current or -1)
    Windows.showPicker(self, menu_container, toc_menu)
end

return Picker
