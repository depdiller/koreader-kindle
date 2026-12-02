# Расширения KOReader для Kindle

_Восстановленный набор для KindleHF v2025.10. Линия первого снимка от 19 мая 2026 года._

| Компонент | Путь в этом репозитории | Путь относительно корня установки Kindle |
| --- | --- | --- |
| Компактные меню выделения, словаря, перевода и ответа AI | [patches](patches/) | `koreader/patches/` |
| Заметки, редактор и карточки Vocabulary Builder | [patches](patches/) | `koreader/patches/` |
| Иконки меню | [icons](icons/) | `koreader/icons/` |
| Правка автора и заголовка книги в штатном Vocab Builder | [override](overrides/vocabbuilder.patch) | `koreader/plugins/vocabbuilder.koplugin/main.lua` |
| Изменённый KOAssistant | [plugins/koassistant.koplugin](plugins/koassistant.koplugin/) | `koreader/plugins/koassistant.koplugin/` |

Для точной установки правки Vocab Builder нужен исходный файл из [официального KindleHF v2025.10](https://github.com/koreader/koreader/releases/tag/v2025.10). Unified diff применяется из каталога, содержащего `koreader/`, командой `patch -f -F 0 -p1 < /путь/к/overrides/vocabbuilder.patch`. Сначала подготовь копию установки и проверь её. Некоторые патчи вызывают внутренние API друг друга, поэтому устанавливай и откатывай их тегами набора.

KOAssistant основан на upstream-релизе [v0.19.1](https://github.com/zeeyado/koassistant.koplugin/releases/tag/v0.19.1). Рабочая копия, изменявшаяся в апреле и мае 2026 года, содержит правки форматирования ответов, построения промптов и стриминга. Лицензия GPL-3.0 и уведомления об авторстве находятся [в каталоге плагина](plugins/koassistant.koplugin/). Дистрибутив KOReader и неизменённые сторонние плагины поставляются их авторами отдельно.
