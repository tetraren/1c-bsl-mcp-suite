# Changelog

## [0.2.5] - 2026-12-04
- Артефакт анализатора переименован в `bslls-sqlite.jar`, обновлены `manifest.json`, скрипты сборки/тестов и серверные шаблоны.
- Добавлены лицензия GNU LGPL v3.0 (`LICENSE`), `AUTHORS.md`, `license/THIRD-PARTY-NOTICES.md` и автоматическое включение лицензий в ZIP-архивы.
- Подготовлена документация для GitHub (`README.md`, подробный `server/README.md`, скриншот клиента и SVG-схема серверной топологии).

## [0.2.4] - 2026-12-04
- Встроенная JVM переведена с полной JDK на минимальный `jlink`-образ Eclipse Semeru 25 Open Edition (OpenJ9, 21 модуль): архив All-in-One уменьшен с 374.9 МБ до ~220 МБ.
- `build-desktop.ps1` распаковывает `bootJar` (`-Djarmode=tools extract`) для нативного кэширования OpenJ9 Shared Classes Cache и быстрого старта.
- Серверные шаблоны (`server/compose.yaml`, `server/REQUIREMENTS.md`) обновлены под `bsl-semeru-jlink:25.0.5.0`.

## [0.2.3] - 2026-12-03
- Включены `BSLSyncClient 0.2.3`, `BSLHub 0.4.9`, `BSLLSmod 0.2.29` и новый `BSLunpack` (Go + `ibcmd-rs` без Python).

## [0.2.1] - 2026-12-03
- Первый релизный комплект `BSLSuite`: Windows All-in-One + Thin, сквозной `smoke-desktop.ps1`, серверный `compose.yaml`.
