# KOReader для Kindle

_Готовая сборка KindleHF 2025.10 с KOAssistant v0.19.1, восемью Lua-патчами и правкой Vocabulary Builder._

---

## 📲 Установка

1. Убедись, что Kindle подготовлен к запуску сторонних приложений и использует KUAL. Для обычного обновления закрой KOReader и сохрани копию существующей установки и данных. [Установка KOReader на Kindle](https://github.com/koreader/koreader/wiki/Installation-on-Kindle-devices)
2. Распакуй ZIP и скопируй папки `koreader/` и `extensions/` в корень устройства, сохраняя структуру каталогов. Папка `optional-plugins/` предназначена для выбора дополнительных плагинов.
3. Отключи Kindle и запусти KOReader через KUAL. Проверь открытие книги, выделение и сохранение заметки. Для запросов KOAssistant настрой своего провайдера и ключ в меню плагина.

## 🧩 Дополнительный интерфейс

- **Project: Title v3.6** рассчитан на KOReader 2025.10. Сначала отключи штатный Cover Browser в менеджере плагинов и перезапусти KOReader. Затем скопируй `optional-plugins/projecttitle.koplugin/` в `koreader/plugins/`, включи Project: Title и снова перезапусти KOReader.[^1]
- **SimpleUI v1.3.5** находится в `optional-plugins/simpleui.koplugin/`. Она сохранена в той версии, которая была в материалах проекта. Проверка её совместимости с этим устройством и сборкой зависит от установки. При пробе SimpleUI используй штатный Cover Browser и устанавливай SimpleUI отдельно от Project: Title.[^2]

## 📚 Исходники

Лицензия KOReader находится в `koreader/COPYING`. Лицензия KOAssistant находится в `koreader/plugins/koassistant.koplugin/LICENSE`. Лицензии дополнительных плагинов лежат в `optional-plugins/`.

Исходники и изменения проекта хранятся в [репозитории полной сборки KOReader](https://github.com/depdiller/koreader-kindle). Исходный код базы KindleHF закреплён на официальном [KOReader v2025.10](https://github.com/koreader/koreader/tree/v2025.10). Оригинальный плагин доступен в [релизе KOAssistant v0.19.1](https://github.com/zeeyado/koassistant.koplugin/releases/tag/v0.19.1).

[^1]: Project: Title. [Установка и переключение Cover Browser](https://github.com/joshuacant/ProjectTitle/wiki/Installation).
[^2]: SimpleUI. [Репозиторий проекта](https://github.com/doctorhetfield-cmd/simpleui.koplugin).
