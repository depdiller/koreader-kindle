local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local XrayParser = require("koassistant_xray_parser")

local Export = {}

function Export:showFullView()
    local ChatGPTViewer = require("koassistant_chatgptviewer")

    local markdown = XrayParser.renderToMarkdown(
        self.xray_data,
        self.metadata.title or "",
        self.metadata.progress or ""
    )

    -- Build title: X-Ray (XX%) - Book Title
    local title = "X-Ray"
    if self.metadata.progress then
        title = title .. " (" .. self.metadata.progress .. ")"
    end
    if self.metadata.title then
        title = title .. " - " .. self.metadata.title
    end

    -- Wrap on_delete to also close the browser since the cache is gone
    local on_delete_fullview
    if self.on_delete then
        local self_ref = self
        on_delete_fullview = function()
            self_ref.on_delete()
            if self_ref.menu then
                UIManager:close(self_ref.menu)
            end
        end
    end

    -- Build inline indicators for reasoning/web search (matching chat viewer style)
    local display_text = markdown
    local indicators = {}
    if self.metadata.used_reasoning then
        table.insert(indicators, "*[Reasoning/Thinking was used]*")
    end
    if self.metadata.web_search_used then
        table.insert(indicators, "*[Web search was used]*")
    end
    if #indicators > 0 then
        display_text = table.concat(indicators, "\n") .. "\n\n" .. markdown
    end

    -- Overlay on top of the menu — closing the viewer returns to the browser
    UIManager:show(ChatGPTViewer:new{
        title = title,
        text = display_text,
        _cache_content = markdown,
        sent_book_sources = self.metadata.sent_book_sources,
        simple_view = true,
        cache_metadata = self.metadata.cache_metadata,
        cache_type_name = "X-Ray",
        on_delete = on_delete_fullview,
        configuration = self.metadata.configuration,
        _info_text = self.metadata.info_popup_text,
        _artifact_file = self.metadata.book_file,
        _artifact_key = "_xray_cache",
        _artifact_book_title = self.metadata.title,
        _artifact_book_author = self.metadata.book_author,
        _book_open = (self.ui and self.ui.document ~= nil),
        _plugin = self.metadata.plugin,
        on_launch_chat = self.metadata.plugin and self.metadata.plugin._buildLaunchChatCallback
            and self.metadata.plugin:_buildLaunchChatCallback(self.metadata.book_file, self.metadata.title, self.metadata.book_author, markdown, _("X-Ray")) or nil,
    })
end

return Export
