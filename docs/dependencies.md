# Обновление зависимостей KindleHF

_Рабочая история и выпуск ведутся в `main`._

## 📦 Что хранится в Git

| Компонент | Снимок для установки | Где сравнивать версии |
| --- | --- | --- |
| KOReader KindleHF | Чистый распакованный официальный пакет. Путь указан в манифесте. | Тег `kindlehf-upstream-v2025.10` и [подмодуль KOReader](../upstream/koreader/) с нативными исходниками и вложенными подмодулями. |
| KOAssistant | Снимок в [addons/plugins](../addons/plugins/) с нашими коммитами. | Тег `koassistant-default-v0.19.1` хранит оригинал. Upstream-коммит указан в манифесте. |
| SimpleUI и Project: Title | Чистые снимки в [runtime/plugins](../runtime/plugins/). Оба идут в `optional-plugins/` внутри ZIP. | Upstream-коммиты записаны отдельно. Project: Title привязан к линии KOReader, указанной в его релизе. |
| Наши изменения | [Патчи и иконки](../addons/) плюс [правка reader.lua](../runtime/overrides/reader.patch). | Последовательность тематических коммитов в `git log --first-parent main`. |

[Манифест](../runtime/dependencies.json) фиксирует версию, исходный репозиторий и коммит, имя и SHA-256 исходного ZIP каждого пакета. Для чистых снимков также фиксируется отпечаток имён, байтов и исполняемости файлов. Для KOAssistant чистая версия закреплена отдельным тегом, а рабочие файлы допускают правки. SimpleUI 1.3.5 сохранён из архива ветки, поэтому его идентичность задаёт полный коммит из комментария ZIP. Совместимость этой версии SimpleUI с нашей сборкой ещё требует проверки на Kindle.

При сборке из Git манифест читается из выбранного коммита. Сборка сверяет `koreader/git-rev`, Gitlink подмодуля, отпечатки чистых снимков, версию KOAssistant и требование Project: Title. Для `--worktree` Gitlink читается из индекса. После смены закреплённого upstream-коммита добавь `upstream/koreader` в индекс перед тестом. Исторические теги до манифеста используют прежние пути. Для ZIP достаточно обычного клона. `git submodule update --init --recursive` нужен для работы с исходниками KOReader.

## 🔎 Как проверять версии

```sh
python3 tools/dependencies.py status
python3 tools/dependencies.py status --upstream
python3 tools/dependencies.py verify-archive kindlehf builds/originals/koreader-kindlehf-v2025.10.zip
git diff kindlehf-2025.10-2 main -- addons/ runtime/
```

Команда `status --upstream` запрашивает последние опубликованные релизы через `gh`. Это кандидаты для проверки. При обновлении смотри release notes, требования к версии KOReader и к Cover Browser, изменения лицензий и API методов из [разбора патчей](patches.md). Например, Project: Title 3.6 заявлен для KOReader 2025.10, а 3.7 для 2026.03. На оригинале 2026.03 оба наших текстовых diff применяются, однако смешанная связка с Project: Title 3.6 несовместима по требованиям автора. [Релизы Project: Title](https://github.com/joshuacant/ProjectTitle/releases)

## 🛠️ Как обновить пакет

1. Скачай нужный официальный ZIP в `builds/originals/`. Сверь SHA-256 с upstream, когда он опубликован. Для импорта нового выпуска зафиксируй коммит, новый SHA-256 и имя архива в манифесте. ZIP из ветки SimpleUI подтверждается комментарием архива или сверкой с выбранным Git-коммитом.
2. Распакуй пакет в отдельный каталог. Замени чистый снимок целиком, чтобы ушли удалённые upstream файлы. Для чистого снимка выполни `python3 tools/dependencies.py fingerprint <каталог>` и внеси результат в `tree_sha256`.
3. При смене KindleHF поменяй одновременно путь и версию чистой базы, Gitlink `upstream/koreader` и связку Project: Title. Обнови копию лицензии Project: Title из выбранного тега при смене его пакета. Проверь контекст `reader.patch` и `vocabbuilder.patch`, методы Lua-хуков, интерфейсный плагин и его взаимодействие с Cover Browser. Проверки с устройства перечислены в [разборе патчей](patches.md).
4. Для KOAssistant сначала сохрани локальный diff. Импортируй чистый upstream отдельным коммитом и поставь на него новый тег `koassistant-default-<версия>`. Затем перенеси наш diff в следующем коммите. Сверь в том числе `23-koa-popup.lua` и ограничение на обновление из меню плагина. Проверь, какие из прежних изменений уже реализованы upstream.
5. Собери `--worktree` для быстрой проверки. После коммита запусти `bash tools/check.sh`. Он проверяет ZIP и SHA-256, сравнивает два архива и компилирует Lua из собранного пакета. На Kindle проверь запуск, затронутые сценарии патчей и интерфейсный плагин. Зафиксируй в заметках к выпуску, какие сочетания и сценарии проверены, и опубликуй проверенный тег по [инструкции выпуска](deployment.md).

```sh
mkdir -p builds
# До импорта чистого KOAssistant. Подставь baseline_tag из манифеста.
git diff --binary koassistant-default-v0.19.1 HEAD -- addons/plugins/koassistant.koplugin > builds/koassistant-local.patch
# После коммита чистой версии и установки нового тега.
git apply --3way builds/koassistant-local.patch
```

При конфликте проверь обе версии и перенеси смысл правки вручную. `git apply --3way` использует старые файлы по их идентификаторам Git, поэтому обычный полный клон подходит для переноса лучше shallow-клона. [Git apply](https://git-scm.com/docs/git-apply#Documentation/git-apply.txt---3way)

## 🧩 Почему эта схема подходит проекту

- **Снимки плюс манифест.** Go сохраняет зависимости рядом с проектом и сверяет `vendor/modules.txt` при сборке. Buildroot сочетает хеши исходных архивов и патчи. У нас тот же принцип позволяет собрать старое состояние даже при исчезновении исходного ZIP, пока доступны его файлы в Git. Цена автономности — рост истории при импорте новых двоичных сборок. Готовые ZIP поэтому лежат в GitHub Releases. [Go modules](https://go.dev/ref/mod#vendoring) · [Buildroot](https://buildroot.org/downloads/manual/manual.html#adding-packages-hash)
- **Подмодуль для исходников.** Сам KOReader фиксирует собственные нативные зависимости подмодулями. Gitlink подходит для отдельной истории, но обычный клон получает указатель на коммит и не загружает код. Если появятся постоянные изменения нативного ядра, имеет смысл закреплять коммит нашего форка. Для трёх Lua-плагинов встроенные копии дают совместный diff и автономные сборки. [Git submodules](https://git-scm.com/docs/gitsubmodules) · [Подмодули KOReader v2025.10](https://raw.githubusercontent.com/koreader/koreader/v2025.10/.gitmodules)
- **Совместимость отмечается рядом с версией.** KindleModding публикует манифест с версиями пакетов и поддерживаемыми платформами. Наш манифест также описывает связку, из которой получается один установочный архив. Перенос хуков и проверка интерфейса остаются отдельным этапом. [Манифест KindleModding](https://github.com/KindleModding/repo/blob/main/manifest.v2.json)
