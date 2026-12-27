local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

-- Each callback reads the latest settings. A save can happen in another
-- dialog between laying out these buttons and committing a change.
local function commit(plugin, features, sync)
  plugin.settings:saveSetting("features", features)
  plugin.settings:flush()
  if sync then
    plugin[sync](plugin)
  else
    plugin:updateConfigFromSettings()
  end
end

local function temperature(plugin, session, temp, SpinWidget)
  session.leave()
  local spin = SpinWidget:new{
    value = temp,
    value_min = 0,
    value_max = 2,
    value_step = 0.1,
    precision = "%.1f",
    ok_text = _("Set"),
    title_text = _("Temperature"),
    default_value = 0.7,
    callback = function(spin_widget)
      local features = plugin.settings:readSetting("features") or {}
      features.default_temperature = spin_widget.value
      commit(plugin, features)
      session.reopen()
    end,
  }
  UIManager:show(spin)
end

local function toggle(plugin, session, key, sync)
  local features = plugin.settings:readSetting("features") or {}
  features[key] = not features[key]
  commit(plugin, features, sync)
  session.refresh()
end

local function toggleReasoning(plugin, session)
  local features = plugin.settings:readSetting("features") or {}
  local show_hint = not features.enable_reasoning and not features._reasoning_hint_shown
  features.enable_reasoning = not features.enable_reasoning
  if show_hint then
    features._reasoning_hint_shown = true
  end
  commit(plugin, features)
  session.refresh()
  -- One-time info on first enable
  if show_hint then
    UIManager:show(InfoMessage:new{
      text = _("Reasoning enhances response quality for complex tasks at the cost of higher latency and token usage.\n\nThis toggle controls providers where reasoning can be fully enabled or disabled:\n\n• Anthropic: Adaptive thinking (4.6+) / Extended thinking\n• Gemini: Thinking budget (2.5) / Thinking depth (3)\n• OpenAI: Reasoning for GPT-5.1+ models\n• DeepSeek: Thinking for V3.2+ models\n• Z.AI: Thinking for GLM-4.5+ models\n• OpenRouter / SambaNova\n\nAlways-on models (o3, GPT-5, Magistral, Grok-3-mini, Sonar, R1) have separate effort controls below the toggle.\n\nCustomize per-provider settings in:\nSettings → Advanced → Reasoning"),
    })
  end
end

local function toggleExtraction(plugin, session)
  local f = plugin.settings:readSetting("features") or {}
  -- First-time guard: must enable via Settings → Privacy & Data first
  if not f._text_extraction_acknowledged then
    local InfoMessage = require("ui/widget/infomessage")
    UIManager:show(InfoMessage:new{
      text = _("To enable text extraction for the first time, go to:\nSettings → Privacy & Data → Text Extraction\n\nAfter that, this toggle will work directly."),
    })
    return
  end
  f.enable_book_text_extraction = not f.enable_book_text_extraction
  commit(plugin, f)
  session.refresh()
end

return function(button_defs, plugin, features, session, E, SpinWidget)
  local temp = features.default_temperature or 0.7
  local reasoning_enabled = features.enable_reasoning == true
  local web_search = features.enable_web_search == true
  local text_extraction = features.enable_book_text_extraction == true
  local highlight_bypass = features.highlight_bypass_enabled
  local dict_bypass = features.dictionary_bypass_enabled

  button_defs["temperature"] = {
    text = E("\u{1F321}\u{FE0F}", T(_("Temp: %1"), string.format("%.1f", temp))),
    callback = function()
      temperature(plugin, session, temp, SpinWidget)
    end,
  }

  button_defs["extended_thinking"] = {
    text = E("\u{1F9E0}", reasoning_enabled and _("Reasoning: ON") or _("Reasoning: OFF")),
    callback = function()
      toggleReasoning(plugin, session)
    end,
  }

  button_defs["web_search"] = {
    text = E("\u{1F50D}", web_search and _("Web Search: ON") or _("Web Search: OFF")),
    callback = function()
      toggle(plugin, session, "enable_web_search")
    end,
  }

  button_defs["h_bypass"] = {
    text = E("\u{26A1}", T(_("Skip highlight menu: %1"), highlight_bypass and _("ON") or _("OFF"))),
    callback = function()
      toggle(plugin, session, "highlight_bypass_enabled", "syncHighlightBypass")
    end,
  }

  button_defs["d_bypass"] = {
    text = E("\u{26A1}", T(_("AI word lookup: %1"), dict_bypass and _("ON") or _("OFF"))),
    callback = function()
      toggle(plugin, session, "dictionary_bypass_enabled", "syncDictionaryBypass")
    end,
  }

  button_defs["text_extraction"] = {
    text = E("\u{1F4C4}", text_extraction and _("Text Extraction: ON") or _("Text Extraction: OFF")),
    callback = function()
      toggleExtraction(plugin, session)
    end,
  }
end
