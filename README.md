# 1c-bsl-mcp-suite (BSL Suite)

Готовый комплект "поставил и работает" для подключения контекста конфигураций 1С:Предприятие (BSL, EDT, XML, CF, CFE) к ИИ-агентам через MCP (Model Context Protocol).

[![Windows x64](https://img.shields.io/badge/Desktop-Windows%20x64-0078d4)](#быстрый-старт-desktop-all-in-one)
[![Linux Docker](https://img.shields.io/badge/Server-Docker%20%2F%20Kubernetes-2496ed)](server/README.md)
[![Runtime](https://img.shields.io/badge/JVM-Semeru%2025%20OpenJ9%20jlink-059669)](#состав-комплекта)
[![License](https://img.shields.io/badge/License-LGPL--3.0%20%2F%20GPLv2%2BCPE-slate)](#лицензии-и-благодарности)

[![Инфостарт](https://infostart.ru/bitrix/templates/sandbox_empty/assets/tpl/abo/img/logo.svg)](https://infostart.ru/public/2866398/)

---

## Ключевые особенности

- **Простой старт и drag-n-drop** - скачиваете архив, перетаскиваете в окно приложения папку XML/EDT, файл `.cf`/`.cfe` или справку платформы 1С (`.hbk`) - готово.
- **Все форматы 1С из коробки** - проекты EDT, выгрузки Конфигуратора в XML, а также прямой импорт `.cf` и `.cfe` (`ibcmd-rs` в комплекте)
- **Инкрементальное обновление** из `.cf` и `.cfe` (не распаковывает всё, обновляет только то что изменилось).
- **Без настройки хуков и событий агента** - фоновый монитор сам подписан на файловую систему и обновляет индекс за 0.2-1 с при правках файлов. Достаточно один раз прописать URL MCP-сервера в агенте.
- **Мгновенный старт больших конфигураций** - есть SQLite-кэш, восстанавливают полную 1С:ERP (~25 800 модулей) за **0.6-1.0 с** без повторного разбора.
- **12 MCP-инструментов для кода 1С** - поиск символов, переходы к определениям, поиск ссылок, иерархия вызовов, вывод типов, текст методов и метаданные конфигурации, статический анализатор (BSL LS в комплекте)
- **Клиент-серверный режим** - см. ниже

![BSL Sync Client - локальный и серверный MCP](docs/images/desktop-client.png)

---

## Быстрый старт (Desktop All-in-One)

1. Скачайте архив `BSL-Desktop-AllInOne-<version>-windows-x64.zip` из раздела **Releases** и распакуйте в любую папку (работает без прав администратора, поддерживает пробелы и кириллицу в путях).
2. Запустите `BSLSyncClient.exe`, нажмите **"Добавить"** и выберите папку выгрузки (EDT/XML) или файл `.cf` / `.cfe`.
3. Нажмите **"Копировать URL"** (`http://127.0.0.1:39500/mcp`) и добавьте его в вашего ИИ-агента.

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
- RAM: от 4 ГБ для небольших конфигураций; от 8-16 ГБ для одновременной работы с полной 1С:ERP (~25 800 модулей). Лимит кучи и число потоков подбираются автоматически.

---

## Нужен командный сервер (Docker / Kubernetes + OAuth)?

Для общей работы команды, удаленного доступа по HTTPS (в том числе из облачных агентов и ChatGPT) и централизованного хранения индексов предусмотрен серверный режим с OAuth 2.0 (комплектный Casdoor или внешний корпоративный IdP), изоляцией проектов по пользователям и контролем памяти.

![Топология серверного режима 1c-bsl-mcp-suite](docs/images/server-topology.svg)

Подробная инструкция по развертыванию, Docker Compose, Kubernetes (`emptyDir` vs `PVC`), настройке OAuth/Casdoor и расчету памяти: **[server/README.md](server/README.md)**.

Для подключения к серверному режиму используется облегченный клиент `BSL-Client-Thin-<version>-windows-x64.zip` (~34 МБ, без встроенной Java и локального анализатора).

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
