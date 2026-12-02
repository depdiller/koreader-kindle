# Архитектура KOReader на Kindle

_Восстановленная сборка Kindle HF на базе KOReader v2025.10. Срез кода и проверка утверждений из прежнего `CLAUDE.md`._

---

## 📦 Версия и границы сборки

Основа проекта — официальный пакет `koreader-kindlehf-v2025.10.zip`. SHA-256 исходного ZIP совпал с GitHub Releases. Тег KOReader указывает на коммит `8726233`, подмодуль `base` на `1ec45dc`. [Релиз](https://github.com/koreader/koreader/releases/tag/v2025.10) · [SHA-256 пакета Kindle HF](https://github.com/koreader/koreader/releases/expanded_assets/v2025.10) · [Дерево исходников тега](https://github.com/koreader/koreader/tree/v2025.10).

В [runtime/kindlehf-v2025.10](../runtime/kindlehf-v2025.10/) лежит развёрнутая основа установки с Lua-исходниками, готовыми Linux ARM HF библиотеками и ресурсами. Исходное дерево с файлами сборки и тестами находится в [upstream/koreader](../upstream/koreader/). Цели сборки и нативные зависимости привязаны к тегу KOReader и его подмодулям. [Исходники KOReader Base](https://github.com/koreader/koreader-base/tree/1ec45dcacb39b20a9b60916b8c9721519447cd5e) · [Сборка из исходников](../upstream/koreader/doc/Building.md).

Сравнение восстановленного дерева с официальным ZIP показало две замены файлов из поставки и 16 новых файлов для Kindle. Проектные инструкции Claude и служебные файлы macOS находятся за пределами установки.

| Изменение | Назначение |
| --- | --- |
| [Восемь патчей Lua](../addons/patches/) | Загружаются при запуске KOReader из `koreader/patches/`. |
| [Восемь SVG `hl.*`](../addons/icons/) | Иконки пользовательских действий в диалогах. При развёртывании попадают в `koreader/icons/`. |
| [Переопределение `reader.lua`](../runtime/recovered/reader.patch) | Сохраняет восстановленные байты. Отличие только в комментарии `confwig` вместо `config`. |
| [Переопределение Vocab Builder](../addons/overrides/vocabbuilder.patch) | В ручном действии «добавить слово из словаря» передаёт в `WordLookedUp` источник в формате `title - authors` при наличии обоих полей. Использует `title`, `display_title` или локализованное `Dictionary lookup` как запасные значения. |
| [KOAssistant](koassistant.md) | Отдельный каталог `koassistant.koplugin`, устанавливается как плагин в `koreader/plugins/`. В первоначальном дереве KOReader этого каталога нет. |

Это сравнение устанавливает происхождение локальных файлов. Версии дополнительных файлов на физическом Kindle нужно сверять с самим устройством.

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

[`userpatch.lua`](../runtime/kindlehf-v2025.10/koreader/frontend/userpatch.lua) читает обычные файлы `<DataStorage:getDataDir()>/patches/` без рекурсии. На Kindle без `KO_HOME` каталог данных — текущий каталог установки. Первая цифра имени задаёт фазу. `0` — ранний запуск после обновления при наличии маркера, `1` — ранний запуск каждый раз, `2` — после загрузки UIManager, `8` — перед сохранением настроек при завершении, `9` — после `Device:exit()`. Внутри фазы действует естественная сортировка. Все восстановленные патчи относятся к фазе `2`. [Справка User patches](https://github.com/koreader/koreader/wiki/User-patches).

Каждый Lua-файл запускается через `pcall(dofile, fullpath)`. Результат пишется в `userpatch.execution_status`, ошибка попадает в лог, а ошибка при загрузке позднего патча ещё выводится через `InfoMessage`. Статус успешной загрузки описывает исполнение верхнеуровневого Lua. Он не подтверждает, что подменённый метод вызван в нужном сценарии, и не восстанавливает частично заменённые методы.

[`PluginLoader`](../runtime/kindlehf-v2025.10/koreader/frontend/pluginloader.lua) сканирует `plugins/` и настроенные дополнительные пути. При загрузке `*.koplugin` он временно ставит каталог плагина первым в `package.path`, исполняет `main.lua` и добавляет метаданные из `_meta.lua`. Список классов плагинов кэшируется на процесс. При смене ReaderUI или FileManager заново создаётся экземпляр класса с атрибутами текущего экрана.

`userpatch.registerPatchPluginFunc(name, callback)` оборачивает `PluginLoader:createPluginInstance`. После успешного создания передаёт в callback **класс плагина**, который в коде называется `plugin`. Для доступа к новому экземпляру самого плагина существует `PluginLoader:getPluginInstance(name)`. Регистрация действует для следующих созданий подходящего плагина. Имя берётся из итоговой таблицы класса после загрузки `_meta.lua`. У Vocab Builder `_meta.lua` заменяет `vocabulary_builder` из `main.lua` на `vocabbuilder`. Поскольку callback вызывается при каждом создании, обёртки должны выдерживать повторный вызов. Метод `plugin.init` уже завершён к моменту callback.

Lua кэширует `require` по строке запроса. `require("db")` в Vocab Builder и `require("plugins/vocabbuilder.koplugin/db")` из патча могут загрузить один файл в разные таблицы. Для патча важна таблица, которой реально пользуется целевой код. Временная замена общего метода, такого как `InputDialog.new` или `Screen.getHeight`, требует восстановления сразу после защищённого вызова и до проброса ошибки. Замечания Claude `feedback_require_cache_keys.md` и `feedback_pcall_global_overrides.md` фиксируют эти причины для восстановленных патчей. [Разбор восьми патчей](patches.md).

## 📝 Выделения, заметки и состояние

- [`ReaderHighlight`](../runtime/kindlehf-v2025.10/koreader/frontend/apps/reader/modules/readerhighlight.lua) владеет временным выделением. `saveHighlight(extend_to_sentence)` при необходимости расширяет выделение в режиме rolling, формирует аннотацию, добавляет её через `ReaderAnnotation:addItem` и возвращает индекс при наличии обеих границ. `editNote(index, is_new_note, text)` делегирует открытие диалога в `ReaderBookmark`.
- [`ReaderBookmark:setBookmarkNote(item_or_index, is_new_note, new_note, caller_callback)`](../runtime/kindlehf-v2025.10/koreader/frontend/apps/reader/modules/readerbookmark.lua) открывает `InputDialog`. Сохранение обновляет поле `annotation.note` и сообщает о смене типа аннотации событием `AnnotationsModified`. Отмена при создании новой заметки удаляет предварительно добавленное выделение.
- [`ReaderAnnotation`](../runtime/kindlehf-v2025.10/koreader/frontend/apps/reader/modules/readerannotation.lua) ведёт отсортированную коллекцию аннотаций и сохраняет её через `DocSettings`. Режимы rolling и paging используют разные координаты — строковые указатели позиции и числовые страницы соответственно. Сценарии, зависящие от геометрии, проверяй на обоих режимах.
- [`ReaderView`](../runtime/kindlehf-v2025.10/koreader/frontend/apps/reader/modules/readerview.lua) преобразует выделения в экранные прямоугольники и рисует их. В `drawHighlightRect` стиль выделения и маркер заметки — отдельные ветки. Параметр `draw_note_mark` используется вместе с настройкой `highlight_note_marker`.
- [`DataStorage`](../runtime/kindlehf-v2025.10/koreader/datastorage.lua) определяет корень данных. `settings.reader.lua` хранит настройки приложения, [`DocSettings`](../runtime/kindlehf-v2025.10/koreader/frontend/docsettings.lua) хранит настройки и аннотации книги, SQLite-файл `settings/vocabulary_builder.sqlite3` хранит словарь и прогресс изучения. Апгрейд или откат файлов установки проводят с отдельной копией этих данных. [Vocab Builder DB](../runtime/kindlehf-v2025.10/koreader/plugins/vocabbuilder.koplugin/db.lua).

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
