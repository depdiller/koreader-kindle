# Сборка, установка и откат KOReader

_KindleHF v2025.10. Команды выполняются из корня репозитория._

---

## 📦 Готовые сборки и входы

Готовый ZIP и `SHA256SUMS` доступны в [последнем выпуске приватного репозитория](https://github.com/depdiller/koreader-kindle/releases/latest). На другом компьютере достаточно скачать ZIP и открыть `README-KINDLE.md`. [Инструкция из архива](../runtime/distribution/README-KINDLE.md)

| Путь | Назначение |
| --- | --- |
| `builds/originals/` | Шесть исходных ZIP, включая официальные v2025.10 и v2026.03 и архивы трёх внешних плагинов. Их хеши записаны в [контрольных суммах](original-archives.sha256). |
| `builds/releases/` | Архивы прежних выпусков, отдельные слои расширений и Git bundle. Новые полные выпуски публикуются в GitHub Releases. |
| [runtime/kindlehf-v2025.10](../runtime/kindlehf-v2025.10/) | Чистый распакованный релиз KindleHF с двоичными библиотеками и Lua. |
| [runtime/plugins](../runtime/plugins/) | Сверенные копии SimpleUI и Project: Title. В полном ZIP они лежат в `optional-plugins/`. Порядок включения указан в `README-KINDLE.md`. |
| [upstream/koreader](../upstream/koreader/) | Upstream-репозиторий на `8726233277a86575c3139b7bcb1ce735361dafc9`. Для нового клона используй `git submodule update --init --recursive`. Для нативной сборки и эмулятора следуй [Building.md](../upstream/koreader/doc/Building.md) выбранной версии. |

`v2026.03` находится в оригинальных архивах как отдельная база для возможного переноса. Текущий набор патчей сверяли с `v2025.10`.

## 🛠️ Сборка из Git

Нужны Python 3.9+, Git и системный `patch`. [Сценарий сборки](../tools/build.py) выгружает из указанной ревизии совместимую пару `runtime/` и `addons/`, накладывает изменения и пишет в новый локальный каталог. Полная архивная сборка сохраняет даже найденную правку комментария в `reader.lua`. Сборка слоя расширений включает 8 Lua-файлов, 8 иконок и целиком подготовленный `main.lua` Vocab Builder. Параметр `--distribution` собирает полный выпуск с KOAssistant, дополнительными плагинами в `optional-plugins/` и инструкцией. Параметр `--with-koassistant` по-прежнему подходит для сборки отдельного слоя расширений. Параметр `--worktree` использует незакоммиченные правки. Для повторной сборки выпуска используй инструменты из его тега и передай этот тег в `--ref`. Точный опубликованный ZIP `kindlehf-2025.10-2` лежит в GitHub Releases. Текущий сборщик умеет собирать из обоих тегов. Режим `--distribution` доступен с `kindlehf-2025.10-2`.

```sh
python3 tools/build.py --ref main --distribution \
  --output builds/check-full
python3 tools/build.py --ref main \
  --addons-only --with-koassistant --output builds/check-addons
```

`bash tools/check.sh` проверяет текущий коммит, для прогона нужны LuaJIT, `shasum` и `unzip`. Порядок обновления upstream описан в [инструкции по зависимостям](dependencies.md).

Перед установкой прогони локально [проверки кандидата](testing.md#кандидат-в-релиз). GitHub Actions дополнительно повторяет базовые проверки и сохраняет PNG, координаты, журнал обновлений и показатели памяти.

## 📲 Установка на Kindle

Готовь сборку локально. Подключай Kindle, когда собираешься загрузить новую версию.

1. Выйди из KOReader и подключи Kindle. Для USB-накопителя найди том в `/Volumes`. Если модель использует MTP, открой Kindle в MTP-клиенте.
2. Перед пробной установкой сохрани копию заменяемых файлов. Для патчей заметок и карточек отдельно скопируй книжные `.sdr`, настройки и базу Vocabulary Builder из каталога данных KOReader. Когда используются журналы `-wal` и `-shm`, снимай их вместе с базой после выхода из приложения. Место хранения может переопределяться `KO_HOME`.
3. Для существующей установки v2025.10 копируй только нужные файлы из `builds/check-addons/koreader/` по тем же относительным путям. Для нового развёртывания используй полную сборку с `koreader/` и `extensions/koreader/`. При подключённом томе можно сравнить слой командой `rsync -rcnvi builds/check-addons/ "/Volumes/Kindle/"`. Перед копированием проверь фактическое имя тома и пути, особенно если Kindle использует MTP.
4. После запуска пройди [проверку Paperwhite 12](testing.md#проверка-на-paperwhite-12). Запиши ревизию архива, версию прошивки и результаты затронутых сценариев.

[Официальная установка на Kindle](https://github.com/koreader/koreader/wiki/Installation-on-Kindle-devices).

Для сверки установленного кода по SHA-256 укажи том Kindle или корень локальной копии и скачанный ZIP. Проверка охватывает устанавливаемые файлы. Инструкция и необязательные плагины в корне ZIP в неё не входят.

```sh
python3 tools/compare_install.py "/Volumes/Kindle" \
  koreader-kindlehf-v2025.10-2.zip
```

`CHANGED` и `MISSING` показывают отличия от архивов. `UNLISTED` перечисляет дополнительные расширения на устройстве.

## ↩️ Откат и версии

Зафиксируй изменение каждого плагина или совместимого набора патчей отдельным коммитом. Для проверенной установки поставь локальный тег. Чтобы откатить код, собери предыдущий тег в новый каталог и верни соответствующие файлы на устройство. Если очередная версия добавила новый патч, убери с устройства только этот добавленный файл после сверки со списком установки. Данные и конфигурации Kindle восстанавливай из отдельной копии, если обновление меняло их формат или выполняло миграцию. Откат Lua сам по себе не возвращает состояние SQLite и книжных заметок.

Тег `kindlehf-2025.10-2` отмечает первый единый ZIP. `kindlehf-2025.10-1` и `addons-v0.1.0` отмечают предыдущую сборку и её слой расширений.

## 🧾 История изменений

`kindlehf-upstream-v2025.10` отмечает чистую базу KindleHF. `koassistant-default-v0.19.1` отмечает оригинальный KOAssistant в дереве проекта. В `main` за этой базой идут тематические коммиты по KOAssistant, отдельным плагинам и патчам. Они фиксируют проверенные изменения сохранившейся сборки. Порядок учитывает зависимости. Хронология известных решений описана отдельно. [История KOAssistant](koassistant.md)

```sh
git log --first-parent --reverse --oneline main
git diff koassistant-default-v0.19.1 main -- addons/plugins/koassistant.koplugin
```

## Публикация полной сборки

Правки вноси в `main` последовательно, одним коммитом на изменение. Отправляй их в [приватный репозиторий полной сборки](https://github.com/depdiller/koreader-kindle). Для выпуска выбери новый номер и подготовь ZIP из выбранного коммита.

```sh
candidate=$(git rev-parse --verify 'main^{commit}')
release_tag=kindlehf-2025.10-3
package=koreader-kindlehf-v${release_tag#kindlehf-}
python3 tools/build.py --ref "$candidate" --distribution \
  --package "$package.zip" --output "builds/$package"
(cd "builds/$package" && shasum -a 256 -c SHA256SUMS)
```

Пройди [проверки кандидата](testing.md#кандидат-в-релиз) и запиши итог в `builds/$package/release-notes.md`. Установи именно этот ZIP для прогона на Paperwhite 12. После приёмки поставь тег на проверенный коммит и опубликуй тот же архив. Используй значения переменных из шага подготовки.

```sh
git tag -a "$release_tag" "$candidate" -m "KOReader KindleHF ${release_tag#kindlehf-}"
git push --atomic origin main "refs/tags/$release_tag"
gh release create "$release_tag" "builds/$package/$package.zip" "builds/$package/SHA256SUMS" \
  --repo depdiller/koreader-kindle --verify-tag --title "KOReader KindleHF ${release_tag#kindlehf-}" \
  --notes-file "builds/$package/release-notes.md"
```

Упаковщик сортирует пути и нормализует время и режимы ZIP. При одинаковых версиях Python и zlib сборка из одного тега даёт идентичный ZIP.

Для индивидуальной сверки скачай ZIP и `SHA256SUMS` в одну папку и выполни `shasum -a 256 -c SHA256SUMS`. Скачать ZIP по приватной ссылке может пользователь с доступом к репозиторию. Передать сам файл можно отдельно от ссылки.

Прежний [репозиторий плагина](https://github.com/depdiller/koreader-kindle-addons) хранит опубликованный KOAssistant как отдельный снимок. Исходники и установочные выпуски проекта дальше ведутся в репозитории полной сборки.
