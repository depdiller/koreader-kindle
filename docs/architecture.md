# Архитектура KOReader на Kindle

_Рабочая сборка Kindle HF на базе KOReader v2025.10. Архитектура и проверка утверждений из прежнего `CLAUDE.md`._

---

## 📦 Версия и границы сборки

Основа проекта — официальный `koreader-kindlehf-v2025.10.zip` на `8726233` с KOReader Base `1ec45dc`. [Манифест зависимостей](../runtime/dependencies.json) закрепляет версии и контрольные суммы входов. [Релиз KOReader](https://github.com/koreader/koreader/releases/tag/v2025.10).

В [runtime/kindlehf-v2025.10](../runtime/kindlehf-v2025.10/) лежит развёрнутая основа установки с Lua, Linux ARM HF библиотеками и ресурсами. [upstream/koreader](../upstream/koreader/) закрепляет дерево исходников для сверки штатного поведения и нативной сборки. Собственные Lua-патчи, модули, иконки и проектные diff находятся в [addons](../addons/).

[KOAssistant](koassistant.md) поставляется отдельным плагином. SimpleUI находится в `optional-plugins/`. [Сборщик](../tools/build.py) берёт согласованные `runtime/` и `addons/` из одной ревизии, применяет diff с точным контекстом и создаёт полный ZIP или слой расширений в новом каталоге.

## Владельцы патчей

| Lua-патч | Владелец и штатная точка входа |
| --- | --- |
| [1-english-interface](../addons/patches/1-english-interface.lua) | Платформа. Миграция локали и клавиатуры до выбора языка интерфейса. |
| [2-action-layout](../addons/patches/2-action-layout.lua) | Общая геометрия действий. Адаптеры Button, ButtonTable и экранные якоря. |
| [2-dialog-ownership](../addons/patches/2-dialog-ownership.lua) | Жизненный цикл вложенных окон. Связи экземпляров, очистка и закрытие в обратном порядке. |
| [2-highlight-compact](../addons/patches/2-highlight-compact.lua) | Выделение в Reader. Штатные жесты ReaderHighlight, меню действий и сброс выделения. |
| [2-quote-style](../addons/patches/2-quote-style.lua) | Общий вид книжных цитат. Разметка и прокрутка TextViewer. |
| [2-vocab-passage](../addons/patches/2-vocab-passage.lua) | Просмотр источника Vocabulary. Координаты книги, ReaderThumbnail и возврат в карточку. |
| [20-vocab-selection](../addons/patches/20-vocab-selection.lua) | Сохранение выбранного определения. Связывает Dictionary, Translator и KOAssistant с записью Vocabulary и окном результата. |
| [21-tidy-dict](../addons/patches/21-tidy-dict.lua) | Dictionary. Компактный DictQuickLookup, сохранение определения и возврат из вложенного поиска. |
| [22-translator-highlight](../addons/patches/22-translator-highlight.lua) | Translator. Жесты и команды привязаны к конкретному окну перевода и книжному контексту. |
| [23-koa-popup](../addons/patches/23-koa-popup.lua) | Ответы KOAssistant. Обработчики выделения в ChatGPTViewer устанавливаются после создания плагина с защитой от повторного оборачивания класса. |
| [24-highlight-nav](../addons/patches/24-highlight-nav.lua) | Навигация по аннотациям и просмотр книжной заметки. Продолжает цепочку ReaderHighlight после компактного меню. |
| [25-editnote-margins](../addons/patches/25-editnote-margins.lua) | Редактор заметок. ReaderBookmark, InputDialog, клавиатура и владелец, из которого открыт редактор. |
| [26-vocab-notes](../addons/patches/26-vocab-notes.lua) | Дополнительные поля Vocabulary. Миграция после штатного init и сохранение определения и ссылки на источник. |
| [27-vocab-anki](../addons/patches/27-vocab-anki.lua) | Карточка Vocabulary, список Words и Review. Координирует окна, расписание и действия с хранилищем. |
| [28-reset-scroll-on-input-reset](../addons/patches/28-reset-scroll-on-input-reset.lua) | Ввод и перерисовка Reader. Завершает прерванное состояние прокрутки при сбросе ввода и закрытии. |
| [29-refresh-after-kindle-screensaver](../addons/patches/29-refresh-after-kindle-screensaver.lua) | Жизненный цикл Kindle. Планирует обновление экрана после системной заставки. |
| [291-locked-pdf-lifecycle](../addons/patches/291-locked-pdf-lifecycle.lua) | Открытие защищённого PDF. ReaderUI владеет документом только после успешной разблокировки, путь обложки освобождает свой документ отдельно. |
| [292-library-compatibility](../addons/patches/292-library-compatibility.lua) | Совместимость библиотеки. PluginLoader и FileManager восстанавливают совместимое оформление для прежних настроек. |

Изменение места подключения проверяй по исходному классу, сигнатуре и моменту создания экземпляра. У точек входа [20](../addons/patches/20-vocab-selection.lua), [26](../addons/patches/26-vocab-notes.lua) и [27](../addons/patches/27-vocab-anki.lua) сохраняются совместимые вызовы из Dictionary, Translator и KOAssistant. [Разбор поведения патчей](patches.md) · [Инвентарь методов и зависимостей](../tools/regression/catalog.json).

## Модули

[Контракты, матрицы и владельцы девяти блоков](tasks/kh1/contracts.md). Сборщик помещает модули в подпапку `koreader/patches/kindlehf/`. Загрузчик верхнеуровневых Lua-патчей её не обходит. Владельцы загружают модули явно из `DataStorage:getDataDir()`, поэтому один комплект поддерживает отдельный `KO_HOME`.

| Каталог и модули | Владелец и граница |
| --- | --- |
| [layout-editor](../addons/modules/kindlehf/layout-editor/) | Button layouts. Черновик хранит правки до Apply. Окно и образец используют общие кнопки и подписи из widgets.lua. |
| [layouts](../addons/modules/kindlehf/layouts/) и [layout-actions](../addons/modules/kindlehf/layout-actions/) | Формат настроек, доступность команд и распределение по рядам. |
| [pinned](../addons/modules/kindlehf/pinned/) и [pin-reading](../addons/modules/kindlehf/pin-reading/) | Dictionary и Translation владеют окном и статьёй. Модуль чтения обрабатывает жесты и выделение в книге. |
| [assistant](../addons/modules/kindlehf/assistant/) · `definition.lua` | KOAssistant сохраняет исходное слово при вложенном поиске и определяет вид ответа. |
| [lookup](../addons/modules/kindlehf/lookup/) · `source.lua`, `selection.lua` | Dictionary и Translator проверяют принадлежность документа и выделения, выбирают слово и источник. |
| [platform](../addons/modules/kindlehf/platform/) · `library.lua` | FileManager выбирает библиотеку при запуске и формирует изменение настроек для следующего запуска. |
| [vocabulary](../addons/modules/kindlehf/vocabulary/) · `card.lua` | Проверка позиции источника и происхождения определения перед сохранением. |
| [selection](../addons/modules/kindlehf/selection/) · `actions.lua`, `lifecycle.lua` | ReaderHighlight собирает видимые штатные и проектные действия. Компактное меню управляет показом и вызовом. |
| [ui](../addons/modules/kindlehf/ui/) · `action-anchors.lua`, `action-placement.lua`, `action-rows.lua` | Общий расчёт размещения, размеров и раскладки. Патч 2-action-layout связывает расчёт со штатными виджетами. |
| [ui](../addons/modules/kindlehf/ui/) · `book-note.lua` | Просмотр заметки и фрагмента книги. Патч 24 подключает модуль, а редактор 25 открывает его со своим владельцем. |
| [ui](../addons/modules/kindlehf/ui/) · `page-preview.lua`, `source-thumbnails.lua` | Vocabulary. Номер и диапазон страницы, очередь запросов и отмена. Отрисовка страницы остаётся у ReaderThumbnail. |
| [vocabulary](../addons/modules/kindlehf/vocabulary/) · `sqlite.lua`, `queries.lua`, `writes.lua` | Vocabulary. Подготовка и закрытие statement, чтение и команды записи. Патч 27 передаёт зависимости штатного плагина и путь к базе. |
| [vocabulary](../addons/modules/kindlehf/vocabulary/) · `review.lua`, `presentation.lua`, `viewer.lua`, `words-row.lua`, `words.lua` | Vocabulary. Состояние сессии Review, виджет карточки и строка списка. Патч 27 связывает эти части с окнами и действиями. |
| [pdf](../addons/modules/kindlehf/pdf/) · `note-placements.lua`, `note-contents.lua` | PdfDocument проверяет геометрию всех страниц до записи. Запись текста одной или нескольких PDF-аннотаций через адаптер штатного документа. Транзакционный примитив поставляется с закреплённой ARM-библиотекой MuPDF. |
| [notes](../addons/modules/kindlehf/notes/) · `annotations.lua`, `navigation.lua`, `editor.lua`, `input-dialog.lua` | Правила идентификации и навигации отделены от окна ввода. При ошибке конструктора адаптер восстанавливает в том числе унаследованные методы. |
| [storage](../addons/modules/kindlehf/vocabulary/storage/) · `schema.lua`, `definition.lua`, `sync-policy.lua`, `reconciliation.lua` | Идентичность карточки и решения при конфликте принадлежат правилам. Адаптеры SQLite и транспорта отвечают за запись, проверку версии и очистку. |
| [KOAssistant](../addons/plugins/koassistant.koplugin/) · `koassistant_request.lua`, `koassistant_compose.lua`, `koassistant_answer.lua`, `koassistant_chat_save.lua`, `koassistant_history_rules.lua` | Запрос сохраняет снимок источника. Черновик и попытка отправки связаны с конкретным документом. Владелец ответа проверяет активность окна. Явное и автоматическое сохранение используют один адаптер истории для обеих версий хранилища. Автономный режим использует те же правила и виджеты `koassistant_ui`. |
| [delivery](../tools/delivery/) · `archive`, `desktop`, `device`, `observations`, `proof` | Сборка, профиль AppImage, проверка запуска, измерения и проверка результатов имеют отдельные точки входа. Установщик KUAL собирается из [четырёх частей](../addons/kual/) в один автономный файл. |

### Границы исходников

1. Сначала определи вход, решение и наблюдаемый эффект. Правила в ядре получают обычные значения. Сценарий вызывает переданные ему операции. Адаптеры связывают их с KOReader, SQLite, файловой системой и сетью. Сборку выполняет владелец патча или плагина.
2. Для нового экрана используй общие расчёты строк, размещения и обновления, обработчик жестов цитаты и владельца окна. Срок жизни дочернего окна ограничивает запись и повторный вызов обработчика. В KOAssistant импортируй `koassistant_ui.action_grid` и `koassistant_ui.action_menu` по единому имени, чтобы Lua кешировал по одному экземпляру.
3. [Проверка границ](../tools/check_module_boundaries.py) допускает до 200 физических строк в Lua-модуле KindleHF или верхнеуровневом патче и до 200 добавленных строк на один файл upstream в проектном diff. Для остальных проверяемых исходников, включая тесты и CI, предел составляет 240 строк. При разделении выноси законченную операцию с явными аргументами. Сжатие кода и цепочки переадресации мешают ревью.
4. В [KOAssistant](koassistant.md#пакеты-проектной-версии) тот же предел в 240 строк для каждого исходника. Сохраняй публичные имена плагина. Внутренние модули подключай по одному точечному имени `koassistant.<пакет>.<операция>`. Регистрируй пакет и его потребителей в `sharedImpact`. Проверка установленного ZIP сверяет путь и содержимое каждого Lua-файла с Git.

### Миграция Vocabulary W03

Штатный Vocabulary Builder вызывает `prepareVocabularyWidget` перед показом собственного окна. Патч 27 привязывает подготовку к экземпляру плагина и при сбое восстанавливает исходное окно до следующей попытки. Автоматические проверки точных ZIP отдельно подтверждают подключение патча, повтор после сбоя, запись Review и открытие источника. [Контракты регрессий](../tools/regression/catalog.json).

### Окно Vocabulary

Патч 27 создаёт адаптеры чтения и записи и подключает команды. `window.lua` измеряет штатный заголовок и нижнюю панель, вызывает привязку обработчиков и только затем рисует содержимое. При ошибке исходные поля, карта клавиш и жесты остаются доступны. `words-panel.lua` и `review-panel.lua` получают отдельные наборы операций. Решения о поиске и навигации принадлежат `words.lua`, а право поставить оценку и переход к следующей карточке — `review.lua`. `card-dialog.lua` открывает одну карточку, сравнение или последовательность по идентификатору. `menu.lua` управляет дочерним меню.

Компонент UI `ui/action-strip.lua` предоставляет `row(width, height, specs)`, `rule(width)` и `rule_height`. Каждый элемент `specs` содержит подпись, обработчик, признак полужирного шрифта и необязательное поле `detail`. Строка возвращает группу для отрисовки и кнопки в логическом порядке для фокуса. Разделители занимают место только в группе. Одинаковая геометрия используется в Words, Review и экранах ошибок.

### Композиция нового экрана

Сценарий выбирает доступные команды, порядок, текст, значки и результат действия. Ядро раскладки получает список и размеры. Один и тот же набор команд можно одновременно показать в двух разных меню. Например, на одном экране первая кнопка открывает очередь, на другом — историю.

```lua
local Layout = require("kindle_action_layout")
local actions = {
    { id = "history", text = _("History"), callback = openHistory },
    { id = "queue", text = _("Queue"), callback = openQueue },
}
local panel, panelWidth = Layout.selectionMenu(actions, width, {
    primary = { "queue" }, icons = { queue = "hl.note" },
})
local popup, popupWidth = Layout.selectionMenu(actions, width, {
    primary = { "history" }, icons = { history = "hl.search" },
})
```

С третьим аргументом каждое меню получает собственные описания кнопок. Значения вложенных объектов и функции остаются общими. Передавай обработчики, которые проверяют актуальность владельца при выполнении. Имена в `primary` задают порядок значков. Недоступные команды пропускаются. Команды без значка сохраняют текст. Пустая таблица даёт текстовое меню для текстовых действий. Вызов с двумя аргументами сохраняет прежнее оформление выделения и меняет переданные описания на месте.

Для другого расположения можно собрать строки через `selectionRows`, `toolbarRows` и `iconRows` или использовать расчёты ширины независимо от виджета. Передавай им отдельные описания кнопок для каждого представления. В [контракте меню](../tools/test-action-layout-contract.lua) проверяются сохранность команд, действие нажатий, размеры и отсутствие взаимного влияния. Точные координаты и PNG относятся к конкретному выпущенному экрану. Для нового экрана зарегистрируй потребителей и проверь его собственный сценарий от открытия до закрытия.

### Подключение нового действия

Владелец API — UI. Экран получает `package.loaded.kindle_action_layout` после загрузки патча 2. Словарь и переводчик передают доступные обработчики в `lookup/selection.buttons`. Варианты оформления используют `selectionRows` для выделения и `toolbarRows` для панели. Ширину отдельной колонки задаёт `equalColumnWidth(width, count, column)`. Измерения шрифта, DPI, зеркальность и привязка окна остаются у адаптера UI. Экран отвечает за результат команды и срок жизни данных.

Запусти `bash tools/check.sh --core` без ZIP. Внутри этой проверки `test-core-contract.lua` исполняет примеры 33 модулей в изоляции и проверяет обращения к глобальным именам во вложенных функциях. Для новой команды добавь в тест её владельца набор доступных операций и ожидаемое действие. Новое правило распределения места проверяй один раз в `test-action-rows.lua`, привязку к KOReader — в `test-action-layout-contract.lua`. Для экрана проверь реальное нажатие, состояние и закрытие в UI-сценарии.

## Проектные diff

Восемь diff в [addons/overrides](../addons/overrides/) меняют файлы закреплённой поставки на этапе сборки. Их владельцы проверяют новый контекст при обновлении upstream. FFI и sidecar последовательно меняют один `ffi/util.lua`. PDF-заметки и обложки последовательно меняют `pdfdocument.lua`. Порядок задаёт [сборщик](../tools/build.py).

| Diff | Владелец и изменяемый вход |
| --- | --- |
| [vocabbuilder.patch](../addons/overrides/vocabbuilder.patch) | Vocabulary и синхронизация. `main.lua`, `db.lua`, SyncService и адаптеры WebDAV и Dropbox. |
| [ffi-subprocess.patch](../addons/overrides/ffi-subprocess.patch) | Запуск и завершение подпроцесса в `ffi/util.lua`. |
| [sidecar-copy.patch](../addons/overrides/sidecar-copy.patch) | Копирование и перенос записей книги. FileManager через DocSettings, util и FFI. |
| [dictionary-edit-button.patch](../addons/overrides/dictionary-edit-button.patch) | Штатный DictQuickLookup. Точка настройки размера Edit и зазора рядом с текстом найденного слова. |
| [pdf-note-transaction.patch](../addons/overrides/pdf-note-transaction.patch) | PdfDocument и ReaderBookmark. Согласованная запись заметки в MuPDF и состояние книги при отказе. |
| [cover-screenshot.patch](../addons/overrides/cover-screenshot.patch) | Обложки и снимки экрана. FileManagerBookInfo, Screenshoter и документные API, включая PDF и KoptInterface. |
| [quote-background.patch](../addons/overrides/quote-background.patch) | ScrollTextWidget передаёт цвет фона цитаты при создании и обновлении. |
| [simpleui-clock.patch](../addons/overrides/simpleui-clock.patch) | SimpleUI. Верхняя панель обновляет измеренные области часов и сохраняет таймер. Применяется к необязательному плагину полного ZIP. |

Полная сборка также применяет [diff запуска и OTA](../addons/kual/project-launch.patch) к `koreader.sh` и `otamanager.lua`, устанавливает [скрипт KUAL](../addons/kual/koreader-ext.sh) и сохраняет историческую [правку комментария reader.lua](../runtime/overrides/reader.patch). Отдельно упаковывается согласованная [замена libwrap-mupdf.so](../addons/native/pdf-note/lock.json). Пин исходников и контрольные суммы связывают её с версией ядра.

## 🧩 Запуск, чтение и интерфейс

| Слой | Точки входа и ответственность |
| --- | --- |
| Запуск на Kindle | [Меню KUAL](../runtime/kindlehf-v2025.10/extensions/koreader/menu.json) запускает `/mnt/us/koreader/koreader.sh`. [Shell-обвязка](../runtime/kindlehf-v2025.10/koreader/koreader.sh) выставляет окружение, запускает Lua-часть из каталога установки и перенаправляет её вывод в `crash.log`. |
| Запуск приложения | [`reader.lua`](../runtime/kindlehf-v2025.10/koreader/reader.lua) подготавливает пути поиска через [`setupkoenv.lua`](../runtime/kindlehf-v2025.10/koreader/setupkoenv.lua), применяет ранние патчи, загружает настройки и устройство, настраивает локаль и RTL. После загрузки UIManager применяет поздние патчи, открывает книгу или файловый менеджер и запускает `UIManager:run()`. |
| Работа с книгой | [`ReaderUI`](../runtime/kindlehf-v2025.10/koreader/frontend/apps/reader/readerui.lua) открывает книгу, создаёт модули представления, выделений, аннотаций и других функций. `registerModule` регистрирует уже созданный экземпляр как поле `self[name]` и дочерний виджет. `ReadSettings` приходит после подключения модулей и плагинов. |
| Файловый менеджер | [`FileManager`](../runtime/kindlehf-v2025.10/koreader/frontend/apps/filemanager/filemanager.lua) создаёт свои модули меню, истории, коллекций и словаря. Загружает плагины без `is_doc_only`, передавая им `ui = self`. |
| Документ и движок | [`DocumentRegistry`](../runtime/kindlehf-v2025.10/koreader/frontend/document/documentregistry.lua) выбирает провайдера формата, открывает документ и возвращает единый Lua-интерфейс. [`CreDocument`](../runtime/kindlehf-v2025.10/koreader/frontend/document/credocument.lua) подключает CREngine, [`PdfDocument`](../runtime/kindlehf-v2025.10/koreader/frontend/document/pdfdocument.lua) — MuPDF, [`DjvuDocument`](../runtime/kindlehf-v2025.10/koreader/frontend/document/djvudocument.lua) — отдельный DjVu-бэкенд. PDF и DjVu используют `KoptInterface` для постраничного рендеринга и reflow. |
| Виджеты и события | [`UIManager`](../runtime/kindlehf-v2025.10/koreader/frontend/ui/uimanager.lua) ведёт стек окон, таймеры, очередь перерисовки и цикл ввода. `show` помещает окно в стек и посылает `Show`. `sendEvent` передаёт событие верхнему окну и активным виджетам до первого обработчика, который вернёт истину. Событие `Event:new("Name", ...)` вызывает `onName(...)` через [`EventListener`](../runtime/kindlehf-v2025.10/koreader/frontend/ui/widget/eventlistener.lua). |
| Устройство и экран | [`frontend/device.lua`](../runtime/kindlehf-v2025.10/koreader/frontend/device.lua) определяет платформу и инициализирует объект `Device`. На Kindle [платформенный модуль](../runtime/kindlehf-v2025.10/koreader/frontend/device/kindle/device.lua) выбирает экран и ввод. Виджеты рисуют в буфер, UIManager планирует обновление области, а [драйвер framebuffer](../runtime/kindlehf-v2025.10/koreader/ffi/framebuffer_mxcfb.lua) выбирает аппаратный режим обновления. |

## 🔌 Как загружаются патчи и плагины

![Поздняя загрузка патчей и создание экземпляра плагина](diagrams/plugin-startup.svg)

Диаграмма показывает путь успешного создания плагина при открытии книги или файлового менеджера. [Редактируемая схема PlantUML](diagrams/plugin-startup.puml).

[`userpatch.lua`](../runtime/kindlehf-v2025.10/koreader/frontend/userpatch.lua) читает обычные файлы `<DataStorage:getDataDir()>/patches/` без рекурсии. На Kindle без `KO_HOME` каталог данных — текущий каталог установки. Первая цифра имени задаёт фазу. `0` — ранний запуск после обновления при наличии маркера, `1` — ранний запуск каждый раз, `2` — после загрузки UIManager, `8` — перед сохранением настроек при завершении, `9` — после `Device:exit()`. Внутри фазы действует естественная сортировка. Язык интерфейса и запуск меню отката обрабатываются в фазе `1`. Остальные патчи проекта выполняются в фазе `2`. [Справка User patches](https://github.com/koreader/koreader/wiki/User-patches).

Каждый Lua-файл запускается через `pcall(dofile, fullpath)`. Результат пишется в `userpatch.execution_status`, ошибка попадает в лог, а ошибка при загрузке позднего патча ещё выводится через `InfoMessage`. Статус успешной загрузки описывает исполнение верхнеуровневого Lua. Он не подтверждает, что подменённый метод вызван в нужном сценарии, и не восстанавливает частично заменённые методы.

[`PluginLoader`](../runtime/kindlehf-v2025.10/koreader/frontend/pluginloader.lua) сканирует `plugins/` и настроенные дополнительные пути. При загрузке `*.koplugin` он временно ставит каталог плагина первым в `package.path`, исполняет `main.lua` и добавляет метаданные из `_meta.lua`. Список классов плагинов кэшируется на процесс. При смене ReaderUI или FileManager заново создаётся экземпляр класса с атрибутами текущего экрана.

`userpatch.registerPatchPluginFunc(name, callback)` оборачивает `PluginLoader:createPluginInstance`. После успешного создания передаёт в callback **класс плагина**, который в коде называется `plugin`. Для доступа к новому экземпляру самого плагина существует `PluginLoader:getPluginInstance(name)`. Регистрация действует для следующих созданий подходящего плагина. Имя берётся из итоговой таблицы класса после загрузки `_meta.lua`. У Vocab Builder `_meta.lua` заменяет `vocabulary_builder` из `main.lua` на `vocabbuilder`. Поскольку callback вызывается при каждом создании, обёртки должны выдерживать повторный вызов. Метод `plugin.init` уже завершён к моменту callback.

Lua кэширует `require` по строке запроса. `require("db")` в Vocab Builder и `require("plugins/vocabbuilder.koplugin/db")` из патча могут загрузить один файл в разные таблицы. Для патча важна таблица, которой реально пользуется целевой код. Временная замена общего метода, такого как `InputDialog.new` или `Screen.getHeight`, требует восстановления сразу после защищённого вызова и до проброса ошибки. Замечания Claude `feedback_require_cache_keys.md` и `feedback_pcall_global_overrides.md` фиксируют эти причины для патчей проекта. [Разбор патчей](patches.md).

## 📝 Выделения, заметки и состояние

- [`ReaderHighlight`](../runtime/kindlehf-v2025.10/koreader/frontend/apps/reader/modules/readerhighlight.lua) владеет временным выделением. `saveHighlight(extend_to_sentence)` при необходимости расширяет выделение в режиме rolling, формирует аннотацию, добавляет её через `ReaderAnnotation:addItem` и возвращает индекс при наличии обеих границ. `editNote(index, is_new_note, text)` делегирует открытие диалога в `ReaderBookmark`.
- [`ReaderBookmark:setBookmarkNote(item_or_index, is_new_note, new_note, caller_callback)`](../runtime/kindlehf-v2025.10/koreader/frontend/apps/reader/modules/readerbookmark.lua) открывает `InputDialog`. Сохранение обновляет поле `annotation.note` и сообщает о смене типа аннотации событием `AnnotationsModified`. Отмена при создании новой заметки удаляет предварительно добавленное выделение.
- [`ReaderAnnotation`](../runtime/kindlehf-v2025.10/koreader/frontend/apps/reader/modules/readerannotation.lua) ведёт отсортированную коллекцию аннотаций и сохраняет её через `DocSettings`. Режимы rolling и paging используют разные координаты — строковые указатели позиции и числовые страницы соответственно. Сценарии, зависящие от геометрии, проверяй на обоих режимах.
- [`ReaderView`](../runtime/kindlehf-v2025.10/koreader/frontend/apps/reader/modules/readerview.lua) преобразует выделения в экранные прямоугольники и рисует их. В `drawHighlightRect` стиль выделения и маркер заметки — отдельные ветки. Параметр `draw_note_mark` используется вместе с настройкой `highlight_note_marker`.
- [`DataStorage`](../runtime/kindlehf-v2025.10/koreader/datastorage.lua) определяет корень данных. `settings.reader.lua` хранит настройки приложения, [`DocSettings`](../runtime/kindlehf-v2025.10/koreader/frontend/docsettings.lua) хранит настройки и аннотации книги, SQLite-файл `settings/vocabulary_builder.sqlite3` хранит словарь и прогресс изучения. Апгрейд или откат файлов установки проводят с отдельной копией этих данных. [Vocab Builder DB](../runtime/kindlehf-v2025.10/koreader/plugins/vocabbuilder.koplugin/db.lua).

## Поставка и воспроизводимый откат

1. Собери принятый ref и кандидат в разные каталоги. Для каждого ref дважды запусти `python3 tools/build.py --ref REF --distribution --package kindle.zip --output NEW_DIRECTORY` с инструментами сборки этой ревизии. Сверь байты и `SHA256SUMS`. В полном ZIP манифест `KOReader-UPDATE.sha256` содержит SHA-256 устанавливаемых файлов.
2. Выполни переход принятый ZIP → кандидат → принятый ZIP на отдельном профиле. На первом запуске открой EPUB и PDF. Сохрани выделение, позицию чтения и настройку. После обновления и отката проверь их повторное открытие, сохранение локальных файлов и отсутствие добавленных кандидатом путей. Прогони компактный экран и обе ориентации Paperwhite 12. [Сценарий первого открытия и отката](testing.md#локальный-запуск).
3. Проверь обновление и прерванный откат на временном томе. KUAL строит план из старого и нового манифестов. При прерывании запуск и обновление сначала восстанавливают предыдущие файлы по журналу `.koreader-project-pending-v1`. Для планового отката по USB сопоставь ZIP и `KOReader-INSTALL.state` одной версии. Книги, настройки, `.sdr` и базы копируй отдельно до миграции данных. [Установка и откат](deployment.md).
4. Сохрани отчёт и артефакты с хешами обоих ZIP и AppImage. Повторная проверка `tools/regression_evidence.py verify` связывает сценарии и сохранённые наблюдения с точными входами. Правила выпуска и полный перечень экранных проверок описаны в [кандидате в релиз](testing.md#кандидат-в-релиз).

## 🔍 Уточнения к прежнему CLAUDE.md

| Тема | Проверка по коду v2025.10 |
| --- | --- |
| Сигнатура `saveHighlight` | Первый явный параметр называется `extend_to_sentence`. `is_new_note` относится к `editNote` и `setBookmarkNote`. |
| Класс и экземпляр плагина | Отложенный callback получает класс и исполняется после успешного `plugin:new`. Комментарий в `userpatch.lua` про повторный `dofile` при каждом открытии описывает старую реализацию. `PluginLoader:loadPlugins` переиспользует таблицу классов. |
| Высота клавиатуры | [`InputDialog`](../runtime/kindlehf-v2025.10/koreader/frontend/ui/widget/inputdialog.lua) читает `getKeyboardDimen().h` у внутреннего [`InputText`](../runtime/kindlehf-v2025.10/koreader/frontend/ui/widget/inputtext.lua), когда клавиатура видима. `onKeyboardHeightChanged` связан с `InputDialog.reinit`. Жесты и позицию диалога проверяй после показа и скрытия клавиатуры. |
| Контейнеры | [`CenterContainer`](../runtime/kindlehf-v2025.10/koreader/frontend/ui/widget/container/centercontainer.lua) сохраняет `self.ignore` после переполнения. При динамическом изменении высоты учитывай этот флаг. [`ButtonDialog`](../runtime/kindlehf-v2025.10/koreader/frontend/ui/widget/buttondialog.lua) передаёт `anchor` в [`MovableContainer`](../runtime/kindlehf-v2025.10/koreader/frontend/ui/widget/container/movablecontainer.lua). |
| Масштаб UI | [`scaleBySize(px)`](../runtime/kindlehf-v2025.10/koreader/ffi/framebuffer.lua) округляет размер вверх по коэффициенту `min(width, height) / 600`. При пользовательском DPI override берёт среднее этого коэффициента и `dpi / 160`. Отдельный `scaleByDPI(dp)` использует `dpi / 160` всегда. |
| Обновление e-ink | `ui`, `fast` и `a2` — логические режимы. В [Kindle framebuffer](../runtime/kindlehf-v2025.10/koreader/ffi/framebuffer_mxcfb.lua) значение `ui` по умолчанию соответствует GC16_FAST, а для Zelda/Rex и MTK — AUTO. Заметка Claude `feedback_eink_fast_waveform.md` фиксирует потерю контраста на Kindle при частом `fast` в стриминге KOAssistant и переход на `ui`. Причина на уровне контроллера остаётся гипотезой. При повторяющихся обновлениях в этой сборке используй `ui` и проверяй границы обновляемой области на устройстве. |

## 📚 Справочники

- Структура Lua-фронтенда и обзор разработки. [Development Guide v2025.10](../upstream/koreader/doc/Development_guide.md) · [Онлайн-справочник](https://koreader.rocks/doc/topics/Development_guide.md.html).
- Доставка событий и цепочка отрисовки страницы. [Events v2025.10](../upstream/koreader/doc/Events.md) · [Онлайн-справочник](https://koreader.rocks/doc/topics/Events.md.html).
- Отладка, виджеты и модули плагинов. [Hacking v2025.10](../upstream/koreader/doc/Hacking.md) · [Hacking онлайн](https://koreader.rocks/doc/topics/Hacking.md.html) · [Индекс API](https://koreader.rocks/doc/).
- Разметка каталогов и запуск релизного пакета на Kindle. [Installation on Kindle devices](https://github.com/koreader/koreader/wiki/Installation-on-Kindle-devices).

Опубликованные справочники описывают текущий upstream. Для конкретных сигнатур, порядка хуков и поведения экрана сверяйся со снимком `v2025.10` и локальными изменениями.
