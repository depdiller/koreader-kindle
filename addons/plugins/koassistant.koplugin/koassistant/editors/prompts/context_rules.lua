local ContextRules = {}

-- Check if a context is gesture-compatible (can be registered as a gesture)
-- Only book and general contexts are compatible - highlight requires text selection,
-- multi_book requires file browser multi-select
function ContextRules:isGestureCompatibleContext(context)
    return context == "book" or context == "general" or context == "book+general"
end

-- Check if a context includes highlight context (where include_book_context applies)
function ContextRules:contextIncludesHighlight(context)
    return context == "highlight" or context == "both" or context == "both+general" or context == "highlight+general"
end

-- Check if a context includes book context (where context extraction flags apply)
function ContextRules:contextIncludesBook(context)
    return context == "book" or context == "both" or context == "both+general" or context == "book+general"
end

-- Check if a context can use per-book data (annotations, notebook)
-- These are single-book contexts where per-book data gates make sense
function ContextRules:canUsePerBookData(context)
    return context == "highlight" or context == "book" or context == "both"
        or context == "both+general" or context == "highlight+general" or context == "book+general"
end

-- Determine if an action can use text extraction (runs in reading mode)
-- Used to show/hide the "Allow text extraction" toggle in action settings
-- @param action_or_context: Action table, state table, or context string
-- @param is_new_action: boolean, true if creating a new action (more permissive)
-- @return boolean: true if text extraction toggle should be shown
function ContextRules.allowExtraction(action_or_context, is_new_action, requiresOpenBook)
    local action = type(action_or_context) == "table" and action_or_context or nil
    local context = action and action.context or action_or_context
    if ContextRules:contextIncludesHighlight(context) then
        return true
    end
    if ContextRules:contextIncludesBook(context) then
        -- Existing book actions may also be available outside the reader.
        if is_new_action then return true end
        if action then return requiresOpenBook(action) end
    end
    return false
end

-- Get default system prompt for a context
-- For compound contexts (both), returns nil since the actual default varies by trigger
function ContextRules:getDefaultSystemPrompt(context)
    local defaults = {
        highlight = "You are a helpful reading assistant. The user has highlighted text from a book and wants help understanding or exploring it.",
        book = "You are an AI assistant helping with questions about books. The user has selected a book from their library and wants to know more about it.",
        multi_book = "You are an AI assistant helping analyze and compare books. The user has selected multiple books from their library and wants insights about the collection.",
        general = "You are a helpful AI assistant ready to engage in conversation, answer questions, and help with various tasks.",
        -- Compound contexts don't have a single default - it varies by how the prompt is triggered
        both = nil,
        all = nil,
    }
    return defaults[context]
end

return ContextRules
