# Происхождение и лицензии

KOAssistant в `plugins/koassistant.koplugin/` основан на upstream v0.19.1 (ревизия `8d701be`) и изменён локально в апреле и мае 2026 года. Изменены `action_service.lua`, `koassistant_dialogs.lua`, `koassistant_settings_schema.lua`, `message_builder.lua`, `stream_handler.lua` и `prompts/{actions,system_prompts,templates}.lua`. См. [GPL-3.0](plugins/koassistant.koplugin/LICENSE) и [уведомление об авторах](plugins/koassistant.koplugin/OWNER).

`overrides/vocabbuilder.patch` меняет поставляемый с KOReader Vocab Builder. К исходному коду KOReader относится [GNU AGPL-3.0](overrides/COPYING). Базовая ревизия `8726233277a86575c3139b7bcb1ce735361dafc9`. [Исходники KOReader v2025.10](https://github.com/koreader/koreader/tree/v2025.10).
