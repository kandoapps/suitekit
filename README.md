# SuiteKit

Общая библиотека для набора маленьких приложений для Mac ([Island](https://github.com/romankandeevy/island) и следующих). Каждое приложение живёт отдельно, а SuiteKit даёт им общее место для настроек и способ переговариваться.

## Что внутри

### SuitePaths: общая папка

Все приложения набора хранят данные в `~/Library/Application Support/RomanSuite/`, у каждого своя подпапка:

```swift
let folder = SuitePaths.directory(for: "island")   // .../RomanSuite/island, создаётся сама
```

### SuiteStore: настройки в JSON, которые меняются на лету

Это JSON-файл в папке приложения. Приложение читает его при старте и сразу замечает, если файл поменяли снаружи, например другое приложение или будущий хаб настроек.

```swift
let settings = SuiteStore(app: "island", name: "settings", default: IslandSettings())
settings.onChange = { new in ... }        // файл поменяли снаружи
settings.update { $0.hideDelay = 0.5 }    // поменять и сохранить
settings.value.hideDelay                  // прочитать
```

Если файла нет, он создаётся со значениями по умолчанию. Запись атомарная, так что другие приложения никогда не прочитают файл, записанный наполовину.

### SuiteBus: сообщения между приложениями

Короткие сигналы через системные распределённые уведомления: «открой остров», «на полке новый файл», «идёт диктовка». Большие данные по шине не передаются: их кладут в общую папку, а по шине отправляют только путь.

```swift
SuiteBus.post("island.open", ["tab": "shelf"])

let token = SuiteBus.observe("island.open") { payload in
    print(payload["tab"] ?? "")
}
```

Обработчик вызывается на главном потоке. Держи `token`, пока подписка нужна.

## Подключение

Приложения набора подключают SuiteKit по пути, поэтому репозиторий нужно скачать рядом с приложением, в папку `SuiteKit`:

```bash
git clone https://github.com/romankandeevy/suitekit.git SuiteKit
```

```swift
// Package.swift приложения
dependencies: [
    .package(path: "../SuiteKit"),
],
```

Требует macOS 14 и Swift 6. Хватает Command Line Tools.
