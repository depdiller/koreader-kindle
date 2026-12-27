local Request = require("koassistant_request")

-- Compute the effective language after the network callback resumes, while
-- preserving the selection and surrounding text captured before dismissal.
return function(configuration, action, features, selection_data, context, context_mode)
  local SystemPrompts = require("prompts.system_prompts")
  local dict_language = SystemPrompts.getEffectiveDictionaryLanguage({
    dictionary_language = features.dictionary_language,
    translation_language = features.translation_language,
    translation_use_primary = features.translation_use_primary,
    interaction_languages = features.interaction_languages,
    user_languages = features.user_languages,
    primary_language = features.primary_language,
  })
  return Request.dictionary(configuration, action, features, dict_language, selection_data, context, context_mode)
end
