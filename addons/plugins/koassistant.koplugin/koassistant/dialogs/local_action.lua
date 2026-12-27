local InfoMessage = require("ui/widget/infomessage")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local showCrossSectionResults = require("koassistant.dialogs.xray_sections")
local showXrayResults = require("koassistant.dialogs.xray_results")

-- Handle local X-Ray lookup: search cached X-Ray data for the query
-- @param override_best table|nil Pre-selected X-Ray result (from selection popup callback)
local function handleLocalXrayLookup(ui, query, document_path, book_metadata, config, plugin, cleanup_widgets, override_best)
    local logger = require("logger")
    logger.info("KOAssistant: Local X-Ray lookup for: " .. tostring(query))

    if not document_path then
        UIManager:show(InfoMessage:new{
            text = _("No book open. X-Ray lookup requires an open book."),
            timeout = 3,
        })
        return
    end

    local ActionCache = require("koassistant_action_cache")
    local doc = ui and ui.document

    -- Cross-section search: when multiple X-Rays exist and no override, search all
    if not override_best then
        local sections = ActionCache.getSectionXrays(document_path)
        local main = ActionCache.getXrayCache(document_path)
        local total_xrays = #sections + (main and main.result and 1 or 0)

        if total_xrays == 0 then
            UIManager:show(InfoMessage:new{
                text = _("No X-Ray cache found for this book. Generate one first via the X-Ray action."),
                timeout = 4,
            })
            return
        end

        if total_xrays > 1 then
            -- Multiple X-Rays: search across all (name + alias only for lookup)
            local grouped = ActionCache.searchAllXrays(document_path, query, doc, { skip_description = true })
            if #grouped == 0 then
                -- No results anywhere
                UIManager:show(InfoMessage:new{
                    text = T(_("No results for \"%1\" across %2 X-Rays."), query, total_xrays),
                    timeout = 5,
                })
                return
            elseif #grouped == 1 then
                -- Results in only 1 X-Ray: use standard single-X-Ray flow
                override_best = {
                    entry = grouped[1].cache_entry,
                    key = grouped[1].key,
                    is_section = grouped[1].is_section,
                    label = grouped[1].label,
                }
                -- Fall through to existing single-X-Ray handling below
            else
                -- Results in multiple X-Rays: show cross-section results
                showCrossSectionResults(grouped, query, ui, config, plugin, book_metadata, cleanup_widgets)
                return
            end
        end
    end

    -- Find best X-Ray: prefer section covering current page, fall back to main
    local best = override_best or ActionCache.findBestXray(document_path, doc)

    if not best then
        UIManager:show(InfoMessage:new{
            text = _("No X-Ray cache found for this book. Generate one first via the X-Ray action."),
            timeout = 4,
        })
        return
    end

    -- Multiple sections available: let user pick which one to search
    if best.needs_selection then
        local ButtonDialog = require("ui/widget/buttondialog")
        local sec_selector
        local btn_rows = {}
        for _idx, sec in ipairs(best.sections) do
            local page_info = ActionCache.reconvertPageSummary(sec.data, doc)
            local label = sec.label
            if page_info ~= "" then
                label = label .. " (" .. page_info .. ")"
            end
            local captured_sec = sec
            table.insert(btn_rows, {{
                text = label,
                callback = function()
                    UIManager:close(sec_selector)
                    handleLocalXrayLookup(ui, query, document_path, book_metadata, config, plugin, cleanup_widgets,
                        { entry = captured_sec.data, key = captured_sec.key, is_section = true, label = captured_sec.label })
                end,
            }})
        end
        sec_selector = ButtonDialog:new{
            title = T(_("Look up \"%1\" in which X-Ray?"), query),
            buttons = btn_rows,
        }
        UIManager:show(sec_selector)
        return
    end
    showXrayResults(best, ui, query, book_metadata, config, plugin, cleanup_widgets)
end

-- Dispatch a local (non-AI) action handler
local function handleLocalAction(handler_name, ui, highlighted_text, document_path, book_metadata, config, plugin, source_widget)
    local logger = require("logger")

    if handler_name == "xray_lookup" then
        -- Keep visible windows available for book search without owning their lifetime.
        local cleanup_widgets = setmetatable({ source_widget }, { __mode = "v" })
        handleLocalXrayLookup(ui, highlighted_text, document_path, book_metadata, config, plugin, cleanup_widgets)
    else
        logger.warn("KOAssistant: Unknown local handler: " .. tostring(handler_name))
        UIManager:show(InfoMessage:new{
            text = _("Unknown local action handler"),
            timeout = 2,
        })
    end
end

return handleLocalAction
