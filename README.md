# FlowReader

Минималистичная читалка EPUB и FB2 для iPhone. Идея взята у Moon+ Reader для Android.

- iOS 17+, Swift 5.9, SwiftUI и UIKit, SwiftData, WKWebView
- Сторонних библиотек нет, из системных подключена `libz`

## Запуск

1. Открыть `FlowReader.xcodeproj` в Xcode 16 или новее.
2. Выбрать симулятор iPhone или свой телефон и нажать Run.

Проект Xcode описан в `project.yml`. После добавления или удаления файлов его нужно пересобрать командой `xcodegen generate`.

## Документация

| Файл | Что внутри |
|---|---|
| [docs/architecture.md](docs/architecture.md) | Как устроен код и известные ограничения |
| [docs/testing.md](docs/testing.md) | Автотесты: как запускать и что они проверяют |
| [PRD-FlowReader-2026-06-28.md](PRD-FlowReader-2026-06-28.md) | Исходные требования к продукту |
| [PRD-Design-FlowReader-2026-07-03.md](PRD-Design-FlowReader-2026-07-03.md) | Дизайн v2, действующая версия |
| [tasks-design.json](tasks-design.json) | Задачи по дизайну v2 |
| [design-tasks.json](design-tasks.json) | Задачи по первой версии дизайна, для истории |

Основной список задач `tasks.json` и журнал `progress.md` хранятся только локально и не попадают в git.
