local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local _ = require("koassistant_gettext")
local ChatGPTViewer = require("koassistant_chatgptviewer")

local Windows = {}

function Windows.active()
    return _G.ActiveChatViewer
end

function Windows.shown(source)
    return UIManager:isWidgetShown(source)
end

function Windows.dismiss(active)
    UIManager:close(active)
    if _G.ActiveChatViewer == active then _G.ActiveChatViewer = nil end
end

function Windows.failed(active, failure)
    active:showRequestFailure(failure)
end

function Windows.partial(text, failure)
    ChatGPTViewer.showPartialResponse(text, failure)
end

function Windows.unknown()
    return _("Unknown error")
end

function Windows.error(message)
    UIManager:show(InfoMessage:new{ text = _("Error: ") .. message, timeout = 3 })
end

return Windows
