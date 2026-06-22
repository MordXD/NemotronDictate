# NemotronDictate

Меню-бар приложение для macOS, которое заменяет системную диктовку Apple на локальную модель **Nemotron 3.5 ASR** в CoreML-версии.

- Горячая клавиша **F5** — начать/остановить запись.
- Текст вставляется в активное текстовое поле, как будто вы напечатали его с клавиатуры.
- Модель **не держится в RAM постоянно** — загружается только по нажатию F5 и выгружается после транскрипции (если не включён **Keep warm**).
- Встроенный бенчмарк модели: время инициализации, inference time, RTF, пиковый расход RAM.

## Требования

- macOS 15+ (Sequoia)
- Apple Silicon (M1/M2/M3/M4/M5)
- Xcode 16+ / Swift 6+
- ~650 MB на диске под модель
- Разрешения: Микрофон, Accessibility (для глобального hotkey и вставки текста)

## Сборка

```bash
cd ~/Projects/NemotronDictate
make app
```

Результат: `NemotronDictate.app` в текущей папке.

## Первый запуск

1. Откройте `NemotronDictate.app`.
2. В строке меню появится иконка микрофона.
3. Нажмите **F5** — появится запрос на доступ к микрофону.
4. Приложение скачает модель (~612 MB) при первом использовании. Чтобы скачать заранее:

```bash
python3 Scripts/download-model.py
```

5. Потребуется разрешение **Accessibility** для глобального hotkey и вставки текста.
   - Системные настройки → Конфиденциальность и безопасность → Accessibility → добавить `NemotronDictate.app`.

## Использование

- **F5** — начать запись.
- **F5** ещё раз — остановить запись и вставить текст.
- Через меню в строке меню можно:
  - выбрать язык (Russian / English / Auto);
  - включить **Keep warm** (держать модель загруженной);
  - посмотреть последний бенчмарк и открыть папку с логами.

## Бенчмарк

```bash
swift run NemotronDictateBenchmark
```

Измеряет:
- `Cold model load` — время загрузки модели с диска (с учётом компиляции CoreML).
- `Warm model load` — время повторной загрузки после выгрузки (файлы уже в кэше).
- `Inference` — время распознавания и RTF (real-time factor).
- `Peak RAM` — пиковое потребление памяти.

Пример результата на MacBook (Apple Silicon):

```
Cold model load:   6310 ms
Warm model load:   4172 ms
Inference:         511 ms (RTF 0.102, ~9.8× faster than real-time)
Peak RAM:          783 MB
```

## CLI

Помимо GUI-приложения, в проекте есть консольный инструмент `nemotron` для транскрипции аудиофайлов.

### Установка

```bash
make install-cli
```

По умолчанию бинарь копируется в `~/.local/bin/nemotron`. После установки команда доступна из любой директории:

```bash
nemotron --help
```

### Использование

```bash
# Транскрибировать один файл
nemotron recording.m4a

# Сохранить результат в файл
nemotron ./interview.wav -o result.txt

# Указать язык
nemotron -l en-US ./call.wav

# Вывести JSON (удобно для пайплайнов)
nemotron ./call.wav --format json | jq '.text'

# Пакетная обработка с keep-warm (модель не выгружается между файлами)
nemotron --keep-warm chunk1.wav chunk2.wav chunk3.wav --output-dir ./out
```

### Доступные флаги

| Флаг | Описание |
|------|----------|
| `-l`, `--language` | Язык (default: `ru-RU`) |
| `-o`, `--output` | Записать результат в файл (только для одного входного файла) |
| `--output-dir` | Записать результаты в директорию (для пакетной обработки) |
| `-f`, `--format` | Формат вывода: `txt` или `json` (default: `txt`) |
| `--keep-warm` | Держать модель загруженной между файлами |
| `-v`, `--verbose` | Подробный вывод: время загрузки, декодирования, inference, RTF |
| `-h`, `--help` | Справка |

### Удаление

```bash
make uninstall-cli
```

## Логи бенчмарка

Сохраняются в:

```
~/Library/Application Support/NemotronDictate/benchmarks.jsonl
```

## Структура проекта

- `Sources/NemotronDictate/` — основное приложение.
- `Sources/NemotronDictateBenchmark/` — CLI-бенчмарк.
- `Sources/NemotronDictateCLI/` — CLI для транскрипции файлов.
- `Resources/` — `Info.plist` и entitlements.
- `Scripts/download-model.py` — ручное скачивание модели с прогрессом и докачкой.

## Примечания

- Если F5 занят другим приложением, измените hotkey в коде (`AppState.swift`, `keyCode: 96`) или сообщите — добавлю настройку в UI.
- Keep warm держит модель загруженной бесконечно, пока включён тоггл. Для вашего сценария (редкое использование) рекомендуется оставить выключенным: warm load ~4 с приемлемее, чем постоянные ~780 MB в RAM.
