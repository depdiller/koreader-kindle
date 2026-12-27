local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local XrayParser = require("koassistant_xray_parser")

local scheduleForMenu = require("koassistant.reading.browser.schedule")
local appendRows = require("koassistant.reading.browser.mention_rows")

local ChapterItems = {}

--- Show all X-Ray items in a specific chapter (given boundaries)
--- Called from distribution view when tapping a chapter.
--- Unlike showMentions(), takes arbitrary chapter boundaries
--- and does not include a TOC depth picker.
--- @param chapter table {title, start_page, end_page}
function ChapterItems:showChapterItemsAt(chapter)
    if not self.ui or not self.ui.document then
        UIManager:show(InfoMessage:new{
            text = _("No book open."),
            timeout = 3,
        })
        return
    end

    UIManager:show(Notification:new{
        text = _("Analyzing chapter…"),
    })

    local self_ref = self
    scheduleForMenu(self_ref, 0.2, function()
        local text = self_ref:_getChapterText(chapter)

        if not text or text == "" then
            local msg = self_ref.ui.document.info.has_pages
                and _("Could not extract chapter text. PDF text extraction may not be available for this document.")
                or _("Could not extract chapter text.")
            UIManager:show(InfoMessage:new{
                text = msg,
                timeout = 5,
            })
            return
        end

        local found = XrayParser.findItemsInChapter(self_ref.xray_data, text)

        if #found == 0 then
            local msg = chapter.title and chapter.title ~= ""
                and T(_("No X-Ray items found in \"%1\"."), chapter.title)
                or _("No X-Ray items found in this chapter.")
            UIManager:show(InfoMessage:new{
                text = msg,
                timeout = 4,
            })
            return
        end

        local items = {}
        appendRows(self_ref, items, found)

        local title
        if chapter.title and chapter.title ~= "" then
            title = T(_("%1 — %2 mentions"), chapter.title, #found)
        else
            title = T(_("Chapter — %1 mentions"), #found)
        end

        self_ref:navigateForward(title, items)
    end)
end

return ChapterItems
