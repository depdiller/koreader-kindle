local Device = require("device")
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")
local Notification = require("ui/widget/notification")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local function button(text, callback)
    return {
        text = text,
        callback = callback,
        height = math.ceil(9.6 * (Device:getDeviceScreenDPI() or Device.screen:getDPI()) / 25.4),
    }
end

local function notify(text)
    UIManager:show(Notification:new{ text = text })
end

-- Selection and reader, when supplied, belong to the result's originating book.
local function saveVocabularySelection(word, text, reader, selection, options)
    local notes = package.loaded.vocab_notes
    if not word or word == "" or not text or text == "" then
        notify(_("Select a word and its definition first."))
        return
    end
    if not notes then
        notify(_("Vocabulary is unavailable."))
        return
    end
    options = type(options) == "table" and options or {}
    local captured, entry = pcall(notes.capture, word, text, reader, selection)
    if not captured then
        logger.warn("Vocabulary selection could not capture its source:", entry)
        notify(_("Unable to read the definition source."))
        return
    end

    local function sourceLabel(card)
        return card.book_title and card.book_title ~= "" and card.book_title or _("No book source")
    end

    local function excerpt(text, max_lines)
        local remaining = text:gsub("[\r\n]+", " ")
        local lines = {}
        for index = 1, max_lines do
            local line = TextWidget:new{
                text = remaining,
                face = Font:getFace("x_smallinfofont"),
                max_width = math.floor(Device.screen:getWidth() * 0.75),
                truncate_with_ellipsis = index == max_lines,
            }
            local fitted, ellipsis = line:getFittedText()
            line:free()
            if ellipsis ~= nil and fitted:match("%S$") and remaining:sub(#fitted + 1, #fitted + 1):match("%S") then
                fitted = fitted:match("^(%S.-)%s+%S+$") or fitted
            end
            lines[index] = ellipsis and fitted .. "…" or fitted
            if fitted == remaining or #fitted == 0 then break end
            remaining = remaining:sub(#fitted + 1):gsub("^ +", "")
        end
        return table.concat(lines, "\n")
    end

    local function preview(title, card)
        UIManager:show(TextViewer:new{
            title = title,
            text = table.concat({ card.word, sourceLabel(card), card.note or "" }, "\n\n"),
            justified = false,
        })
    end

    local compare
    local function save(expected, dialog)
        local saved, result = notes.saveDefinition(entry, expected)
        if saved then
            if dialog then UIManager:close(dialog) end
            if options.on_saved then options.on_saved() end
            notify(result == "unchanged" and _("Definition already in Vocabulary.")
                or _("Definition saved to Vocabulary."))
        elseif saved == false then
            if dialog then UIManager:close(dialog) end
            compare(result)
        else
            logger.warn("Vocabulary selection could not be saved:", result)
            notify(_("Unable to save the definition."))
        end
    end

    function compare(current)
        local dialog
        local body = T(_("Current definition\n%1\n%2\n\nNew definition\n%3\n%4"),
            excerpt(current.note or "", 2), excerpt(sourceLabel(current), 1),
            excerpt(entry.note, 2), excerpt(sourceLabel(entry), 1))
        local replace = entry.source and entry.source ~= current.source
            and _("Replace definition + source") or _("Replace definition")
        if not entry.source and current.source then
            body = body .. "\n\n" .. _("The current book source will be kept.")
        end
        dialog = TextViewer:new{
            title = _("Compare definitions"),
            text = body,
            justified = false,
            buttons_table = {
                {
                    button(_("Read current"), function() preview(_("Current definition"), current) end),
                    button(_("Read new"), function() preview(_("New definition"), entry) end),
                },
                {
                    button(_("Keep current"), function() UIManager:close(dialog) end),
                    button(replace, function() save(current, dialog) end),
                },
            },
        }
        UIManager:show(dialog)
    end

    save()
end

package.loaded.vocab_selection = saveVocabularySelection
