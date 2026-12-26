# Changelog

## [0.2.16] - 2026-12-26
- **Добавлена обфускация данных живой ИБ и скрытие паролей/секретов в BSL-коде на лету:**
  - **Обновлён `BSLHub` до `0.4.17`:** детерминированная обфускация строковых полей живой ИБ (`HMAC-SHA256`, `«str:xxxxxxxx»`), политика `BSL_DATA_PRIVACY_POLICY` (включая замок `enforced`), согласование `protocol_version: 2` с `BSLDataMCP 0.2.0+`, а также fail-closed фильтрация захардкоженных паролей/токенов/ключей в MCP-ответах анализатора кодом (`BSL_CODE_REDACT_MODE`, маркер `BSL_HUB_REDACTED_<kind>_DO_NOT_WRITE`) в локальном и серверном режимах.
  - **Обновлён `BSLSyncClient` до `0.2.12`:** управление обфускацией в диалоге базы 1С (с отображением замка `enforced` и предупреждения об обновлении `BSLDataMCP`), страховка от случайной записи `BSL_HUB_REDACTED_` в исходники и явные CLI-флаги `-data-privacy` / `-code-redact`.
  - **Обновлено расширение `BSLDataMCP.cfe` до `0.2.0`:** переговорный `protocol_version: 2` (обратная совместимость со старым `BSLHub`), типизация перечислений (в т.ч. системных и `ТИПЗНАЧЕНИЯ`) и метаданные безопасных якорей (`Код`, `Номер`, `ВерсияДанных`, `Артикул`, `Наименование` при `ДлинаКода = 0`, поддержка `ВЫБРАТЬ *`).
  - **Усилена сборка desktop-комплектов (`build-desktop.ps1` и CD):** обязательная проверка наличия `ibcmd-bsl.exe` (`0.5.2`) и сверка SHA-256 `bslunpack.exe` (`1.1.2`) и всех компонентов через `-VerifyExpectedSha`.
  - В `server/compose.yaml` и `server/.env.example` обновлены теги `bslls-sqlite:0.2.16`, `bsl-sync-hub:0.4.17` и добавлены переменные `BSL_DATA_PRIVACY_POLICY` и `BSL_CODE_REDACT_MODE`.

## [0.2.15] - 2026-12-21
- **Движок распаковки и сборки `.cf`/`.cfe` переименован в `ibcmd-bsl` (`0.5.2`, `tetraren/ibcmd-bsl`) и перенесён из `codec/engine/` в корень комплекта (`ibcmd-bsl.exe`):**
  - Включена архитектура `FormatResolver v2` + `.ibcmd-format.json`, 100% побайтный разбор и сборка боевых конфигураций и расширений (`8.3.10` / `8.3.27` / `8.5.1`), read-only инспекция `1Cv8.1CD` (`filedb inspect|verify`), оптимизации памяти `cf bootstrap` и выборочные исправления `upstream/master`.
- **Обновлён `BSLunpack` до `1.1.2`:** поиск `ibcmd-bsl.exe` в корне (с fallback на старые пути), делегирование выбора профиля формата и платформы движку через `FormatResolver v2` / `.ibcmd-format.json`, поддержка `--platform` при `unpack`.
- **Обновлён `BSLSyncClient` до `0.2.11`:** в диалоге сборки патча добавлен режим платформы «Автоматически» (по умолчанию) с делегированием выбора движку `ibcmd-bsl`.
- **Обновлён `BSLHub` до `0.4.16`:** выгруженные из памяти рабочие области (`evicted`) теперь включаются в `list_workspace_folders` без принудительного пробуждения.
- **Обновлён `BSLLSmod` до `0.2.32`:** поддержана инкрементальная дельта для изменений экспортных процедур/функций BSL, безопасных правок XML и информативные логи причин отката к полному пересчёту.
- **Добавлен короткий `README.md` в корень desktop-архивов** (`AllInOne` и `Thin`) с перечнем файлов комплекта и явным указанием точки входа (`BSLSyncClient.exe`).
- В `server/compose.yaml` и `server/.env.example` обновлены теги образов `bslls-sqlite:0.2.15` и `bsl-sync-hub:0.4.16`.

## [0.2.14] - 2026-12-14
- Добавлено подключение живых информационных баз 1С в режиме чтения (`BSLDataMCP.cfe` 0.1.0 + встроенный `lite-apache` 2.4.66 в оба desktop-комплекта AllInOne и Thin): инструменты `bsl_data_list`, `bsl_data_info`, `bsl_data_query`, локальная публикация из `ibases.v8i`, прямые HTTPS-публикации и WebSocket-ретранслятор.
- Обновлён `BSLHub` до `0.4.15`: добавлен Data MCP и исправлено подключение Streamable HTTP клиентов (включая Antigravity) — `GET /mcp` возвращает `405 Method Not Allowed` (`Allow: POST, DELETE`) вместо зависания на SSE.
- Обновлён `BSLSyncClient` до `0.2.10`: добавлено управление базами 1С и офлайн-инструкция `how-to-connect-db.html`, выполнены мелкие доработки интерфейса.
- В `server/compose.yaml` и `server/.env.example` обновлены теги образов `bslls-sqlite:0.2.14` и `bsl-sync-hub:0.4.15`.

## [0.2.13] - 2026-12-13
- Обновлён `BSLSyncClient` до `0.2.9`:
  - Исправлено зависание удаления серверных репозиториев на статусе «удаление из кэша сервера…» (убрана преждевременная отмена контекста `remCtx` до выполнения асинхронного UI-колбэка `walk.Synchronize` в `startRemoval`).
- В `server/compose.yaml` и `server/.env.example` обновлён тег образа `bslls-sqlite:0.2.13`.

## [0.2.12] - 2026-12-10
- Обновлён `BSLSyncClient` до `0.2.8`:
  - Реализован drag-n-drop на окно приложения (папки исходников, `.cf`/`.cfe`, файлы справки 1С `.hbk`; для уже добавленной папки предлагается полная проверка файлов).
  - Объединён диалог добавления `.cf`/`.cfe` с выбором формата (XML или проект 1C:EDT) и обновлено оформление выбора формата/подключения в диалогах (карточки-плитки с DPI-иконками).
  - Исправлено залипание статуса «выбранная папка была заменена» при удалении и возврате папки (автосброс при запуске и по кнопке «Проверить сейчас»).
- В `server/compose.yaml` и `server/.env.example` обновлён тег образа `bslls-sqlite:0.2.12`.

## [0.2.11] - 2026-12-08
- Обновлён анализатор `BSLLSmod` до `0.2.31`: исправлены 4 причины сбоев `bsl.type_info` на всех типах регистров (`РегистрСведений*`, `РегистрНакопления*`, `РегистрБухгалтерии*`, `РегистрРасчета*` и их английские алиасы, голые префиксы, типизированные измерения/ресурсы/реквизиты, живой `ReferenceDatabase` в `RecorderIndex`), проброс безопасных `Type is not found:` / `Global member is not found:`, а также поддержка репозитория справки платформы 1С (`.hbk`, `platformHelpPath`, capability `"platform-help"`, JVM-кэш `PlatformContexts` с обратной совместимостью через автопоиск установленной 1С).
- Обновлён `BSLHub` до `0.4.14`: добавлен тип репозитория справки платформы 1С (`platform_help` / `platform-help`, 6 корневых `.hbk`-файлов) с автоматической привязкой ко всем BSL-проектам владельца в серверном и локальном режимах через `fast-restore`.
- Обновлён `BSLSyncClient` до `0.2.7`: в меню «Добавить ▾» добавлен пункт «Добавить справку платформы 1С…» с фильтром `.hbk` и строгим сканированием только 6 корневых `sh*.hbk`.
- В `server/compose.yaml` и `server/.env.example` обновлены теги образов (`bslls-sqlite:0.2.11`, `bsl-sync-hub:0.4.14`) и увеличен `/tmp` tmpfs до `256m` под распаковку `.hbk`.

## [0.2.10] - 2026-12-07
- Обновлён движок распаковки `ibcmd-rs` до `0.4.6`: расширена поддержка заимствованных объектов в расширениях `.cfe` — все универсальные блоки модулей (`ManagerModule`, `ObjectModule`, `RecordSetModule`, `ValueManagerModule`, `CommandModule`, `Module`, `Predefined`, `Flowchart`, `Template`, `Help` и др.) сопоставлены с полным перечнем видов метаданных 1С, плюс добавлен обобщённый каталог из 289 свойств метамодели 1С (`metamodel_properties.rs`) для `meaning` и `guid_for`.
- Обновлён `BSLunpack` до `1.1.1`: исправлена сборка `ConfigDumpInfo.xml` для расширений `.cfe` с модулями вложенных дочерних объектов (например, `Catalog.*.Command.*.CommandModule`).

## [0.2.9] - 2026-12-07
- Обновлен движок распаковки `ibcmd-rs` до `0.4.5`: общее дозаполнение legacy-индексов (`object_refs`, `type_index`, `dcs_type_index`) из версионно-независимого `ModelExport::names()` для старых 8.3 `.cf` (СКД, схемы бизнес-процессов `Flowchart.xml`, формы и макеты независимо от старых `object_code` и обёрток дочерних элементов), а также поддержка `ObjectAutonumerationMode=AutoFree` (поле `19`), `DefaultRunMode=OrdinaryApplication` (поле `21`) и `<DefaultConstantsForm>` (секция `9fcd25a0-…`) в `Configuration.xml`.

## [0.2.8] - 2026-12-06
- Добавлен сквозной пайплайн подготовки патчей `.cf`/`.cfe` (кнопка `Патч.cf` / `Патч.cfe` -> dropdown `Патч готов ▾`, `diff.db`, DPI-масштабируемое дерево метаданных 1С с 3-state чекбоксами и иконками, `how-to-patch.html`).
- Обновлены компоненты в `manifest.json`: `BSLSyncClient 0.2.6`, `BSLHub 0.4.13` (исправлен `401 Unauthorized` на локальном `http://127.0.0.1:39500/mcp`), `BSLunpack 1.1.0` (`patch` + автоопределение `--platform`), `ibcmd-rs 0.4.4` (`cf bootstrap --partial` + `MergeSettings.xml`).
- В `build-desktop.ps1` и CI-release добавлено копирование `how-to-patch.html` в корень комплекта; в `server/compose.yaml` и `server/.env.example` обновлена версия `bsl-sync-hub:0.4.13`.

## [0.2.7] - 2026-12-05
- Обновлен движок распаковки `ibcmd-rs` до `0.4.3`: исправлена распаковка конфигураций с staged V68-корнем `Configuration.xml` (`80324`/`80327`) под XML 2.21, `<TitleFont>` в `<PictureField>`, висячими `0:<uuid>` ссылками `v8ui:Picture` в СКД (настройки и макеты областей) и доп. индексами `AdditionalIndexes.xml` с незаданной таблицей (`{0}` <-> `<Table/>`).
- В `manifest.json` добавлен компонент `engine` (`ibcmd-rs 0.4.3`), `build-desktop.ps1` фиксирует `codec/engine/ibcmd-rs.exe` в `versions.json` и проверяет SHA-256, а GitHub Actions `release.yml` скачивает конкретную версию `$m.engine.version`.

## [0.2.6] - 2026-12-05
- В `server/compose.yaml` добавлен комплектный сервис `casdoor` (`casbin/casdoor:v4.29.0`, SQLite, `service_healthy` для `hub`) — полноценный 3-контейнерный стек all-in-one из коробки.
- В `server/Dockerfile` встроен агент метрик памяти `/opt/bsl-budget.jar` (собирается из `server/BudgetAgent.java`), убрана зависимость на внешний хостовый JAR.
- Добавлены `server/init.sh` (однокомандная инициализация каталогов, прав, токена и `.env` на чистом Linux-сервере) и `server/.env.example`, обновлен `server/README.md`.
- Обновлена ссылка на `bsl-sync-hub:0.4.12` (корректная `hub_version` в `/bsl/sync`).

## [0.2.5] - 2026-12-04
- Артефакт анализатора переименован в `bslls-sqlite.jar`, обновлены `manifest.json`, скрипты сборки/тестов и серверные шаблоны.
- Добавлены лицензия GNU LGPL v3.0 (`LICENSE`), `AUTHORS.md`, `license/THIRD-PARTY-NOTICES.md` и автоматическое включение лицензий в ZIP-архивы.
- Подготовлена документация для GitHub (`README.md`, подробный `server/README.md`, скриншот клиента и SVG-схема серверной топологии).

## [0.2.4] - 2026-12-04
- Встроенная JVM переведена с полной JDK на минимальный `jlink`-образ Eclipse Semeru 25 Open Edition (OpenJ9, 21 модуль): архив All-in-One уменьшен с 374.9 МБ до ~220 МБ.
- `build-desktop.ps1` распаковывает `bootJar` (`-Djarmode=tools extract`) для нативного кэширования OpenJ9 Shared Classes Cache и быстрого старта.
- Серверные шаблоны (`server/compose.yaml`) обновлены под `bsl-semeru-jlink:25.0.5.0`.

## [0.2.3] - 2026-12-03
- Включены `BSLSyncClient 0.2.3`, `BSLHub 0.4.9`, `BSLLSmod 0.2.29` и новый `BSLunpack` (Go + `ibcmd-rs` без Python).

## [0.2.1] - 2026-12-03
- Первый релизный комплект `BSLSuite`: Windows All-in-One + Thin, сквозной `smoke-desktop.ps1`, серверный `compose.yaml`.
