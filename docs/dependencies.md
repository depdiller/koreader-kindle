# Обновление зависимостей KindleHF

_Рабочая история и выпуск ведутся в `main`._

## 📦 Что хранится в Git

| Компонент | Снимок для установки | Где сравнивать версии |
| --- | --- | --- |
| KOReader KindleHF | Чистый распакованный официальный пакет. Путь указан в манифесте. | Тег `kindlehf-upstream-v2025.10` и [подмодуль KOReader](../upstream/koreader/) с нативными исходниками и вложенными подмодулями. |
| KOAssistant | Проектная версия в [addons/plugins](../addons/plugins/) с [собственными пакетами](koassistant.md#пакеты-проектной-версии). | Тег `koassistant-default-v0.19.1` хранит оригинал. Upstream-коммит указан в манифесте. |
| SimpleUI и Project: Title | Чистые снимки в [runtime/plugins](../runtime/plugins/). Оба идут в `optional-plugins/` внутри ZIP. | Upstream-коммиты записаны отдельно. Project: Title привязан к линии KOReader, указанной в его релизе. |
| Наши изменения | [Патчи и иконки](../addons/) плюс [правка reader.lua](../runtime/overrides/reader.patch). | Последовательность тематических коммитов в `git log --first-parent main`. |

[Манифест](../runtime/dependencies.json) фиксирует версию, исходный репозиторий и коммит, имя и SHA-256 исходного ZIP каждого пакета. Для чистых снимков также фиксируется отпечаток имён, байтов и исполняемости файлов. Для KOAssistant чистая версия закреплена отдельным тегом, а рабочие файлы допускают правки. SimpleUI 1.3.5 сохранён из архива ветки, поэтому его идентичность задаёт полный коммит из комментария ZIP. Совместимость SimpleUI с нашей сборкой проверяется на стенде с выбранным интерфейсным плагином.

При сборке из Git манифест читается из выбранного коммита. Сборка сверяет `koreader/git-rev`, Gitlink подмодуля, отпечатки чистых снимков, версию KOAssistant и требование Project: Title. Для `--worktree` Gitlink читается из индекса. После смены закреплённого upstream-коммита добавь `upstream/koreader` в индекс перед тестом. Исторические теги до манифеста используют прежние пути. Для ZIP достаточно обычного клона. `git submodule update --init --recursive` нужен для работы с исходниками KOReader.

## 🔎 Как проверять версии

```sh
python3 tools/dependencies.py status
python3 tools/dependencies.py status --upstream
python3 tools/dependencies.py verify-archive kindlehf builds/originals/koreader-kindlehf-v2025.10.zip
git diff kindlehf-2025.10-2 main -- addons/ runtime/
```

Команда `status --upstream` запрашивает последние опубликованные релизы через `gh`. Это кандидаты для проверки. При обновлении смотри release notes, требования к версии KOReader и к Cover Browser, изменения лицензий и API методов из [разбора патчей](patches.md).

## 🛠️ Как обновить пакет

1. Скачай нужный официальный ZIP в `builds/originals/`. Сверь SHA-256 с upstream, когда он опубликован. Для импорта нового выпуска зафиксируй коммит, новый SHA-256 и имя архива в манифесте. ZIP из ветки SimpleUI подтверждается комментарием архива или сверкой с выбранным Git-коммитом.
2. Распакуй пакет в отдельный каталог. Замени чистый снимок целиком, чтобы ушли удалённые upstream файлы. Для чистого снимка выполни `python3 tools/dependencies.py fingerprint <каталог>` и внеси результат в `tree_sha256`.
3. При смене KindleHF поменяй одновременно путь и версию чистой базы, Gitlink `upstream/koreader` и связку Project: Title. Обнови копию лицензии Project: Title из выбранного тега при смене его пакета. Проверь контекст `reader.patch` и `vocabbuilder.patch`, методы Lua-хуков, интерфейсный плагин и его взаимодействие с Cover Browser. Сценарии для стенда перечислены в [разборе патчей](patches.md).
4. Для KOAssistant сначала сохрани локальный diff. Импортируй чистый upstream отдельным коммитом и поставь на него новый тег `koassistant-default-<версия>`. Перенеси изменения по [пакетам проектной версии](koassistant.md#пакеты-проектной-версии), сохранив публичные имена и контракты. При переносе отдельного исправления из upstream достаточно адаптировать его в соответствующем пакете и добавить пример регрессии. Сверь в том числе `23-koa-popup.lua` и ограничение на обновление из меню плагина. Проверь, какие из прежних изменений уже реализованы upstream.
5. Собери `--worktree` для быстрой проверки. После коммита запусти `bash tools/check.sh`. Он проверяет ZIP и SHA-256, сравнивает два архива и компилирует Lua из собранного пакета. Локально прогони сценарии затронутых компонентов из [матрицы](testing.md#матрица-сценариев). При смене KindleHF повтори базовый прогон на всех профилях с AppImage новой версии. На этапе ревью запиши проверенные сочетания версий. Запуск, затронутые патчи и выбранный интерфейсный плагин проверь из собранного ZIP до его установки. [Критерии проверок](testing.md#кандидат-в-релиз)

```sh
mkdir -p builds
# До импорта чистого KOAssistant. Подставь baseline_tag из манифеста.
git diff --binary koassistant-default-v0.19.1 HEAD -- addons/plugins/koassistant.koplugin > builds/koassistant-local.patch
# После коммита чистой версии и установки нового тега.
git apply --3way builds/koassistant-local.patch
```

При конфликте проверь обе версии и перенеси смысл правки вручную. `git apply --3way` использует старые файлы по их идентификаторам Git, поэтому обычный полный клон подходит для переноса лучше shallow-клона. [Git apply](https://git-scm.com/docs/git-apply#Documentation/git-apply.txt---3way)

## MuPDF для записи заметок

Поставка использует MuPDF 1.26.10 из закреплённого KOReader с пятью дополнительными функциями для изменения аннотаций. [Фиксация исходников и бинарников](../addons/native/pdf-note/lock.json) хранит KOReader, KOReader-base, SHA-256 штатной библиотеки, исходников и пересобранных файлов. ZIP получает ARM-библиотеку. AppImage получает соответствующую библиотеку Linux aarch64 или x86_64 только на время теста.

Для пересборки из корня проекта используй Docker и Python 3. Возьми объект KOReader-base из закреплённого upstream-подмодуля либо из отдельного клона `https://github.com/koreader/koreader-base.git`.

```sh
git submodule update --init upstream/koreader
git -C upstream/koreader submodule update --init base
python3 tools/native/pdf-note/build.py \
  --base upstream/koreader/base \
  --cache builds/pdf-note-deps \
  --runtime runtime/kindlehf-v2025.10/koreader \
  --native addons/native/pdf-note \
  --output builds/pdf-note-rebuild
```

На Linux каталог для результата должен быть доступен контейнерному пользователю ko (UID 1001). Сценарий получает восемь закреплённых зависимостей и затем компилирует без сети. Сначала он сравнивает контрольную библиотеку со штатной посекционно, исключая отладочную ссылку. Затем проверяет все экспортируемые функции и SHA-256 новой ARM-библиотеки. Результат находится в `builds/pdf-note-rebuild/prod/libwrap-mupdf.so`. При сборке на ARM-хосте можно указать закреплённый статический `qemu-x86_64` через `--qemu`.

Для проверочных библиотек вызови `bash tools/native/pdf-note/desktop.sh ARCH builds/pdf-note-rebuild/inputs EXTRACTED_APPIMAGE addons/native/pdf-note NEW_OUTPUT`. Для `aarch64` дополнительно нужны собранный образ `koreader-ui-test:latest` из [tools/ui/Dockerfile](../tools/ui/Dockerfile) и шестой аргумент с каталогом пакетов из [контрольного списка](../tools/native/pdf-note/aarch64.sha256). Для `x86_64` шестой аргумент на ARM-хосте принимает путь к статическому QEMU. Сверь `NEW_OUTPUT/production/libwrap-mupdf.so` с SHA-256 для соответствующей архитектуры.

При смене базы повтори контрольную сборку, проверь ABI и три SHA-256, а затем прогони UI- и ARM-сценарии PDF из проверяемого ZIP. Для ARM-проверки нужны `qemu-arm`, sysroot `armhf`, Python с `pypdf` и `SHA256SUMS` рядом с архивом. Каталог для результата должен быть новым.

```sh
python3 tools/test-pdf-note-native.py builds/release/kindle.zip \
  --sysroot /usr/arm-linux-gnueabihf --output builds/pdf-note-check
```

[Проверка ZIP и сценарии обновления](testing.md#zip-первое-открытие-и-обновление)

## 🧩 Почему эта схема подходит проекту

- **Снимки плюс манифест.** Go сохраняет зависимости рядом с проектом и сверяет `vendor/modules.txt` при сборке. Buildroot сочетает хеши исходных архивов и патчи. У нас тот же принцип позволяет собрать старое состояние даже при исчезновении исходного ZIP, пока доступны его файлы в Git. Цена автономности — рост истории при импорте новых двоичных сборок. Готовые ZIP поэтому лежат в GitHub Releases. [Go modules](https://go.dev/ref/mod#vendoring) · [Buildroot](https://buildroot.org/downloads/manual/manual.html#adding-packages-hash)
- **Подмодуль для исходников.** Сам KOReader фиксирует собственные нативные зависимости подмодулями. Gitlink подходит для отдельной истории, но обычный клон получает указатель на коммит и не загружает код. Если появятся постоянные изменения нативного ядра, имеет смысл закреплять коммит нашего форка. Для трёх Lua-плагинов встроенные копии дают совместный diff и автономные сборки. [Git submodules](https://git-scm.com/docs/gitsubmodules) · [Подмодули KOReader v2025.10](https://raw.githubusercontent.com/koreader/koreader/v2025.10/.gitmodules)
- **Совместимость отмечается рядом с версией.** KindleModding публикует манифест с версиями пакетов и поддерживаемыми платформами. Наш манифест также описывает связку, из которой получается один установочный архив. Перенос хуков и проверка интерфейса остаются отдельным этапом. [Манифест KindleModding](https://github.com/KindleModding/repo/blob/main/manifest.v2.json)
