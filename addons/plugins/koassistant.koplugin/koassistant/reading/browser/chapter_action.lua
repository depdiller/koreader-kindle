local ButtonDialog = require("ui/widget/buttondialog")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local Action = {}

function Action.prepend(self, collapsed_toc, current_chapter)
    if self.scope then
        -- Section X-Ray: "Entire section" is the primary scope, plus "Entire document" reveal
        table.insert(collapsed_toc, 1, {
            text = T(_("Entire section (%1)"), self.scope.page_summary or ""),
            bold = current_chapter == "all",
            _is_all_chapters = true,
        })
        table.insert(collapsed_toc, 2, {
            text = _("Entire document"),
            bold = current_chapter == "all_reveal",
            dim = not self._scope_reveal_warned,
            separator = true,
            _is_all_reveal = true,
        })
    elseif self.is_complete then
        table.insert(collapsed_toc, 1, {
            text = _("Entire document"),
            bold = current_chapter == "all",
            separator = true,
            _is_all_chapters = true,
        })
    else
        -- Two options: scoped (spoiler-safe) and reveal-all (entire document)
        table.insert(collapsed_toc, 1, {
            text = T(_("Entire document (to %1)"), self.metadata.progress or "?%"),
            bold = current_chapter == "all",
            _is_all_chapters = true,
        })
        table.insert(collapsed_toc, 2, {
            text = _("Entire document"),
            bold = current_chapter == "all_reveal",
            dim = not self._mentions_spoiler_warned,
            separator = true,
            _is_all_reveal = true,
        })
    end
end

local function warning(self, item)
    if item._is_all_chapters then return end
    if item._is_all_reveal then
        local warned = self.scope and self._scope_reveal_warned or self._mentions_spoiler_warned
        if not warned then
            return self.scope
                and _("This will scan beyond this Section X-Ray's scope.\n\nReveal all mentions?")
                or _("This will scan beyond your X-Ray coverage.\n\nReveal all mentions?")
        end
    elseif item.out_of_scope then
        if not self._scope_reveal_warned then
            return _("This chapter is outside this Section X-Ray's scope.\n\nReveal mentions?")
        end
    elseif item.unread and not self._mentions_spoiler_warned then
        return _("This chapter is beyond your X-Ray coverage.\n\nReveal mentions?")
    end
end

function Action.select(self, menu_container, item)
    local chapter = item._chapter or item
    local function open()
        local choice
        if item._is_all_chapters then
            choice = "all"
        elseif item._is_all_reveal then
            choice = "all_reveal"
        else
            choice = item._chapter or {
                title = item.text,
                start_page = item.start_page,
                end_page = item.end_page,
                depth = item.depth,
            }
        end
        UIManager:close(menu_container)
        self:navigateBack()
        self:showMentions(choice)
    end
    local message = warning(self, chapter)
    if not message then return open() end
    local function close()
        UIManager:close(self._spoiler_dialog)
    end
    self._spoiler_dialog = ButtonDialog:new{
        text = message,
        buttons = {
            {{ text = _("Cancel"), callback = close }},
            {{
                text = _("Reveal"),
                callback = function()
                    close()
                    if item._is_all_reveal and self.scope or chapter.out_of_scope then
                        self._scope_reveal_warned = true
                    else
                        self._mentions_spoiler_warned = true
                    end
                    open()
                end,
            }},
        },
    }
    UIManager:show(self._spoiler_dialog)
end

return Action
