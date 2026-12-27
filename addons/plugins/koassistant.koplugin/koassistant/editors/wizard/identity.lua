local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Drafts = require("koassistant.editors.prompts.drafts")
local ReadingOptions = require("koassistant.editors.prompts.reading_options")

local Identity = {}

-- Wizard Step 1: Enter prompt name and select context
function Identity:showPromptEditor(existing_prompt)
    self:showStep1_NameAndContext(Drafts.wizard(existing_prompt))
end

-- Step 1: Name and Context selection
function Identity:showStep1_NameAndContext(state)
    local is_edit = state.existing_prompt ~= nil

    -- Build button rows
    local button_rows = {}

    -- Row 1: Cancel, Context, Next
    table.insert(button_rows, {
        {
            text = _("Cancel"),
            id = "close",
            callback = function()
                UIManager:close(self.step1_dialog)
            end,
        },
        {
            text = _("Context: ") .. (state.context and self:getContextDisplayName(state.context) or _("Not set")),
            callback = function()
                state.name = self.step1_dialog:getInputText()
                UIManager:close(self.step1_dialog)
                self:showContextSelectorWizard(state)
            end,
        },
        {
            text = _("Next →"),
            callback = function()
                local name = self.step1_dialog:getInputText()
                if name == "" then
                    UIManager:show(InfoMessage:new{
                        text = _("Please enter a prompt name"),
                    })
                    return
                end
                if not state.context then
                    UIManager:show(InfoMessage:new{
                        text = _("Please select a context first"),
                    })
                    return
                end
                state.name = name
                UIManager:close(self.step1_dialog)
                self:showStep2_Behavior(state)
            end,
        },
    })

    -- Row 2: Book Info toggle (only for contexts that include highlight)
    if state.context and self:contextIncludesHighlight(state.context) then
        local checkbox = state.include_book_context and "☑ " or "☐ "
        table.insert(button_rows, {
            {
                text = checkbox .. _("Include book info"),
                callback = function()
                    state.name = self.step1_dialog:getInputText()
                    state.include_book_context = not state.include_book_context
                    UIManager:close(self.step1_dialog)
                    self:showStep1_NameAndContext(state)
                end,
            },
        })
    end

    -- Row 3: Skip language | Skip domain (two columns)
    local lang_checkbox = state.skip_language_instruction and "☑ " or "☐ "
    local domain_checkbox = state.skip_domain and "☑ " or "☐ "
    table.insert(button_rows, {
        {
            text = lang_checkbox .. _("Skip language"),
            callback = function()
                state.name = self.step1_dialog:getInputText()
                state.skip_language_instruction = not state.skip_language_instruction
                UIManager:close(self.step1_dialog)
                self:showStep1_NameAndContext(state)
            end,
        },
        {
            text = domain_checkbox .. _("Skip domain"),
            callback = function()
                state.name = self.step1_dialog:getInputText()
                state.skip_domain = not state.skip_domain
                UIManager:close(self.step1_dialog)
                self:showStep1_NameAndContext(state)
            end,
        },
    })

    -- Row 4: Add to Highlight Menu | Add to Dictionary Popup (two columns, highlight contexts only)
    if state.context and self:contextIncludesHighlight(state.context) then
        local highlight_checkbox = state.add_to_highlight_menu and "☑ " or "☐ "
        local dict_checkbox = state.add_to_dictionary_popup and "☑ " or "☐ "
        table.insert(button_rows, {
            {
                text = highlight_checkbox .. _("Highlight Menu"),
                callback = function()
                    state.name = self.step1_dialog:getInputText()
                    state.add_to_highlight_menu = not state.add_to_highlight_menu
                    UIManager:close(self.step1_dialog)
                    self:showStep1_NameAndContext(state)
                end,
            },
            {
                text = dict_checkbox .. _("Dictionary Popup"),
                callback = function()
                    state.name = self.step1_dialog:getInputText()
                    state.add_to_dictionary_popup = not state.add_to_dictionary_popup
                    UIManager:close(self.step1_dialog)
                    self:showStep1_NameAndContext(state)
                end,
            },
        })
    end

    local reading = ReadingOptions.buttons(self, state, state, function()
        UIManager:close(self.step1_dialog)
        self:showStep1_NameAndContext(state)
    end, function()
        state.name = self.step1_dialog:getInputText()
    end)
    for _, button in ipairs(reading) do
        table.insert(button_rows, { button })
    end

    -- View mode selector (for highlight contexts - affects result display)
    if state.context and self:contextIncludesHighlight(state.context) then
        table.insert(button_rows, {
            {
                text = _("View: ") .. self:getViewModeDisplayText(state),
                callback = function()
                    state.name = self.step1_dialog:getInputText()
                    self.step1_dialog:onCloseKeyboard()
                    self:showViewModeSelector(state, function()
                        UIManager:close(self.step1_dialog)
                        self:showStep1_NameAndContext(state)
                    end)
                end,
            },
        })
    end

    -- Build description based on context
    local description = _("Example: 'Summarize', 'Explain Simply', 'Find Themes'")
    if state.context then
        local info = self:getContextInfo(state.context, state.include_book_context)
        if info and info.includes then
            description = description .. "\n\n" .. info.includes
        end
    end

    self.step1_dialog = InputDialog:new{
        title = is_edit and _("Edit Action - Name") or _("Step 1/3: Name & Context"),
        input = state.name,
        input_hint = _("Enter a short name (shown as button)"),
        description = description,
        buttons = button_rows,
    }

    UIManager:show(self.step1_dialog)
    self.step1_dialog:onShowKeyboard()
end

return Identity
