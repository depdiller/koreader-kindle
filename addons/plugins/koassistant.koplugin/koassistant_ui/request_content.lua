local util = require("util")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local Request = require("koassistant_request")

return function(selection, nearby, options, markPassage)
  local sections, html = {}, {}
  local function addSection(title, body, is_quote)
    sections[#sections + 1] = title ~= "" and title .. "\n" .. body or body
    html[#html + 1] = '<div class="request-section">'
      .. (title ~= "" and '<h2>' .. util.htmlEscape(title) .. '</h2>' or '')
      .. (is_quote and '<div class="request-quote">' or '')
      .. (body ~= "" and '<p>' .. util.htmlEscape(body):gsub("\n", "<br/>") .. '</p>' or '')
      .. (is_quote and '</div>' or '') .. '</div>'
  end
  local book = options.book
  if book and book.title and not options.compact then
    local author = book.author and book.author ~= "" and "\n" .. book.author or ""
    addSection(_("Book"), book.title .. author)
  end
  local before, after = Request.splitNearbySelection(selection, nearby)
  local has_nearby = Request.hasNearbyText(selection, nearby, util.trim)
  if options.sent_sources then
    local kinds = {
      { "selection", _("Selected text") },
      { "nearby", _("Nearby text") },
      { "page", _("Page text") },
      { "book", _("Book text") },
      { "summary", _("Document summary") },
      { "highlights", _("Highlights") },
      { "annotations", _("Annotations") },
    }
    local excerpt_heading = _("%1 (excerpt)")
    for _, entry in ipairs(kinds) do
      local kind, label = unpack(entry)
      for _, source in ipairs(options.sent_sources) do
        if source.kind == kind then
          local excerpt = source.text
          if kind == "nearby" then
            local preceding, following = Request.splitNearbySelection(selection, excerpt)
            if preceding then excerpt = util.trim(preceding .. "[…]" .. following) end
          end
          local heading = source.truncated and T(excerpt_heading, label) or label
          addSection(heading, excerpt, true)
        end
      end
    end
  elseif options.regenerate then
    local excerpt = before and before .. (#selection > 256 and "[…]" or markPassage(selection)) .. after or nearby
    addSection(options.was_sent and _("Nearby text used") or _("Nearby text available"), excerpt, true)
  else
    if (not before or not has_nearby) and selection and selection ~= "" then
      addSection(options.compact and not has_nearby and "" or _("Selected passage"), selection, true)
    end
    if has_nearby then
      addSection(options.compact and "" or _("Nearby text"), before and before .. markPassage(selection) .. after or nearby, true)
    end
  end
  return sections, html, has_nearby
end
