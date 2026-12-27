-- Rebuild translated action tables on each public module load. Both require
-- spellings and a language reload must get independent, mutable definitions.
local Constants = require("koassistant_constants")
local _ = require("koassistant_gettext")
local Xray = require("koassistant.catalog.xray.prompts")
local Actions = require("koassistant.catalog.actions.access")()

Actions.highlight = {}
require("koassistant.catalog.actions.passage")(Actions.highlight, _)
require("koassistant.catalog.actions.context")(Actions.highlight, _)
require("koassistant.catalog.actions.lookup")(Actions.highlight, _)

Actions.buildSectionXrayPrompt = Xray.section
Actions.book = {}
require("koassistant.catalog.actions.books")(Actions.book, _)
require("koassistant.catalog.actions.xray")(Actions.book, _, Xray)
require("koassistant.catalog.actions.reflection")(Actions.book, _)
require("koassistant.catalog.actions.discussion")(Actions.book, _)
require("koassistant.catalog.actions.documents")(Actions.book, _)
require("koassistant.catalog.actions.recommendations")(Actions.book, _)

require("koassistant.catalog.actions.collections")(Actions, _)
Actions.special = require("koassistant.catalog.actions.special")(_)

-- Get all actions for a specific context
-- @param context: "highlight", "book", "multi_book", "general"
-- @return table: Array of action definitions
function Actions.getForContext(context)
    local result = {}

    -- Get context-specific actions
    local context_actions = Actions[context] or {}
    for _idx,action in pairs(context_actions) do
        table.insert(result, action)
    end

    -- Add special actions that apply to this context
    for _idx,action in pairs(Actions.special) do
        if action.context == context or
           (action.context == "both" and (context == "highlight" or context == "book")) then
            table.insert(result, action)
        end
    end

    -- Sort alphabetically by action text for predictable ordering
    table.sort(result, function(a, b)
        return (a.text or "") < (b.text or "")
    end)

    return result
end

-- Get a specific action by ID
-- @param action_id: The action's unique identifier
-- @return table or nil: Action definition if found
function Actions.getById(action_id)
    -- Search all context tables using Constants for context names
    local context_tables = {
        Actions[Constants.CONTEXTS.HIGHLIGHT],
        Actions[Constants.CONTEXTS.BOOK],
        Actions[Constants.CONTEXTS.MULTI_BOOK],
        Actions[Constants.CONTEXTS.GENERAL],
        Actions.special
    }
    for _idx, context_table in pairs(context_tables) do
        if context_table[action_id] then
            return context_table[action_id]
        end
    end
    return nil
end

-- Get all built-in actions grouped by context
-- @return table: { highlight = {...}, book = {...}, multi_book = {...}, general = {...} }
function Actions.getAllBuiltin()
    return {
        highlight = Actions.highlight,
        book = Actions.book,
        multi_book = Actions.multi_book,
        general = Actions.general,
        special = Actions.special,
    }
end

-- Determine if an action requires an open book (dynamically inferred)
-- Returns true if action uses any data that requires reading mode
-- Uses centralized OPEN_BOOK_FLAGS list for consistency
-- @param action: Action definition
-- @return boolean: true if action requires an open book
function Actions.requiresOpenBook(action)
    if not action then return false end

    -- Explicit flag takes precedence
    if action.requires_open_book then
        return true
    end

    -- Check all centralized flags
    for _idx, flag in ipairs(Actions.OPEN_BOOK_FLAGS) do
        if action[flag] then
            return true
        end
    end

    return false
end

-- Infer open book flags from prompt/template text
-- Scans for placeholders that require reading mode and returns the flags to set
-- @param prompt_text: The action's prompt or template text
-- @return table: Map of flag_name -> true for inferred flags (empty if none)
function Actions.inferOpenBookFlags(prompt_text)
    if not prompt_text or prompt_text == "" then
        return {}
    end

    local inferred_flags = {}

    -- Scan for all known placeholders
    for placeholder, flag in pairs(Actions.PLACEHOLDER_TO_FLAG) do
        if prompt_text:find(placeholder, 1, true) then -- plain string match
            inferred_flags[flag] = true
        end
    end

    -- Cascade: flags that derive from book text also require use_book_text
    for _idx, flag in ipairs(Actions.REQUIRES_BOOK_TEXT) do
        if inferred_flags[flag] then
            inferred_flags["use_book_text"] = true
            break
        end
    end

    -- Cascade: flags that derive from highlights also require use_highlights
    for _idx, flag in ipairs(Actions.REQUIRES_HIGHLIGHTS) do
        if inferred_flags[flag] then
            inferred_flags["use_highlights"] = true
            break
        end
    end

    -- Cascade: annotations imply highlights (you can't have notes without highlighted text)
    if inferred_flags["use_annotations"] then
        inferred_flags["use_highlights"] = true
    end

    return inferred_flags
end

-- Check if an action's requirements are met
-- @param action: Action definition
-- @param metadata: Available metadata (title, author, has_open_book, etc.)
--   - has_open_book: nil = don't filter (management mode), false = filter, true = show all
-- @return boolean: true if requirements are met
function Actions.checkRequirements(action, metadata)
    metadata = metadata or {}

    -- Check if action requires an open book (for reading data access)
    -- Uses dynamic inference from flags, not just explicit requires_open_book
    -- Only filter when has_open_book is explicitly false (not nil - nil means management mode)
    if Actions.requiresOpenBook(action) and metadata.has_open_book == false then
        return false
    end

    return true
end

-- Get API parameters for an action, with defaults
-- @param action: Action definition
-- @param defaults: Default API parameters
-- @return table: Merged API parameters
function Actions.getApiParams(action, defaults)
    defaults = defaults or {}
    local params = {}

    -- Start with defaults
    for k, v in pairs(defaults) do
        params[k] = v
    end

    -- Override with action-specific params
    if action and action.api_params then
        for k, v in pairs(action.api_params) do
            params[k] = v
        end
    end

    return params
end

return Actions
