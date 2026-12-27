local ActionMenu = require("koassistant_ui.action_menu")
local ButtonDialog = require("ui/widget/buttondialog")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local XrayParser = require("koassistant_xray_parser")

local Options = {}

local function updateOptions(self, buttons, closeOptions)
    -- Update/Redo options (adapted per cache type)
    if self.on_update then
        local cached_dec = self.metadata.progress_decimal or 0
        if self.metadata.full_document then
            -- Full-document cache: redo maintains full-document semantics
            local redo_callback = self.on_update_full or self.on_update
            table.insert(buttons, {{
                text = _("Redo X-Ray (entire document)"), align = "left",
                callback = function()
                    closeOptions()
                    if self.menu then UIManager:close(self.menu) end
                    redo_callback()
                end,
            }})
        elseif cached_dec >= 0.995 then
            -- Partial at 100%: redo to 100% (maintains progress semantics)
            table.insert(buttons, {{
                text = _("Redo X-Ray (to 100%)"), align = "left",
                callback = function()
                    closeOptions()
                    if self.menu then UIManager:close(self.menu) end
                    if self.on_update_to_100 then
                        self.on_update_to_100()
                    else
                        self.on_update()
                    end
                end,
            }})
        else
            -- Partial < 100%: Update/Redo to current + Update to 100%
            local update_text
            local current_dec
            if self.ui then
                local ContextExtractor = require("koassistant_context_extractor")
                local extractor = ContextExtractor:new(self.ui)
                local current = extractor:getReadingProgress()
                current_dec = current.decimal
                if current.decimal > cached_dec + 0.01 then
                    update_text = T(_("Update X-Ray (to %1)"), current.formatted)
                else
                    update_text = T(_("Redo X-Ray (to %1)"), current.formatted)
                end
            end
            if not update_text then
                update_text = _("Redo X-Ray")
            end

            table.insert(buttons, {{
                text = update_text, align = "left",
                callback = function()
                    closeOptions()
                    if self.menu then UIManager:close(self.menu) end
                    self.on_update()
                end,
            }})

            -- "Update to 100%": only when reader isn't already near 100%
            if self.on_update_to_100 and (not current_dec or current_dec < 0.995) then
                table.insert(buttons, {{
                    text = _("Update X-Ray (to 100%)"), align = "left",
                    callback = function()
                        closeOptions()
                        if self.menu then UIManager:close(self.menu) end
                        self.on_update_to_100()
                    end,
                }})
            end
        end
    end
end

local function information(self)
    local info_parts = {}
    if self.scope then
        table.insert(info_parts, _("Section:") .. " " .. (self.scope.label or ""))
        table.insert(info_parts, _("Pages:") .. " " .. (self.scope.page_summary or ""))
    end
    if self.metadata.model then
        table.insert(info_parts, _("Model:") .. " " .. self.metadata.model)
    end
    if not self.scope and self.metadata.progress then
        local progress_label = self.metadata.progress
        if self.metadata.previous_progress then
            progress_label = progress_label .. " (" .. _("updated from") .. " " .. self.metadata.previous_progress .. ")"
        end
        table.insert(info_parts, _("Progress:") .. " " .. progress_label)
    end
    if self.metadata.formatted_date then
        table.insert(info_parts, _("Date:") .. " " .. self.metadata.formatted_date)
    elseif self.metadata.timestamp then
        table.insert(info_parts, _("Date:") .. " " .. os.date("%Y-%m-%d %H:%M", self.metadata.timestamp))
    end
    local type_label = XrayParser.isAcademic(self.xray_data) and _("Academic")
        or XrayParser.isFiction(self.xray_data) and _("Fiction")
        or _("Non-Fiction")
    table.insert(info_parts, _("Type:") .. " " .. type_label)
    if self.metadata.source_label then
        table.insert(info_parts, _("Source:") .. " " .. self.metadata.source_label)
    end
    if self.metadata.used_reasoning then
        table.insert(info_parts, _("Reasoning:") .. " " .. _("Yes"))
    end
    if self.metadata.web_search_used then
        table.insert(info_parts, _("Web search:") .. " " .. _("Yes"))
    end
    return info_parts
end

function Options:showOptions()
    local self_ref = self
    local buttons = {}

    local function closeOptions()
        if self_ref.options_dialog then
            UIManager:close(self_ref.options_dialog)
            self_ref.options_dialog = nil
        end
    end

    updateOptions(self, buttons, closeOptions)

    -- Delete option
    if self.on_delete then
        local delete_text = self.scope and _("Delete Section X-Ray") or _("Delete X-Ray")
        local delete_confirm = self.scope
            and T(_("Delete Section X-Ray \"%1\"? This cannot be undone."), self.scope.label or "")
            or _("Delete this X-Ray? This cannot be undone.")
        table.insert(buttons, {{
            text = delete_text, align = "left",
            callback = function()
                closeOptions()
                local ConfirmBox = require("ui/widget/confirmbox")
                UIManager:show(ConfirmBox:new{
                    text = delete_confirm,
                    ok_text = _("Delete"),
                    ok_callback = function()
                        self_ref.on_delete()
                        if self_ref.menu then UIManager:close(self_ref.menu) end
                    end,
                })
            end,
        }})
    end

    local info_parts = information(self)
    if #info_parts > 0 then
        table.insert(buttons, {{
            text = _("Info"), align = "left",
            callback = function()
                closeOptions()
                UIManager:show(InfoMessage:new{
                    text = table.concat(info_parts, "\n"),
                })
            end,
        }})
    end

    -- Open Book (when viewing from file browser without the book open)
    if (not self.ui or not self.ui.document) and self.metadata.book_file then
        table.insert(buttons, {{
            text = _("Open Book"), align = "left",
            callback = function()
                closeOptions()
                self_ref:_openBookFile()
            end,
        }})
    end

    if self.options_dialog then
        UIManager:close(self.options_dialog)
    end
    self.options_dialog = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
    }
    ActionMenu.showTitleMenu(self_ref.menu, self.options_dialog)
end

return Options
