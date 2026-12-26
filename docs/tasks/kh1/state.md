# KH1 · KindleHF
task-coordinator v8.1 · проект v1 · координатор проекта KindleHF, передача 01a2558a-5acb-7fb3-bdc7-ce9344f2d60f.
Ветка codex/kindlehf-architecture, [черновик 30](https://github.com/depdiller/koreader-kindle/pull/30). Вход c91add1 сохраняет слияние c5b2a59 и 699d457. Эталон 8d22a5e (#43). Основное дерево занято. Публикация, слияние в main, устройство и сообщения в PR исключены из этой итерации.
## KH1-D · проектирование
Лидеры GPT-6.3 Astra, дизайн принят. [Решения и матрицы](contracts.md). KH1-I — интеграция с 8d22a5e. Вопросы между владельцами и ответы в записях ниже.
- [ui](ui.md) 01a2b1d5-3f1e-7dc2-8829-8fe3a3a04c70 (D 01a2b1d5-3fb2-7a70-affe-aba80f7bab7f) — Общие UI, 2-action-layout, 2-dialog-ownership, 2-quote-style, quote-background, ui/action-*
- [reading](reading.md) 01a2b1d5-5483-7e72-8722-f4617a87b20e (D 01a2b1d5-550f-7160-8336-3d12833af518) — ReaderHighlight 2-highlight-compact, 28, selection/
- [notes](notes.md) 01a2b1d5-5b45-7fe2-9eb0-ae11df29100e (D 01a2b1d5-5cac-70f3-a295-5b8fffab3526) — Заметки и PDF 24,25,291, ui/book-note, pdf, native, pdf-note-transaction
- [lookup](lookup.md) 01a2b1d5-6294-7480-9d78-a5e6d9a1ca28 (D 01a2b1d5-6358-70a1-b41a-96eea4e6cb0b) — Dictionary и Translator 21,22, dictionary-edit-button
- [vocab](vocab.md) 01a2b1d5-6d8d-7133-b47e-e7ba011f035d (D 01a2b1d5-6e5e-7e53-b79d-7d7d31cae4fa) — Vocabulary 2-vocab-passage,20,27, review/viewer/words-row и ui/page-preview, source-thumbnails
- [storage](storage.md) 01a2b1d5-787d-7042-aa61-ad4859346c8e (D 01a2b1d5-7935-72f3-9f3e-7bd15672611e) — Хранилища и синхронизация 26, vocabbuilder.patch, sqlite, queries, writes, sidecar-copy
- [assistant](assistant.md) 01a2b1d5-973d-7fc3-835d-2d1b7113b04b (D 01a2b1d5-982e-7e00-ba14-e620705d5ad5) — KOAssistant plugin, 23, ffi-subprocess
- [platform](platform.md) 01a2b1d5-a4f4-7841-b2a3-f6cd8883843e (D 01a2b1d5-a622-70a2-a8cf-fee47575e29e) — Платформа и библиотека 1,29,292, cover-screenshot, simpleui-clock
- [delivery](delivery.md) 01a2b1d5-b0ad-7431-a1a0-8d41adebf994 (D 01a2b1d5-b194-77b3-9673-806041e93868) — Сборка, KUAL, CI и регрессионная инфраструктура tools, workflows
## KH1-I · интеграция

Проект принят в fdb2e1a. 0573ab3 объединяет результаты лидеров с 8d22a5e. 76434cc добавляет проверку реестра. Один координатор ведёт индекс и PR. Ходы реализации:

- ui 01a2b1da-79df-7092-861d-3bf4e2b21761
- reading 01a2b1da-93b5-7683-a4a9-bec99c01ab31
- notes 01a2b1da-b3ca-72f3-b253-8b0c12a95b6d
- lookup 01a2b1da-bdd6-7503-a3fe-98d7b1f7b65c
- vocab 01a2b1da-6144-7cc3-af35-a3c4a961a371
- storage 01a2b1da-7243-7dc3-ad80-fc03d2f818e5
- assistant 01a2b1da-9aa8-7d51-a114-1666cabcf385
- platform 01a2b1da-a997-7f43-bcb0-9a1f98de795c
- delivery 01a2b1da-813d-7f82-9754-1d2c13f19856

KH1-R storage 01a2b1dd-e4e1-7100-ad01-89a2691c63f1. KH1-V notes 01a2b1e3-4fd2-7111-a6bc-edaf45b50568, delivery 01a2b1e4-8a5e-76d2-9973-9a7d900df3af. KH1-M delivery 01a2b1e6-70fc-7a20-8707-41709b8762ee.

## Приёмка

- ZIP 0573ab3, SHA-256 18a53c40c2a305edb44278f545ad37eb69235564e119c6532b7f419ef0334fac. Локально check.sh и по 12 сценариев compact, paperwhite12, paperwhite12-landscape с одним циклом меню, lifecycle 2. Сравнение capture с main на AppImage aarch64 v2025.10 после стабилизации часов — 55 кадров на профиль, 16 прямоугольников, 16 заголовков, 22 обновления. У обоих ZIP 16/16 проб PDF на QEMU ARM.
- 32335ff сохраняется для миграции и отрицательных контролей. На compact подтверждены PENCIL_HITBOX_BELOW_PROFILE_TARGET, WORD_WINDOW_LEFT_PARTIALLY_PATCHED и WORDS_BOUNDARY_TAP_SELECTED_CHECKBOX. Для запуска используется исходный Highlight старой ревизии и для двух проб однословной базы — сценарий c91add1. Паритет с 8d22a5e отдельно от этих измерений. Для новой базы закреплены дерево и хеш ZIP в каталоге.
- Сбой CI 51934226797 на ARM до запуска сценария воспроизведён без libgcc_s.so.1. Добавлен libgcc-s1-armhf-cross. Приёмка остаётся открытой до проверки свежего слияния в Actions и полного покрытия. 63 состояния из 74 с заявленными пробелами. Установка исключена до автоматической приёмки.

- KH1-C ui 01a2b1ec-6ddb-7611-b4ab-d2e53e48f729, storage 01a2b1ec-e4b5-7af2-bd98-a15a7232254e, lookup 01a2b1ec-92fc-7533-8b32-3eae6368a7e0, platform 01a2b1ec-ff31-7792-b322-413aaf511d72, reading 01a2b1ec-80ac-7583-832a-fcc3f42a67ca. KH1-P assistant 01a2b1eb-d7b6-7931-b29c-6509472fb364, vocab 01a2b1eb-89c0-7663-8de4-4ae9c3d1081e. Локально прошли 14 изолированных контрактов, отказ закрытия, повтор и поворот. Восстановлен порядок quote-background в проверке состава после CI 51935416983. Повторная приёмка ZIP открыта.

- 260f768, локальный ZIP 8bf5d95bd5a4a0ac8ec7c3eda0a2be1f9d3a4cac87d8a8682ef214c2b863fd7a. check.sh, состав distribution, 3 × 55 кадров capture, заголовки, геометрия, обновления, команды и Review совпали с 8d22a5e. CI 51936289038 прошёл package. В двух группах UI устарели ожидания по patch 26 и открытию карточки. KH1-F platform 01a2b1f6-5ae2-77f3-8b0e-dabe6c94fa7a, notes 01a2b1f6-686a-7020-8187-d3eb4e85aa06. Пройдены compact на архивных ZIP и 12 проверок геометрии Review на трёх профилях с часами на момент оценки. Повтор CI обязателен.

- 911ff41, ZIP 7636a435fcaf1125fad9204539775be205147783bc530294a061a53ec9aff4c1. Проверены сборка, состав, повтор инициализации, 165 кадров и 12 проверок геометрии. CI 51937904306 обнаружил пропуск ui/action-strip.lua в отдельной распаковке теста. Исправлен и проверен replay_bootstrap. KH1-G platform 01a2b200-d18e-76f2-8823-8e79cc3e2a00, reading 01a2b200-e755-7423-93d6-d227f8283f38, assistant 01a2b200-dbfb-78b3-99d7-ac7dee83a3e2. EPUB и PDF сравнивать с 8d22a5e. После проверок удалить локальные сборки. Обязателен зелёный CI до установки.


- [Независимое ревью](review.md) e70618e. Девять новых агентов без наследования контекста и три проверки стыков. 0144920, ZIP ee85681317042531cdba46d1a4dba618410e93c0e8f4cdbbf4e2abb22b61c689. Прошли локальная упаковка, отказ Show и повтор после COMMIT, 19 проверок отчётов, dictionary-saved на трёх профилях. По CI 51938798837 проверены оба свайпа с partial на обеих ориентациях обоих ZIP. Для Vocabulary Sync эталон 8d22a5e с обязательным источником и протоколом v2. На compact совпали пиксели, состояния и снимки данных. Установка закрыта до автоматической приёмки.

- [KH1-R2 · повторное ревью девяти модулей](review-2.md) на c3492db относительно 8d22a5e. Проверены двойной отказ PDF, будущая схема и устаревшие действия. На 2bc19c1 локально прошли check.sh и 21 проверка отчётов. Для итоговой ревизии сверить CI, описи и профили. Критерии выпуска остаются открытыми.

- [KH1 · итоговое ревью и автоматическая приёмка](final-review.md). Опубликованный KindleHF 2025.10-39, 8d22a5e, SHA-256 0cc8813bf1cfedea59f961af204fa57364d445858fb0faae8e7a1bafbca0a338. Все 137 результатов паритета используют релиз. 38 исторических контролей и самостоятельная проверка запуска дополняют матрицу до 176. В 11 группах 997, 996 и 1000 обязательных наблюдений по профилям. Отдельно проверяются 10 пар исходов исправлений на профиль. ZIP 53d78cf, SHA-256 6e0a463a04b19f19bd0e2f65bea420ed1a47f61623d845f0c7469e5fc0ee1c64, прошёл 16 проб ARM PDF и ранний и поздний отказ SimpleUI. Итоговый статус определяет повторная проверка полного архива в Actions на SHA соответствующего PR. Временные сборки удалять после завершения проверки.
