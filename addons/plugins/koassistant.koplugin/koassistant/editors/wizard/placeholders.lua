local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")

local Placeholders = {}

-- Get placeholders available for a given context
function Placeholders:getPlaceholdersForContext(context)
    local all_placeholders = {
        -- Basic placeholders
        { value = "{highlighted_text}", text = _("Selected Text"), contexts = {"highlight", "both"} },
        { value = "{title}", text = _("Book Title"), contexts = {"highlight", "book", "both"} },
        { value = "{author}", text = _("Author Name"), contexts = {"highlight", "book", "both"} },
        { value = "{author_clause}", text = _("Author Clause"), contexts = {"highlight", "book", "both"} },
        { value = "{count}", text = _("Book Count"), contexts = {"multi_book"} },
        { value = "{books_list}", text = _("Books List"), contexts = {"multi_book"} },
        { value = "{translation_language}", text = _("Translation Language"), contexts = {"highlight", "book", "multi_book", "general", "both"} },
        -- Context extraction placeholders (require extraction flags + global settings)
        { value = "{reading_progress}", text = _("Reading Progress (%)"), contexts = {"highlight", "book", "both"} },
        { value = "{progress_decimal}", text = _("Progress (0.0-1.0)"), contexts = {"highlight", "book", "both"} },
        { value = "{book_text_section}", text = _("Book Text (with label)"), contexts = {"highlight", "book", "both"} },
        { value = "{book_text}", text = _("Book Text (raw)"), contexts = {"highlight", "book", "both"} },
        { value = "{highlights_section}", text = _("Highlights (with label)"), contexts = {"highlight", "book", "both"} },
        { value = "{highlights}", text = _("Highlights (raw)"), contexts = {"highlight", "book", "both"} },
        { value = "{annotations_section}", text = _("Annotations (with label)"), contexts = {"highlight", "book", "both"} },
        { value = "{annotations}", text = _("Annotations (raw)"), contexts = {"highlight", "book", "both"} },
        { value = "{chapter_title}", text = _("Current Chapter"), contexts = {"highlight", "book", "both"} },
        { value = "{chapters_read}", text = _("Chapters Read Count"), contexts = {"highlight", "book", "both"} },
        { value = "{time_since_last_read}", text = _("Time Since Last Read"), contexts = {"highlight", "book", "both"} },
        { value = "{notebook_section}", text = _("Notebook (with label)"), contexts = {"highlight", "book", "both"} },
        { value = "{notebook}", text = _("Notebook (raw)"), contexts = {"highlight", "book", "both"} },
        -- Full document placeholders
        { value = "{full_document_section}", text = _("Full Document (with label)"), contexts = {"highlight", "book", "both"} },
        { value = "{full_document}", text = _("Full Document (raw)"), contexts = {"highlight", "book", "both"} },
        -- Document cache placeholders (require text extraction + cache to exist)
        { value = "{xray_cache_section}", text = _("X-Ray Cache (with label)"), contexts = {"book", "both"} },
        { value = "{xray_cache}", text = _("X-Ray Cache (raw)"), contexts = {"book", "both"} },
        { value = "{analyze_cache_section}", text = _("Analysis Cache (with label)"), contexts = {"book", "both"} },
        { value = "{analyze_cache}", text = _("Analysis Cache (raw)"), contexts = {"book", "both"} },
        { value = "{summary_cache_section}", text = _("Summary Cache (with label)"), contexts = {"book", "both"} },
        { value = "{summary_cache}", text = _("Summary Cache (raw)"), contexts = {"book", "both"} },
        -- Surrounding context placeholder (for highlight actions)
        { value = "{surrounding_context_section}", text = _("Surrounding Context (with label)"), contexts = {"highlight", "both"} },
        { value = "{surrounding_context}", text = _("Surrounding Context (raw)"), contexts = {"highlight", "both"} },
    }

    local result = {}
    for _idx,p in ipairs(all_placeholders) do
        for _j,ctx in ipairs(p.contexts) do
            if ctx == context then
                table.insert(result, p)
                break
            end
        end
    end

    -- For general context, show a note
    if context == "general" and #result == 0 then
        table.insert(result, { value = "", text = _("(No placeholders for general context)") })
    end

    return result
end

-- Placeholder selector for wizard
function Placeholders:showPlaceholderSelectorWizard(state)
    local placeholders = self:getPlaceholdersForContext(state.context)

    local buttons = {}

    for _idx,placeholder in ipairs(placeholders) do
        if placeholder.value ~= "" then
            table.insert(buttons, {
                {
                    text = placeholder.text .. "  →  " .. placeholder.value,
                    callback = function()
                        UIManager:close(self.placeholder_dialog)
                        -- Append placeholder to action prompt
                        state.prompt = (state.prompt or "") .. placeholder.value
                        self:showStep3_ActionPrompt(state)
                    end,
                },
            })
        end
    end

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.placeholder_dialog)
                self:showStep3_ActionPrompt(state)
            end,
        },
    })

    self.placeholder_dialog = ButtonDialog:new{
        title = _("Insert Placeholder"),
        buttons = buttons,
        tap_close_callback = function()
            self:showStep3_ActionPrompt(state)
        end,
    }

    UIManager:show(self.placeholder_dialog)
end

return Placeholders
