local lfs = require("libs/libkoreader-lfs")

local Stats = {}

--- Get reading statistics.
-- @return table { chapters_read, chapter_title, time_since_last_read, last_read_timestamp }
function Stats:getReadingStats()
    local result = {
        chapters_read = "0",
        chapter_title = "(Chapter unavailable)",
        time_since_last_read = "Recently",
        last_read_timestamp = nil,
    }

    if not self:isAvailable() then
        return result
    end

    -- Get current chapter title from TOC
    local success_chapter, chapter_info = pcall(function()
        if self.ui.toc then
            local current_page
            if self.ui.document.info.has_pages then
                current_page = self.ui.view and self.ui.view.state and self.ui.view.state.page
            else
                local current_xp = self.ui.document:getXPointer()
                if current_xp then
                    current_page = self.ui.document:getPageFromXPointer(current_xp)
                end
            end

            if current_page then
                local title = self.ui.toc:getTocTitleByPage(current_page)
                if title and title ~= "" then
                    return { title = title }
                end
            end
        end
        return nil
    end)

    if success_chapter and chapter_info then
        result.chapter_title = chapter_info.title
    end

    -- Calculate chapters read (approximate from TOC)
    local success_count, chapters = pcall(function()
        if self.ui.toc and self.ui.toc.toc then
            local toc = self.ui.toc.toc
            local current_page
            if self.ui.document.info.has_pages then
                current_page = self.ui.view and self.ui.view.state and self.ui.view.state.page or 1
            else
                local current_xp = self.ui.document:getXPointer()
                current_page = current_xp and self.ui.document:getPageFromXPointer(current_xp) or 1
            end

            local count = 0
            for _, entry in ipairs(toc) do
                if entry.page and entry.page <= current_page then
                    count = count + 1
                end
            end
            return count
        end
        return 0
    end)

    if success_count then
        result.chapters_read = tostring(chapters)
    end

    -- Get time since last read from file access time
    local success_time, time_info = pcall(function()
        if self.ui.document and self.ui.document.file then
            local attr = lfs.attributes(self.ui.document.file)
            if attr and attr.access then
                local now = os.time()
                local diff_seconds = now - attr.access
                result.last_read_timestamp = attr.access

                -- Format human-readable duration
                if diff_seconds < 60 then
                    return "Just now"
                elseif diff_seconds < 3600 then
                    local minutes = math.floor(diff_seconds / 60)
                    return minutes == 1 and "1 minute ago" or (minutes .. " minutes ago")
                elseif diff_seconds < 86400 then
                    local hours = math.floor(diff_seconds / 3600)
                    return hours == 1 and "1 hour ago" or (hours .. " hours ago")
                else
                    local days = math.floor(diff_seconds / 86400)
                    return days == 1 and "1 day ago" or (days .. " days ago")
                end
            end
        end
        return "Recently"
    end)

    if success_time then
        result.time_since_last_read = time_info
    end

    return result
end

return Stats
