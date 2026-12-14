# BSL Suite — инструменты 1С для ИИ-агентов

Codex, Claude Code и другие агенты через MCP находят код в вашей конфигурации, сверяются со справкой платформы и читают данные подключённых баз 1С. После правок вы выбираете, какие изменения перенести в Конфигуратор патчем `.cf` или `.cfe`. В EDT работаете прямо с проектом.

**[Скачать бесплатно для Windows x64](https://github.com/tetraren/1c-bsl-mcp-suite/releases/latest)** · [Быстрый старт](#быстрый-старт-desktop-all-in-one) · [Статья на Инфостарте](https://infostart.ru/1c/tools/2866398/)

![BSL Suite: код из EDT, CF и CFE, справка и данные баз 1С для ИИ-агентов через MCP. Выбранные правки — в патч для Конфигуратора.](docs/images/bsl-suite.svg)

Для работы с кодом достаточно исходников или файла конфигурации. Подключение базы для чтения данных доступно в сборках **с 0.2.14** и требует расширения `BSLDataMCP.cfe`.

[![Windows x64](https://img.shields.io/badge/Desktop-Windows%20x64-0078d4)](#быстрый-старт-desktop-all-in-one)
[![Linux Docker](https://img.shields.io/badge/Server-Docker%20%2F%20Kubernetes-2496ed)](server/README.md)
[![Runtime](https://img.shields.io/badge/JVM-Semeru%2025%20OpenJ9%20jlink-059669)](#состав-комплекта)
[![License](https://img.shields.io/badge/License-LGPL--3.0%20%2F%20GPLv2%2BCPE-slate)](#лицензии-и-благодарности)

---

## Ключевые особенности

- **Код и метаданные.** 12 MCP-инструментов для навигации и анализа BSL: поиск определений и ссылок, иерархия вызовов, вывод типов, чтение методов, метаданные и диагностика BSL Language Server.
- **Справка платформы.** Добавьте файлы `.hbk` вашей версии 1С, чтобы агент мог уточнять сигнатуры методов, свойства типов и рекомендуемые замены устаревших функций.
- **Данные 1С.** Агент выполняет запросы только на чтение с правами пользователя информационной базы. Расширение поддерживает локальную публикацию через встроенный `lite-apache` и подключение к существующей публикации по HTTPS.
- **Патчи для Конфигуратора (экспериментально).** Для XML-выгрузок клиент собирает выбранные объекты или отдельные модули в `.cf` / `.cfe` и создаёт `*.merge.xml`. При сравнении и объединении загрузите оба файла: настройки позволяют перенести, например, только модуль формы без изменений её разметки. Удаление объектов не поддерживается.
- **Автообновление индекса.** Клиент отслеживает правки файлов без настройки агента и при повторном импорте `.cf` / `.cfe` обновляет только изменившиеся файлы. На полной 1С:ERP (~25 800 модулей) восстановление готового индекса из SQLite-кэша занимало **0,6–1 с**.
- **Локальный и серверный режимы.** Desktop All-in-One включает анализатор и Java. Для команды можно вынести индексацию на [сервер с OAuth](server/README.md).

![BSL Sync Client - локальный и серверный MCP](docs/images/desktop-client.png)

---

## Быстрый старт (Desktop All-in-One)

1. Скачайте `BSL-Desktop-AllInOne-<version>-windows-x64.zip` из [Releases](https://github.com/tetraren/1c-bsl-mcp-suite/releases/latest) и распакуйте в любую папку. Права администратора не нужны.
2. Запустите `BSLSyncClient.exe` и перетащите в окно папку EDT/XML или файл `.cf` / `.cfe`. Для сборки патчей при импорте выберите XML. Справку платформы `.hbk` тоже можно добавить перетаскиванием.
3. Нажмите **«Копировать URL»** и добавьте адрес MCP (`http://127.0.0.1:39500/mcp`) в настройки агента. Для правок откройте агенту рабочую папку с исходниками.
4. После индексации задайте вопрос по конфигурации, например: «Где вызывается `ЗаполнитьРеквизитыПоВидуНоменклатуры` и что нужно проверить после её изменения?»

### Подключение к ИИ-агентам

**Codex CLI (`~/.codex/config.toml`):**
```toml
[mcp_servers.bsl]
url = "http://127.0.0.1:39500/mcp"
```

**Claude Code:**
```bash
claude mcp add --transport http bsl http://127.0.0.1:39500/mcp
```

**Cursor (`.cursor/mcp.json`) / Antigravity (`mcp_config.json`):**
```json
{
  "mcpServers": {
    "bsl": {
      "serverUrl": "http://127.0.0.1:39500/mcp"
    }
  }
}
```
*(В зависимости от версии клиента ключ поля URL может называться `"url"` или `"serverUrl"`.)*

### Требования (Desktop)
- Windows 10/11 x64.
- Для анализатора достаточно **3–3,5 ГБ оперативной памяти** даже на полной 1С:ERP (~25 800 модулей). Лимит кучи JVM и число потоков клиент подбирает автоматически.

---

## Нужен командный сервер (Docker / Kubernetes + OAuth)?

В серверном режиме BSL Sync Client отправляет изменения файлов на сервер, где хранится индекс кода. Агенты, в том числе облачные, подключаются к BSLHub по HTTPS с OAuth 2.0. Проекты пользователей изолированы друг от друга.

Для каждой базы 1С можно выбрать, как агент будет читать данные:

- **«Напрямую с сервера»** — BSLHub сам обращается по HTTPS к веб-публикации 1С. После настройки **рабочий ПК можно выключить**: база останется доступна облачному агенту.
- **«Через этот ПК (релей)»** — если база видна только с рабочего ПК, запущенный BSL Sync Client передаёт запросы и возвращает результаты. Публиковать базу в интернете не нужно.

![BSLHub подключается к веб-публикации 1С напрямую по HTTPS, а к локальной базе — через запущенный BSL Sync Client](docs/images/server-topology.svg)

Подробная инструкция по развертыванию, Docker Compose, Kubernetes (`emptyDir` vs `PVC`), настройке OAuth/Casdoor и расчету памяти: **[server/README.md](server/README.md)**.

Для серверного режима достаточно `BSL-Client-Thin-<version>-windows-x64.zip`. В комплект входят расширение `BSLDataMCP.cfe` и `lite-apache` для локальной публикации. Java и локальный анализатор не требуются.

---

## Состав комплекта и экосистема

Точные версии, ветки и контрольные суммы SHA-256 всех компонентов зафиксированы в [manifest.json](manifest.json).

| Компонент | Роль | Репозиторий |
|---|---|---|
| **1c-bsl-mcp-suite** | Сборка Desktop All-in-One / Thin и серверный Docker-стек | этот репозиторий |
| **bsl-language-server-sqlite** | Форк BSL Language Server с SQLite-кэшем, WAL-дельтами и MCP (`bslls-sqlite.jar`) | [bsl-language-server-sqlite](https://github.com/tetraren/bsl-language-server-sqlite) |
| **bsl-hub** | Go-шлюз: OAuth 2.0, Sync API, бюджет памяти, управление анализатором | [bsl-hub](https://github.com/tetraren/bsl-hub) |
| **bsl-sync-client** | Windows GUI-клиент: мониторинг ФС, локальный MCP и синхронизация с сервером | [bsl-sync-client](https://github.com/tetraren/bsl-sync-client) |
| **bsl-unpack** | Распаковщик и кэширующий инкрементальный импортер `.cf` / `.cfe` | [bsl-unpack](https://github.com/tetraren/bsl-unpack) |
| **ibcmd-rs** | Форк Rust-декодера контейнеров 1С (потоковый режим и старые форматы CF) | [ibcmd-rs](https://github.com/tetraren/ibcmd-rs) |

---

## Как собрать самому

Из корня рабочего пространства, где рядом расположены репозитории компонентов:

```powershell
# Собрать оба Windows-архива (AllInOne и Thin) с проверкой SHA-256 по manifest.json
.\BSLSuite\scripts\build-desktop.ps1 -Profile All -VerifyExpectedSha

# Пересобрать клиент/хаб перед упаковкой
.\BSLSuite\scripts\build-desktop.ps1 -Profile All -Build Client,Hub -VerifyExpectedSha

# Прогнать сквозной smoke-тест собранного AllInOne-архива
.\BSLSuite\scripts\smoke-desktop.ps1 -ZipPath .\BSLSuite\dist\BSL-Desktop-AllInOne-0.2.5-windows-x64.zip
```

Основные ключи `scripts/build-desktop.ps1`:
- `-Profile AllInOne | Thin | All` - какой комплект собирать.
- `-Build None | Client | Hub | LS | Unpack | All` - какие компоненты пересобрать перед упаковкой.
- `-VerifyExpectedSha` - строгая сверка SHA-256 артефактов с `manifest.json`.
- `-JdkSource <dir>` - путь к `jlink`-образу Java 25 (по умолчанию берется из `manifest.json`).
- `-SkipZip` / `-KeepStage` - оставить распакованный stage-каталог для отладки.

---

## Лицензии и благодарности

Проект построен на открытых решениях сообщества 1С и JVM. Огромная благодарность авторам и мейнтейнерам:
- **[1c-syntax/bsl-language-server](https://github.com/1c-syntax/bsl-language-server)** (GNU LGPL v3.0) - фундамент парсера, диагностики и LSP/MCP для BSL.
- **[Untru/ibcmd-rs](https://github.com/Untru/ibcmd-rs)** (MIT) - быстрая Rust-реализация чтения контейнеров и форматов 1С.
- **Saby / v8unpack** - исследования бинарного формата контейнеров `.cf` / `.cfe`.
- **Eclipse Semeru / OpenJ9** (GPLv2+CPE / EPL-2.0 с Secondary License GPLv2+CPE) - экономичная открытая JVM.
- **Casdoor** (Apache-2.0) - готовый OAuth 2.0 / OIDC провайдер для серверного режима.

Тексты лицензий и уведомления по сторонним компонентам находятся в каталоге `license/`.
