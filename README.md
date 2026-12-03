# BSLSuite — сборка и упаковка комплектов BSL MCP

Репозиторий-оркестратор для воспроизводимой сборки Windows-комплектов и серверной конфигурации из четырёх базовых репозиториев:

- `BSLSyncClient` — Windows GUI-клиент (`BSLSyncClient.exe`)
- `BSLHub` — локальный и серверный MCP/Sync шлюз (`bsl-sync-hub.exe` / Docker)
- `BSLLSmod` — анализатор 1С/BSL с SQLite-индексом (`bsllsmod.jar`)
- `BSLunpack` — распаковщик/сборщик CF/CFE (`bslunpack.exe` + `codec/`)

## Профили сборки Windows

| Профиль | Состав | Назначение |
| --- | --- | --- |
| **`AllInOne`** | `BSLSyncClient.exe` + `bsl-sync-hub.exe` + `bsllsmod.jar` + `java/` (JDK 25) + `bslunpack.exe` + `codec/` + `versions.json` | Полностью автономный локальный MCP (`inplace`) + опциональный серверный режим |
| **`Thin`** | `BSLSyncClient.exe` (+ `bslunpack.exe` и `codec/` по умолчанию) + `versions.json` | Лёгкий клиент только для работы с удалённым сервером BSL Hub |

## Команды

### 1. Быстрая переупаковка из готовых артефактов (без пересборки исходников)

```powershell
.\scripts\build-desktop.ps1 -Profile All
```

### 2. Выборочная пересборка одного или нескольких компонентов + упаковка

Например, после правки только `BSLSyncClient`:

```powershell
.\scripts\build-desktop.ps1 -Profile All -Build Client
```

После правки клиента и Hub:

```powershell
.\scripts\build-desktop.ps1 -Profile All -Build Client,Hub
```

Полная пересборка всех четырёх компонентов с нуля:

```powershell
.\scripts\build-desktop.ps1 -Profile All -Build All
```

Строгая проверка контрольных сумм по `manifest.json` (для релизного CI/CD):

```powershell
.\scripts\build-desktop.ps1 -Profile All -VerifyExpectedSha -OutputDirectory ..\dist
```

### 3. Сквозная проверка All-in-One (`smoke-desktop.ps1`)

Распаковывает собранный ZIP в путь с пробелами и кириллицей, проверяет SHA-256 всех файлов по `versions.json`, запускает комплектные `java` + `bsllsmod.jar` + `bsl-sync-hub.exe`, регистрирует проект, проверяет телеметрию индексации, MCP `list_workspace_folders`, `document_symbols` (включая регистр буквы диска), дельта-обновление после правки файла и чистое отключение:

```powershell
.\scripts\smoke-desktop.ps1 -ZipPath .\dist\BSL-Desktop-AllInOne-0.2.0-try2.27-windows-x64.zip -SampleProject ..\examples\TestBSL
```

## Серверная конфигурация

Эталонный `compose.yaml` для Linux Docker находится в [`server/compose.yaml`](server/compose.yaml). Подробные системные требования и формулы памяти/CPU — в [`../REQUIREMENTS.md`](../REQUIREMENTS.md).
