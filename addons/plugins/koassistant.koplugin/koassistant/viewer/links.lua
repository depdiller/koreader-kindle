local BD = require("ui/bidi")
local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Notification = require("ui/widget/notification")
local Screen = require("device").screen
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

-- Show link options dialog
-- Delegates to KOReader's ReaderLink when available (gets all registered plugin
-- buttons like Wallabag, Wikipedia, etc.), falls back to basic dialog otherwise.
local function showLinkDialog(link_url)
    if not link_url then return end

    -- When a book is open, delegate to ReaderLink's external link dialog.
    -- This gives us all registered plugin buttons (Wallabag, Wikipedia, etc.)
    local ReaderUI = require("apps/reader/readerui")
    local reader_ui = ReaderUI.instance
    if reader_ui and reader_ui.link then
        reader_ui.link:onGoToExternalLink(link_url)
        return
    end

    -- Fallback: basic dialog when no book is open (file browser, general chat)
    local QRMessage = require("ui/widget/qrmessage")

    local link_dialog
    local buttons = {}

    table.insert(buttons, {
        {
            text = _("Copy"),
            callback = function()
                Device.input.setClipboardText(link_url)
                UIManager:close(link_dialog)
                UIManager:show(Notification:new{
                    text = _("Link copied to clipboard"),
                })
            end,
        },
        {
            text = _("Show QR code"),
            callback = function()
                UIManager:close(link_dialog)
                UIManager:show(QRMessage:new{
                    text = link_url,
                    width = Screen:getWidth(),
                    height = Screen:getHeight(),
                })
            end,
        },
    })

    -- Add Wallabag if the plugin is loaded (works from file browser too)
    local row2 = {}
    local FileManager = require("apps/filemanager/filemanager")
    local fm = FileManager.instance
    if fm and fm.wallabag then
        local Event = require("ui/event")
        table.insert(row2, {
            text = _("Add to Wallabag"),
            callback = function()
                UIManager:close(link_dialog)
                UIManager:broadcastEvent(Event:new("AddWallabagArticle", link_url))
            end,
        })
    end

    if Device:canOpenLink() then
        table.insert(row2, {
            text = _("Open in browser"),
            callback = function()
                UIManager:close(link_dialog)
                Device:openLink(link_url)
            end,
        })
    end

    if #row2 > 0 then
        table.insert(buttons, row2)
    end

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(link_dialog)
            end,
        },
    })

    link_dialog = ButtonDialog:new{
        title = T(_("External link:\n\n%1"), BD.url(link_url)),
        buttons = buttons,
    }
    UIManager:show(link_dialog)
end

-- Handle link taps in HTML content
local function handleLinkTap(link)
    if link and link.uri then
        showLinkDialog(link.uri)
    end
end

return handleLinkTap
