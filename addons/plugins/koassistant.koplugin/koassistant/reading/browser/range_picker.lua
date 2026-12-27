local InfoMessage = require("ui/widget/infomessage")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

local ChapterPicker = require("koassistant.reading.browser.menus").chapters
local Action = require("koassistant.reading.browser.chapter_action")
local Windows = require("koassistant.reading.browser.chapter_windows")

local RangePicker = {}

--- Flat chapter picker fallback for books without usable TOC.
--- Shows page-range chunks in a modal Menu.
--- @param chunks table Array from getAllPageRangeChapters
--- @param current_chapter table|string|nil Current selection
function RangePicker:_showFlatChapterPicker(chunks, current_chapter)
    local CenterContainer = require("ui/widget/container/centercontainer")

    local self_ref = self
    local items = {}
    Action.prepend(self, items, current_chapter)
    -- Page-range chunks
    for _idx, ch in ipairs(chunks) do
        local is_dim = false
        if self.scope then
            is_dim = ch.out_of_scope and not self._scope_reveal_warned
        else
            is_dim = ch.unread and not self._mentions_spoiler_warned
        end
        table.insert(items, {
            text = ch.title or "",
            mandatory = ch.start_page,
            mandatory_dim = true,
            dim = is_dim,
            _chapter = ch,
        })
        if ch.is_current then
            items.current = #items
        end
    end

    local toc_menu = ChapterPicker:new{
        title = _("Table of Contents"),
        is_borderless = true,
        is_popout = false,
        single_line = true,
        align_baselines = true,
        with_dots = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
    }

    local menu_container = CenterContainer:new{
        dimen = Screen:getSize(),
        covers_fullscreen = true,
        toc_menu,
    }

    function toc_menu:onMenuSelect(item)
        if item._is_all_chapters or item._is_all_reveal or item._chapter then
            Action.select(self_ref, menu_container, item)
        end
        return true
    end

    function toc_menu:onMenuHold(item)
        UIManager:show(InfoMessage:new{
            show_icon = false,
            text = item.text or "",
        })
        return true
    end

    toc_menu.show_parent = menu_container

    toc_menu:switchItemTable(nil, items, items.current or -1)
    Windows.showPicker(self, menu_container, toc_menu)
end

return RangePicker
