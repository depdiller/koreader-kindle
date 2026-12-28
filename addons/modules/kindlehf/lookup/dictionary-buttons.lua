local ButtonDialog = require("ui/widget/buttondialog")
local UIManager = require("ui/uimanager")
local Screen = require("device").screen
local BD = require("ui/bidi")
local Size = require("ui/size")
local _ = require("gettext")
local util = require("util")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")

local Buttons = {}

local function menuViewport(frame)
    local inset = Layout.frameClearance() - Size.padding.small
    return { x = frame.x + inset, y = 0, w = frame.w - 2 * inset, h = Screen:getHeight() }
end

local function menuWidth(frame)
    return math.min(Screen:scaleBySize(356), frame.w - 2 * Layout.frameClearance())
end

local function showAssistantActions(dict, actions)
    if dict._assistant_actions_menu then return end
    local trigger = dict.button_table:getButtonById("koa_dictionary_more")
    local frame = dict.dict_frame.dimen
    local menu
    local buttons = {}
    for _, action in ipairs(actions) do
        buttons[#buttons + 1] = {
            id = action.id,
            text = action.text,
            callback = function()
                menu:onClose()
                action.callback()
            end,
        }
    end
    local max_width = menuWidth(frame)
    local rows, width = require("koassistant_ui.action_grid").layout(buttons, max_width)
    menu = ButtonDialog:new{
        width = width,
        buttons = rows,
        onCloseWidget = function(closing)
            dict.menu_opened[closing] = nil
            return ButtonDialog.onCloseWidget(closing)
        end,
    }
    Layout.attach(menu, trigger.dimen, {
        prefer_down = true,
        parents = { dict.button_table.dimen },
        viewport = menuViewport(frame),
    }, dict)
    dict.menu_opened[menu] = true
    Windows.show(dict, menu, "_assistant_actions_menu")
end

local function assistantButton(dict, actions, navigable, width, target)
    for _, button in ipairs(actions) do
        button.text = button.compact_label
        button.font_bold = false
    end
    local assistant = Layout.actionOrMenu(actions, Layout.compactTrigger{
        id = "koa_dictionary_more",
        text = _("AI…"),
        font_size = 18,
        callback = function() showAssistantActions(dict, actions) end,
    })
    local direct_pair = not navigable and assistant and not assistant.compact_trigger
    if assistant then
        assistant.font_size = assistant.font_size or 18
        if direct_pair then assistant.label_padding = Size.padding.large end
        assistant.width = math.min(Layout.measure(assistant, target), width)
    end
    return assistant, direct_pair
end

local function vocabularyWidth(target)
    -- Reserve the unsaved label even for a saved word, so the arrows stay put.
    return Layout.measure({
        text = _("Add to Vocabulary"),
        font_face = "cfont",
        font_size = 18,
        font_bold = true,
        label_padding = Size.padding.button + Size.margin.default,
    }, target)
end

local function navigation(prev, next, target)
    local mirrored = BD.mirroredUILayout()
    prev.text, next.text = nil, nil
    prev.icon = mirrored and "chevron.right" or "chevron.left"
    next.icon = mirrored and "chevron.left" or "chevron.right"
    prev.width, next.width = target, target
end

function Buttons.rows(Toolbar, dict, buttons, width)
    local groups = Toolbar.group(buttons, #dict.results)
    local result, toolbar = groups.rows, {}
    local prev, next, vocab = groups.prev_dict, groups.next_dict, groups.vocabulary
    local navigable = groups.navigate
    local target = Layout.target()
    local height = Layout.buttonHeight()
    local assistant, direct_pair = assistantButton(dict, groups.actions, navigable, width, target)
    if vocab then vocab.font_bold = true end
    local custom = package.loaded.kindle_layout_actions
    if custom and custom.custom("dict") then
        if navigable then navigation(prev, next, target) end
        return custom.dictionary(dict, buttons, groups, assistant, width)
    end
    if custom then custom.protect(dict, vocab) end
    local plan = Toolbar.fit(width, target, Size.line.medium, navigable,
        vocab and vocabularyWidth(target), assistant and assistant.width, direct_pair)

    local function add(button)
        if not button then return end
        button.height = height
        button.font_size = button.font_size or 18
        button.font_bold = button.font_bold == true
        toolbar[#toolbar + 1] = button
    end
    if plan.separate_vocab then
        add(vocab)
        result[#result + 1] = toolbar
        toolbar = {}
        vocab = nil
    end
    if plan.separate_assistant then
        add(assistant)
        result[#result + 1] = toolbar
        toolbar = {}
        assistant = nil
    end
    if plan.vocab_width then vocab.width = plan.vocab_width end
    if plan.assistant_width then assistant.width = plan.assistant_width end
    if navigable then
        navigation(prev, next, target)
        add(prev)
    end
    add(vocab)
    add(assistant)
    if navigable then add(next) end
    if #toolbar > 0 then result[#result + 1] = toolbar end
    return result
end

function Buttons.definition(dict, text_widget, hold_pos, icons, labels)
    local custom = package.loaded.kindle_layout_actions
    local frame = dict.dict_frame.dimen
    local groups, flip = { icons, labels }
    if custom then groups, flip = custom.rows("article", groups, dict) end
    local rows, width = Layout.selectionRows(groups[1], groups[2], menuWidth(frame), nil, true)
    if flip then rows = custom.flip(rows, #groups[1]) end
    local popup = ButtonDialog:new{
        width = width,
        buttons = rows,
        onCloseWidget = function(closing)
            if not closing.keep_selection and not Windows.isClosing(dict) then
                dict:clearDictionaryHighlight()
            end
            return ButtonDialog.onCloseWidget(closing)
        end,
    }
    Layout.installWrappedLabels(popup)
    Layout.attach(popup, { x = hold_pos.x, y = hold_pos.y, w = 1, h = 1 }, {
        selection = Layout.textSelection(text_widget),
        keep_selection_visible = true,
        protected = { dict.dict_title.dimen, dict.lookup_word_text.dimen, dict.button_table.dimen },
        viewport = menuViewport(frame),
    }, dict)
    return popup
end

function Buttons.bindDefinition(self, hold_release, showDefinition)
    local lookup_selection = hold_release.args
    local book_highlight = self.highlight
    local orig_onGesture = self.onGesture
    self.onGesture = function(inst, ev)
        if ev.ges ~= "hold_release" then return orig_onGesture(inst, ev) end
        inst._last_hold_pos = ev.pos
        local ok, handled = pcall(orig_onGesture, inst, ev)
        inst._last_hold_pos = nil
        if not ok then error(handled, 0) end
        return handled
    end
    hold_release.args = function(text, hold_duration)
        local hold_pos = self._last_hold_pos
        self._last_hold_pos = nil
        if not hold_pos then return lookup_selection(text, hold_duration) end

        if self._definition_popup then
            self._definition_popup.keep_selection = true
            UIManager:close(self._definition_popup)
        end
        text = util.cleanupSelectedText(text)
        if text == "" then return self:clearDictionaryHighlight() end
        showDefinition(self, book_highlight, lookup_selection, text, hold_pos)
    end
end

return Buttons
