# KOAssistant и отдельные плагины

_Происхождение найденных копий, архитектура KOAssistant 0.19.1 и границы восстановления._

---

## 📦 Происхождение

| Плагин | Локальная исходная копия и архив | Результат сверки |
| --- | --- | --- |
| KOAssistant | `Downloads/koassistant.koplugin/`, `koassistant.koplugin.zip` | Релиз `v0.19.1` (`8d701be`). Из 155 файлов архива 147 совпадают побайтно, восемь Lua-файлов изменены. В рабочей папке дополнительно лежали `.claude/settings.local.json` и три `.DS_Store`. [Релиз KOAssistant](https://github.com/zeeyado/koassistant.koplugin/releases/tag/v0.19.1) |
| SimpleUI | `Downloads/simpleui.koplugin/`, `simpleui.koplugin-main.zip` | Все 62 файла архива совпадают. Версия `_meta.lua` — `1.3.5`. ZIP скачан из `main` официального репозитория, в комментарии ZIP указан Git SHA `053d81bcb0dee80e2be85eb67eb1b1aff70cf52f`. Установочная папка переименована в `simpleui.koplugin`. [Репозиторий SimpleUI](https://github.com/doctorhetfield-cmd/simpleui.koplugin) |
| Project: Title | `Downloads/projecttitle.koplugin/`, `ProjectTitle-2025-10-v3-6.zip` | Все 70 файлов архива совпадают. Релиз `2025.10-v3.6` (`3b5c14a`) рассчитан на KOReader 2025.10. В `Downloads` сохранился также отдельный архив `ProjectTitle-2026-03-v3-7.zip` для другой версии KOReader. [Релиз Project: Title](https://github.com/joshuacant/ProjectTitle/releases/tag/2025.10-v3.6) |

KOAssistant восстанавливается из [снимка плагина в `addons`](../addons/plugins/koassistant.koplugin/). Архив `old-claude.zip` содержит заметку `reference_koassistant_location.md`, где явно указана отдельная установка на Kindle. Пути `koreader/plugins/` в найденных распакованных сборках 2025.10 и 2026.03 не содержат ни одного из этих трёх плагинов. Установку и фактическую ревизию на подключённом Kindle пока не проверяли. SimpleUI и Project: Title учтены как сторонние зависимости, без локальных правок.

| Архив | SHA-256 исходного ZIP |
| --- | --- |
| `koassistant.koplugin.zip` | `ea714ed9393174f7e0033be1956e4d394b9bb7fdada3ea1292e78f6be1ecdc6d` |
| `simpleui.koplugin-main.zip` | `a5935a46618d46135afeb44419a4af5b222325fc337c565570d2fc35af2cf013` |
| `ProjectTitle-2025-10-v3-6.zip` | `43facc2ab56a4957532fa7536a4294eeeb1eaa6a29e1f40102f7034fbab80b87` |

## 🧩 Архитектура KOAssistant

| Участок | Точка входа и ответственность |
| --- | --- |
| Интеграция с KOReader | [`_meta.lua`](../addons/plugins/koassistant.koplugin/_meta.lua) регистрирует имя `koassistant`. [`main.lua`](../addons/plugins/koassistant.koplugin/main.lua) создаёт `AskGPT` для читалки и файлового менеджера, загружает настройки, регистрирует пункты меню, события Dispatcher и кнопки в контекстных меню. |
| Выбор действия | [`action_service.lua`](../addons/plugins/koassistant.koplugin/action_service.lua) объединяет встроенные действия из [`prompts/actions.lua`](../addons/plugins/koassistant.koplugin/prompts/actions.lua) с переопределениями из настроек и локального `custom_actions.lua`. Объект действия задаёт контекст, шаблон, вариант поведения, флаги включения контекста и параметры модели. |
| Подготовка запроса | [`koassistant_dialogs.lua`](../addons/plugins/koassistant.koplugin/koassistant_dialogs.lua) связывает действие, настройки и контекст. `SystemPrompts.buildUnifiedSystem()` формирует `config.system` из поведения, предметной области, языка и формата. [`MessageBuilder.build()`](../addons/plugins/koassistant.koplugin/message_builder.lua) собирает пользовательское сообщение и подставляет цитату и метаданные. |
| Вызов модели | [`koassistant_gpt_query.lua`](../addons/plugins/koassistant.koplugin/koassistant_gpt_query.lua) выбирает обработчик провайдера. Модули [`koassistant_api/`](../addons/plugins/koassistant.koplugin/koassistant_api/) переводят `config.system`, сообщения и параметры в формат API. Anthropic может добавить признак кэширования системного блока. DeepSeek и совместимые с OpenAI провайдеры передают системный текст сообщением с ролью `system`. |
| Отрисовка | [`stream_handler.lua`](../addons/plugins/koassistant.koplugin/stream_handler.lua) опрашивает дочерний процесс и порциями перерисовывает `StreamText`. [`koassistant_chatgptviewer.lua`](../addons/plugins/koassistant.koplugin/koassistant_chatgptviewer.lua) показывает готовый диалог. [Патч `23-koa-popup.lua`](../addons/patches/23-koa-popup.lua) меняет обработку выделения в этом виджете после загрузки плагина. |

Плагин устанавливается в `koreader/plugins/koassistant.koplugin/`. `_meta.lua` и `main.lua` находятся прямо в этой папке. Обновлятор штатного релиза ориентируется на релизы upstream, поэтому для установки восстановленной ревизии и отката используйте версионированный снимок проекта. [Инструкция KOAssistant для версии v0.19.1](https://github.com/zeeyado/koassistant.koplugin/blob/v0.19.1/README.md#1-install-the-plugin)

## 🔍 Изменения относительно релиза v0.19.1

| Файл | Изменение и причина |
| --- | --- |
| [`koassistant_settings_schema.lua`](../addons/plugins/koassistant.koplugin/koassistant_settings_schema.lua) | Добавляет `features.output_format` в Content Format. `markdown` сохраняет поведение по умолчанию. `plain_text` выбирает структурированный текст для заметок и обычного текстового виджета. |
| [`koassistant_dialogs.lua`](../addons/plugins/koassistant.koplugin/koassistant_dialogs.lua) | Передаёт `features.output_format` и флаг действия `skip_format_instruction` в `buildUnifiedSystem()`. В `MessageBuilder.build()` передаёт `output_format`, поэтому настройки влияют на системный текст и на примеры внутри шаблона пользовательского сообщения. |
| [`action_service.lua`](../addons/plugins/koassistant.koplugin/action_service.lua) | Дополнительно прокидывает `features.output_format` в существующие построители `buildAnthropicSystemArray()` и `buildFlattenedPrompt()`. Основной путь запроса из диалога использует `buildUnifiedSystem()`. |
| [`prompts/system_prompts.lua`](../addons/plugins/koassistant.koplugin/prompts/system_prompts.lua) | Все три построителя добавляют инструкцию для `plain_text`, если действие её допускает. Появляется отдельный компонент `format` в диагностике. Инструкция задаёт заголовки прописными, отступы для кода и списки обычным текстом. |
| [`message_builder.lua`](../addons/plugins/koassistant.koplugin/message_builder.lua) | Убирает пары `**` из исходного шаблона действия при `plain_text` до подстановки переменных. Цитата, подставленная после обработки, сохраняет своё содержимое. Заметка Claude от 3 мая описывает причину — DeepSeek повторял Markdown из примеров даже с системной инструкцией. |
| [`prompts/actions.lua`](../addons/plugins/koassistant.koplugin/prompts/actions.lua) | Укорачивает запросы к анализу отрывка, проверке фактов и грамматике, меняет форматы словаря. Для восьми действий лимит `max_tokens` снижен с 4096 до 2048. Прямой перевод явно просит сохранить регистр и задаёт `skip_format_instruction`. |
| [`prompts/templates.lua`](../addons/plugins/koassistant.koplugin/prompts/templates.lua) | Делает общую подсказку `CONCISENESS_NUDGE` строже по длине ответа и убирает вводные и повторы. |
| [`stream_handler.lua`](../addons/plugins/koassistant.koplugin/stream_handler.lua) | Использует режим `ui` при обновлении `StreamText` и закрытии виджета вместо прежних `fast` и `flashui`. В заметке Claude описана потеря контраста после серии быстрых обновлений на Kindle. Механизм сбоя контроллера остаётся гипотезой. По `ffi/framebuffer_mxcfb.lua` соответствие режима `ui` физической форме сигнала зависит от модели Kindle. |

Заметка `project_koassistant_plaintext.md` из `old-claude.zip` описывает завершающую правку в трёх файлах. Побайтная сверка с релизом учитывает и предшествующие изменения. Рабочий снимок сохранил весь найденный слой.

## 🧪 Проверки перед изменением

| Участок | Что проверять |
| --- | --- |
| Выбор формата | Выполнить один и тот же словарный или книжный запрос в обоих режимах. Сверить системную инструкцию и текст, который модель получила. `plain_text` воздействует на запрос, поэтому ответ модели всё ещё может содержать Markdown. |
| Прямой перевод | Проверить заглавные имена и смешанный регистр. `skip_format_instruction` отключает системную инструкцию, а `MessageBuilder` всё равно очищает `**` в шаблоне при `plain_text`. Вставленная после обработки цитата сохраняет `**`. |
| Грамматика | Сначала сверить пример в `prompts/actions.lua`: на входе «She sat on the old bench», а в разборе фигурирует другое предложение. Это дефект примера в сохранённой ревизии. |
| Потоковая отрисовка | На Kindle проверить длинный ответ, отмену и закрытие потока, затем обычные меню и видимость серых элементов. Сравнить отрисовку в том же режиме экрана и на том же устройстве. |
| Контекстное меню | Открыть ответ KOAssistant, выделить фрагмент, проверить меню патча 23, а затем открыть его снова после перезапуска KOReader. Отдельно проверить обычное выделение текста книги и сохранение заметок. |

При восстановлении синтаксис всех 67 Lua-файлов проверен через LuaJIT `loadfile`. Изолированная проверка `MessageBuilder` и трёх построителей `SystemPrompts` с заглушкой загрузчика поведения подтвердила выбор формата, отключение инструкции и сохранение `**` внутри подставленной цитаты. Рендеринг, сеть и запуск плагина в KOReader этой проверкой не охвачены.

## 🔐 Хранимые данные и публикация

Установочная папка плагина может содержать пользовательские `apikeys.lua`, `configuration.lua`, `custom_actions.lua`, `behaviors/`, `domains/`. Ключи из UI также лежат в `settings/koassistant_settings.lua` под `features.api_keys`. Переписка, история, заметки и экспорт живут в `koassistant_chats/`, `koassistant_notebooks/`, `koassistant_exports/`, `settings/koassistant_*` и sidecar-каталогах книг. `koassistant_backups/` может включать ключи. Для кода берите очищенный снимок из `addons` с образцами `*.sample`. Данные с Kindle копируйте отдельно от исходников.

Публикуемый KOAssistant представляет собой модифицированную версию релиза `v0.19.1`. Сохраняйте `LICENSE`, `OWNER` и исходные уведомления. Вместе с кодом указывайте upstream, версию основы и перечень файлов, изменённых в проекте. Снимки SimpleUI и Project: Title остаются сторонними зависимостями локальной среды. [Лицензия KOAssistant v0.19.1](https://github.com/zeeyado/koassistant.koplugin/blob/v0.19.1/LICENSE)
