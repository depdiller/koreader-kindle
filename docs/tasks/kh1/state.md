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
## Приёмка
Проверить реальное поведение с 8d22a5e, актуализировать каталог и список изменений установки. Затем сравнить сборки и UI для трёх профилей, проверить CI по конкретной ревизии и ZIP. Результат c91add1 отдельно от кандидата.
