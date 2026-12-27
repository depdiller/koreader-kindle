# KOAssistant и отдельные плагины

_Устройство KOAssistant, сверка с официальным v0.19.1 и расположение правок для KOReader._

---

## 📦 Происхождение

| Плагин | Локальная исходная копия и архив | Результат сверки |
| --- | --- | --- |
| KOAssistant | `Downloads/koassistant.koplugin/`, `koassistant.koplugin.zip` | Официальный `v0.19.1`[^1]. Восемь Lua-файлов изменены. Код в первом полном выпуске совпадает с копией в Downloads. |
| SimpleUI | `Downloads/simpleui.koplugin/`, `simpleui.koplugin-main.zip` | Все 62 файла архива совпадают. Версия `_meta.lua` — `1.3.5`. ZIP скачан из `main` официального репозитория, в комментарии ZIP указан Git SHA `053d81bcb0dee80e2be85eb67eb1b1aff70cf52f`. Установочная папка переименована в `simpleui.koplugin`.[^2] |
| Project: Title | `Downloads/projecttitle.koplugin/`, `ProjectTitle-2025-10-v3-6.zip` | Все 70 файлов архива совпадают. Релиз `2025.10-v3.6` (`3b5c14a`) рассчитан на KOReader 2025.10. В `Downloads` сохранился также отдельный архив `ProjectTitle-2026-03-v3-7.zip` для другой версии KOReader.[^3] |
| Vocab Builder | `koreader/plugins/vocabbuilder.koplugin/{main,db}.lua` | Штатный плагин KOReader с метаданными книги, чтением определений и синхронизацией заметок. |

Исходники всех правок и плагины хранятся в приватном репозитории полной сборки. KOAssistant лежит в `addons/plugins/`. SimpleUI и Project: Title хранятся в `runtime/plugins/` и входят в полный ZIP как дополнительные плагины. Правка штатного Vocab Builder применяется при сборке KindleHF. Правки всплывающих меню, выделения, заметок, словарных карточек и Anki хранятся в `addons/patches/`. В этой же папке лежит патч 23 для контекстного меню в ответе KOAssistant. [Полный ZIP и публикация](deployment.md) · [Правка Vocab Builder](../addons/overrides/vocabbuilder.patch) · [Патчи](patches.md)

Сверка обоих архивов KindleHF охватила по 36 штатных плагинов и 125 файлов в каталоге `koreader/plugins/`. В рабочей сборке 2025.10 единственное отличие в этом каталоге найдено в Vocab Builder. Во всей сборке также изменён один комментарий в `reader.lua` и добавлены восемь Lua-патчей и восемь SVG-иконок. Найденная сборка 2026.03 целиком совпала с официальным архивом.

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

Плагин устанавливается в `koreader/plugins/koassistant.koplugin/`. `_meta.lua` и `main.lua` находятся прямо в этой папке. Проектная версия показывает сведения об официальных релизах. Установка обновления из этого меню отключена, чтобы сохранить наши правки. Для обновления и отката используй ZIP соответствующего Git-тега.[^4]

### Пакеты проектной версии

Рабочая версия развивается в KindleHF. Тег оригинала фиксирует происхождение. Публичные модули в корне сохраняют точки входа KOReader, патчей и автономного режима. Внутренние пакеты лежат в [koassistant/](../addons/plugins/koassistant.koplugin/koassistant/).

| Пакет | За что отвечает | Что проверять при изменении |
| --- | --- | --- |
| `app` | Создание плагина, диспетчер, Reader и файловый менеджер | Повторное создание, снятие таймеров, смена книги |
| `actions` | Выбор, порядок и переопределение действий | Пользовательские идентификаторы и скрытые действия |
| `catalog` | Настройки, модели, шаблоны и правила формирования текста | Порядок, пропуски значений и точное содержимое запроса |
| `dialogs` | Ввод, отправка и повтор запроса | Владелец ответа, черновик, отмена и повтор |
| `viewer` | Показ ответа, выделение, меню и прокрутка | Цели касания, восстановление при повороте, закрытие |
| `editors` | Редактирование действий, поведения, доменов и настроек | Черновик, сохранение, отмена и конфликты имён |
| `reading` | Контекст книги, выбор источников, разбор и просмотр X-Ray | Область книги, фильтр, навигация и возврат |
| `notes` | Блокноты, артефакты, закрепление и экспорт | Путь, формат, выбор и сохранение |
| `storage` | История чата, сообщения, кэш и восстановление | Старый формат, ошибка записи, повтор и согласованность индекса |
| `transport` | Провайдеры, протоколы, поток и обновления | Разбор ответа, отложенные задачи, отмена и режим проектной версии |

Общие элементы меню и полей живут в `koassistant_ui`. Точка запроса — `koassistant_gpt_query.query`. Чат и восстановленная история получают обработчик при отправке. Это позволяет проверять отложенный ответ, отмену и повтор на локальном провайдере. Владелец каждого окна и его изменяемое состояние относятся к экземпляру. Общие модули Lua остаются в кэше при повторном создании плагина.

Начни с `make test MODULE=assistant`. Для экрана запусти `make ui SCENARIO=assistant PROFILE=compact`. [Команды быстрой проверки](local-development.md) · [Привязка экранов и потребителей](../tools/regression/ui-surfaces.json)

## 🔍 Изменения относительно релиза v0.19.1

Повторно скачанный официальный ZIP совпал по SHA-256 с сохранённым оригиналом. Тег `koassistant-upstream-v0.19.1` содержит все 155 файлов ZIP в том же установочном пути, что и `koassistant-v0.19.1-local.1`. Официальный релиз указывает на коммит `8d701beed0db5544d54db6f039d7b93e48a192ca`.[^1]

До защиты проектной версии от штатного обновления KOAssistant **8 файлов изменено, 142 строки добавлены, 114 удалены.** Остальные 147 файлов совпадают побайтно. Сравнение не нашло добавленных или удалённых файлов.

| Файл | Строки | Изменение и причина |
| --- | ---: | --- |
| [`koassistant_settings_schema.lua`](../addons/plugins/koassistant.koplugin/koassistant_settings_schema.lua) | +13 / −0 | Добавляет `features.output_format` в Content Format. `markdown` сохраняет поведение по умолчанию. `plain_text` выбирает структурированный текст для заметок и обычного текстового виджета. |
| [`koassistant_dialogs.lua`](../addons/plugins/koassistant.koplugin/koassistant_dialogs.lua) | +7 / −2 | Передаёт `features.output_format` и флаг действия `skip_format_instruction` в `buildUnifiedSystem()`. В `MessageBuilder.build()` передаёт `output_format`, поэтому настройки влияют на системный текст и на примеры внутри шаблона пользовательского сообщения. |
| [`action_service.lua`](../addons/plugins/koassistant.koplugin/action_service.lua) | +2 / −0 | Передаёт `features.output_format` в существующие построители `buildAnthropicSystemArray()` и `buildFlattenedPrompt()`. Основной путь запроса из диалога использует `buildUnifiedSystem()`. |
| [`prompts/system_prompts.lua`](../addons/plugins/koassistant.koplugin/prompts/system_prompts.lua) | +76 / −16 | Все три построителя добавляют инструкцию для `plain_text`. Основной путь передаёт флаг действия, который позволяет её отключить. Появляется отдельный компонент `format` в диагностике. Инструкция задаёт заголовки прописными, отступы для кода и списки обычным текстом. |
| [`message_builder.lua`](../addons/plugins/koassistant.koplugin/message_builder.lua) | +6 / −0 | Убирает вхождения `**` из исходного шаблона действия при `plain_text` до подстановки переменных. Цитата, подставленная после обработки, сохраняет своё содержимое. Заметка Claude от 3 мая описывает причину — DeepSeek повторял Markdown из примеров даже с системной инструкцией. |
| [`prompts/actions.lua`](../addons/plugins/koassistant.koplugin/prompts/actions.lua) | +35 / −91 | Укорачивает запросы к анализу отрывка, проверке фактов и грамматике, меняет форматы словаря. Меняет лимиты ответа и инструкции для прямого перевода. |
| [`prompts/templates.lua`](../addons/plugins/koassistant.koplugin/prompts/templates.lua) | +1 / −1 | Делает общую подсказку `CONCISENESS_NUDGE` строже по длине ответа и убирает вводные и повторы. |
| [`stream_handler.lua`](../addons/plugins/koassistant.koplugin/stream_handler.lua) | +2 / −4 | Использует режим `ui` при обновлении `StreamText` и закрытии виджета вместо прежних `fast` и `flashui`. В заметке Claude описана потеря контраста после серии быстрых обновлений на Kindle. Механизм сбоя контроллера остаётся гипотезой. По `ffi/framebuffer_mxcfb.lua` соответствие режима `ui` физической форме сигнала зависит от модели Kindle. |

В `prompts/actions.lua` изменения распределены по нескольким сценариям.

- Укорочены инструкции для `connect_with_notes`, `explain_in_context`, `analyze_in_context`, `thematic_connection`, `fact_check`, `current_context`, `wiki` и `grammar`.
- Лимит `max_tokens` снижен с 4096 до 2048 для `explain`, `eli5`, `summarize`, `elaborate`, `connect`, `fact_check`, `current_context` и `grammar`.
- `translate` просит сохранить регистр, сохраняет лимит 8192 и задаёт `skip_format_instruction`. `quick_define` запрашивает часть речи и определение в одной строке. `dictionary` задаёт формат заголовочного слова, транскрипции IPA, леммы, нумерованных значений, этимологии и синонимов. У обоих словарных действий лимит 4096.
- `grammar` сохраняет разбор структуры предложения и частей речи. Специальные инструкции для классического арабского языка удалены.

## Язык ответа и завершение потока

Quick Define, Elaborate, другие действия с цитатой и обычный чат выбирают язык по последнему собственному вопросу пользователя. Без вопроса используется язык выбранного или вставленного текста. Основной язык KOAssistant служит запасным вариантом. Прямая просьба ответить на определённом языке учитывается. Для словаря можно задать отдельный язык, а Translate использует выбранный целевой язык.

Потоковый ответ один раз сообщает результат при завершении, ошибке или остановке. Обработчик отменяет чтение и освобождает процесс. Используемый проектом режим обновления текста `ui` сохраняется.

В окне Dictionary рядом с Vocabulary доступна команда **Dict AI**. В меню **AI…** выделения команда **Quick Define** запрашивает краткое определение. **Dict AI** запрашивает полную словарную статью. Оба действия используют общие **AI lookup settings**. Явная команда **Dictionary** запускает штатный словарь. Настройка **Use AI for word lookups** применяется к жесту на слове в книге. Дополнительные действия, выбранные в Dictionary Popup Actions, открываются через «…» в заданном порядке.

В полном чате основной ряд содержит Reply, Save, Copy, More и Close. More открывает компактную сетку из двух колонок с командами заметок, экспорта, навигации и настройки ответа. После первого запуска обновления английский используется во всём интерфейсе KOAssistant. При необходимости Plugin UI Language позволяет явно выбрать другой язык. Язык ответа определяется запросом, а Reply оставляет кнопки над клавиатурой. Close сохраняет черновик на время текущего чата.

## 🕒 История изменений

- **23 апреля 2026 года.** Запросы проекта KOAssistant и заметка `feedback_prompts.md` фиксируют работу над короткими промптами и ответами DeepSeek.
- **С 24 апреля.** Запросы проекта KOReader охватывают меню и поведение Kindle. Заметка `feedback_eink_fast_waveform.md` описывает потерю контраста при стриминге и переход на режим `ui`.
- **3 мая.** Заметка `project_koassistant_plaintext.md` описывает усиление инструкции для обычного текста и очистку шаблонов действий перед подстановкой цитаты.
- **17–19 мая.** Запросы касаются заметок Vocabulary Builder, интерфейса Anki, подписи книги и сохранения штатного Note marker. Для Anki сохранилась ранняя версия патча, которую можно сравнить с файлом из сборки. [Ранняя версия Anki](../runtime/overrides/alternates/27-vocab-anki-earlier.patch)

В `old-claude.zip` найдены 278 пользовательских запросов в десяти сессиях этих двух проектов. Заметки и запросы позволяют датировать работу. Промежуточных версий KOAssistant в доступных файлах сессий, резервных копиях и истории Chrome и Safari не обнаружено. История `main` теперь содержит чистый релиз и отдельные коммиты по темам. Сравнение двух тегов показывает точный объём правок в сохранившемся рабочем снимке.

## 🛠️ Сравнение и дальнейшая работа

Команды выполняются из корня проекта. Первые две показывают объём накопленных правок и изменения промптов. Последняя показывает изменения с первого выпуска сборки.

```bash
git diff --stat koassistant-upstream-v0.19.1 koassistant-v0.19.1-local.1
git diff koassistant-upstream-v0.19.1 koassistant-v0.19.1-local.1 -- koassistant.koplugin/prompts/actions.lua
git log --first-parent --reverse --oneline -- addons/plugins/koassistant.koplugin
git diff kindlehf-2025.10-1 -- addons/plugins/koassistant.koplugin addons/patches addons/overrides/vocabbuilder.patch
```

1. Изменения запросов, настроек и стриминга вноси в `addons/plugins/koassistant.koplugin/`. Для меню в ответе KOAssistant начни с `addons/patches/23-koa-popup.lua`. Для передачи сведений о книге проверь `addons/overrides/vocabbuilder.patch`.
2. При переходе на новую версию upstream сначала сравни эти два тега, затем сверь изменённые функции с новой версией. Прогони сценарии ниже, включая контекстное меню, которое подключается из сборки KindleHF.
3. После проверок собери ZIP из конкретной ревизии и отметь выпуск тегом. Для отката используй тег предыдущего выпуска. [Инструкция по сборке и откату](deployment.md)

Чтобы получить отдельный ZIP KOAssistant на любом этапе, подставь идентификатор нужного коммита вместо тега. В примере получается официальный v0.19.1 без правок проекта.

```bash
git archive --format=zip --output=koassistant.koplugin.zip \
  koassistant-default-v0.19.1:addons/plugins koassistant.koplugin
```

## 🧪 Проверки перед изменением

| Участок | Что проверять |
| --- | --- |
| Выбор формата | Выполнить один и тот же словарный или книжный запрос в обоих режимах. Сверить системную инструкцию и текст, который модель получила. `plain_text` воздействует на запрос, поэтому ответ модели всё ещё может содержать Markdown. |
| Прямой перевод | Проверить заглавные имена и смешанный регистр. `skip_format_instruction` отключает системную инструкцию, а `MessageBuilder` всё равно очищает `**` в шаблоне при `plain_text`. Вставленная после обработки цитата сохраняет `**`. |
| Грамматика | Сверить пример в `prompts/actions.lua`. В нём задано «She sat on the old bench», а разбор относится к другому предложению. Это дефект примера в сохранённой ревизии. |
| Потоковая отрисовка | На Kindle проверить длинный ответ, отмену и закрытие потока, затем обычные меню и видимость серых элементов. Сравнить отрисовку в том же режиме экрана и на том же устройстве. |
| Контекстное меню | Открыть ответ KOAssistant, выделить фрагмент, проверить меню патча 23, а затем открыть его снова после перезапуска KOReader. Отдельно проверить обычное выделение текста книги и сохранение заметок. |

Синтаксис 67 Lua-файлов проверен через LuaJIT `loadfile`. Изолированная проверка `MessageBuilder` и трёх построителей `SystemPrompts` с заглушкой загрузчика поведения подтвердила выбор формата, отключение инструкции и сохранение `**` внутри подставленной цитаты. Рендеринг, сеть и запуск плагина в KOReader этой проверкой не охвачены.

## 🔐 Хранимые данные и публикация

Установочная папка плагина может содержать пользовательские `apikeys.lua`, `configuration.lua`, `custom_actions.lua`, `behaviors/`, `domains/`. Ключи из UI также лежат в `settings/koassistant_settings.lua` под `features.api_keys`. Переписка, история, заметки и экспорт живут в `koassistant_chats/`, `koassistant_notebooks/`, `koassistant_exports/`, `settings/koassistant_*` и sidecar-каталогах книг. `koassistant_backups/` может включать ключи. Для кода берите очищенный снимок из `addons` с образцами `*.sample`. Данные с Kindle копируйте отдельно от исходников.

При копировании книги KOReader копирует настройки книги, пользовательскую обложку и метаданные. Самостоятельные файлы и записи индексов KOAssistant остаются у исходной книги. При удалении KOReader убирает свои данные, а KOAssistant сохраняет собственные файлы и записи для восстановления. При перемещении KOAssistant переносит файлы и обновляет индексы.

Публикуемый KOAssistant представляет собой модифицированную версию релиза `v0.19.1`. Сохраняйте `LICENSE`, `OWNER` и исходные уведомления. Вместе с кодом указывайте upstream, версию основы и перечень файлов, изменённых в проекте. SimpleUI и Project: Title входят в архив с исходными версиями и лицензиями.[^5]

[^1]: Zeeyado. (2026). [KOAssistant v0.19.1](https://github.com/zeeyado/koassistant.koplugin/releases/tag/v0.19.1).
[^2]: doctorhetfield-cmd. [Исходный снимок SimpleUI](https://github.com/doctorhetfield-cmd/simpleui.koplugin/tree/053d81bcb0dee80e2be85eb67eb1b1aff70cf52f).
[^3]: Joshua Cantrell. [Project: Title 2025.10-v3.6](https://github.com/joshuacant/ProjectTitle/releases/tag/2025.10-v3.6).
[^4]: Zeeyado. [Инструкция KOAssistant v0.19.1](https://github.com/zeeyado/koassistant.koplugin/blob/v0.19.1/README.md#1-install-the-plugin).
[^5]: Zeeyado. [Лицензия KOAssistant v0.19.1](https://github.com/zeeyado/koassistant.koplugin/blob/v0.19.1/LICENSE).
