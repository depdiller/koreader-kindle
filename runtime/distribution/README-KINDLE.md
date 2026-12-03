# KOReader для Kindle

_Готовая сборка KindleHF с KOAssistant и нашими Lua-патчами._

---

## 📲 Установка

1. Убедись, что Kindle подготовлен к запуску сторонних приложений и использует KUAL. Для обычного обновления закрой KOReader и сохрани копию существующей установки и данных. [Установка KOReader на Kindle](https://github.com/koreader/koreader/wiki/Installation-on-Kindle-devices)
2. Распакуй ZIP и скопируй папки `koreader/` и `extensions/` в корень устройства. Для обновлений через KUAL положи рядом `KOReader-INSTALL.state` со страницы того же выпуска. Он содержит номер установленной версии и контрольные суммы файлов. Папка `optional-plugins/` предназначена для выбора дополнительных плагинов.
3. Отключи Kindle и запусти KOReader через KUAL. Проверь открытие книги, выделение и сохранение заметки. Для запросов KOAssistant настрой своего провайдера и ключ в меню плагина.

Для обновления выйди из KOReader, подключи Kindle к Wi-Fi и выбери **KUAL → KOReader → Update KOReader…**. После сообщения об успехе выбери **Start KOReader**. Для первого перехода с прежней сборки проекта достаточно скопировать из этого ZIP `extensions/koreader/menu.json` и `extensions/koreader/bin/koreader-ext.sh` в те же места при закрытых KOReader и KUAL. Книги, настройки, заметки и базы обновлятор оставляет на месте. После прерванной установки обе кнопки сначала восстанавливают предыдущие файлы.

## 🧩 Дополнительный интерфейс

- **Project: Title** подобран под версию KOReader в этом ZIP. Сначала отключи штатный Cover Browser в менеджере плагинов и перезапусти KOReader. Затем скопируй `optional-plugins/projecttitle.koplugin/` в `koreader/plugins/`, включи Project: Title и снова перезапусти KOReader.[^1]
- **SimpleUI** находится в `optional-plugins/simpleui.koplugin/` и включает исправление минутного обновления часов. При обновлении скопируй эту папку в `koreader/plugins/`, заменив файлы прежней версии. Если оба плагина включены и Project: Title загружается, он управляет библиотекой. Чтобы использовать SimpleUI, отключи Project: Title в менеджере плагинов и перезапусти KOReader.[^2]

## 📚 Исходники

Лицензия KOReader находится в `koreader/COPYING`. Лицензия KOAssistant находится в `koreader/plugins/koassistant.koplugin/LICENSE`. Лицензии дополнительных плагинов лежат в `optional-plugins/`.

Исходники и изменения проекта хранятся в [репозитории полной сборки KOReader](https://github.com/depdiller/koreader-kindle). Версии KOReader и плагинов закреплены в файле `runtime/dependencies.json` в Git-теге выпуска.

[^1]: Project: Title. [Установка и переключение Cover Browser](https://github.com/joshuacant/ProjectTitle/wiki/Installation).
[^2]: SimpleUI. [Репозиторий проекта](https://github.com/doctorhetfield-cmd/simpleui.koplugin).
