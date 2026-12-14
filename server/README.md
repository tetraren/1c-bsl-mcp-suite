# Серверный режим 1c-bsl-mcp-suite (Docker / Kubernetes)

BSL Suite можно развернуть для себя в облаке или для отдела разработки в инфраструктуре компании. Сервер индексирует код и отвечает на запросы агентов, даже когда рабочий ПК выключен. У каждого пользователя своя рабочая область.

Для локальной работы на Windows есть [Desktop All-in-One](../README.md#быстрый-старт-desktop-all-in-one).

---

## 1. Архитектура и топология

![Синхронизация файлов и два маршрута к базам 1С: напрямую с BSLHub по HTTPS и через BSL Sync Client в режиме relay](../docs/images/server-topology.svg)

**Напрямую с сервера (direct).** Если веб-публикация 1С с расширением `BSLDataMCP.cfe` доступна по HTTPS с BSLHub, выберите «Напрямую с сервера». Для личных подключений администратор предварительно настраивает `BSL_DATA_KEY_FILE`: BSLHub шифрует сохранённые пароли 1С этим ключом. После настройки BSLHub обращается к публикации самостоятельно: агент может читать данные даже при выключенном рабочем ПК.

**Доступ к локальной базе через клиент (relay).** Для базы, доступной с рабочего ПК, BSL Sync Client открывает исходящее WSS-соединение с BSLHub. По этому каналу Hub передаёт запросы на чтение, а клиент возвращает результаты из `BSLDataMCP.cfe`. Входящие подключения к рабочему ПК из интернета не нужны. В этом режиме для запросов к базе клиент должен оставаться на связи.

[Клиент-серверная архитектура и доступ к базам 1С](../docs/images/server-architecture.svg) · [Инфраструктура: контейнеры, порты и хранилища](../docs/images/server-infrastructure.svg)

Серверный стек состоит из трех основных слоев:

1. **Вход и TLS (Nginx или Caddy)** - принимает внешний HTTPS-трафик на порту 443 и маршрутизирует:
   - `/bsl/mcp` -> `BSLHub` (Streamable HTTP MCP для ИИ-агентов);
   - `/bsl/sync` -> `BSLHub` (дельта-синхронизация файлов; `/bsl/sync/v1/data-relay` — WebSocket для запросов к базам через клиент);
   - `/bsl/auth` -> OAuth 2.0 / OIDC провайдер (комплектный Casdoor или внешний IdP).
2. **Шлюз и планировщик `BSLHub` (Go)** - проверяет JWT-токены (JWKS), изолирует права по `owner` UUID, принимает инкрементальные пакеты синхронизации, ведет очередь публикаций и управляет бюджетом памяти анализатора.
3. **Анализатор `bslls-sqlite` (Java 25 / Eclipse Semeru OpenJ9 `jlink`)** - работает во внутренней изолированной Docker-сети (`internal: true`, без доступа наружу), обслуживает 12 MCP-инструментов, хранит индекс в SQLite и отдает метрики памяти через `-javaagent:/opt/bsl-budget.jar`.

---

## 2. Многопользовательский режим и требования к памяти

### Разграничение доступа к проектам и базам 1С

- **Проекты.** BSLHub определяет владельца по идентификатору пользователя из OIDC. У каждого владельца своя рабочая область `/workspaces/<owner-uuid>/<project>` и лимит в 32 проекта. Этот лимит относится к проектам с исходниками, а не к подключениям к базам.
- **Личные подключения.** Базы, добавленные пользователем через клиент в режиме direct или relay, доступны через MCP только этому владельцу.
- **Общие подключения.** Источники, заданные администратором в `BSL_DATA_SOURCES_FILE`, доступны всем пользователям данного BSLHub под учётной записью 1С из настройки источника. Отдельного списка доступа (ACL) по сотрудникам или группам для такого источника нет.
- **Доступ к данным.** В каждой базе роли и ограничения на уровне записей (RLS) применяются к учётной записи 1С, указанной в подключении. Если сотрудники должны видеть разные данные одной базы, используйте личные подключения с разными учётными записями 1С. Расширение `BSLDataMCP.cfe` работает без привилегированного режима и разрешает только чтение.

### Общая память анализатора

- На один экземпляр `BSLHub` работает **один общий контейнер `bsl`** (`bslls-sqlite`).
- Подключение базы для чтения данных не запускает отдельный анализатор и не создаёт индекс её записей. Запросы к данным выполняет 1С.
- Все активные проекты делят общий бюджет памяти контейнера `bsl`. При нехватке памяти `BSLHub` автоматически вытесняет простаивающие проекты (сначала свои, затем чужие по LRU), а при новом запросе прозрачно поднимает их из SQLite-кэша через `fast-restore` за **~0.5-1.0 с** (`documents_read=0`).

### Реальные замеры памяти (1С:ERP, 25 789 модулей, `bsl-semeru-jlink:25.0.5.0`)

Замеры на Linux x64 (`mem_limit=3.5 GiB`, `swap=0`, `ActiveProcessorCount=2`, `-Xmx2400m`):

| Сценарий | Время | Потребление памяти | Примечание |
|---|---:|---|---|
| Холодная индексация ERP (25 789 мод.) | ~4 мин 07 с | `heapUsed` ~885 MiB, `heapCommitted` ~1.48 GiB | `oomKills=0`, SQLite ~2.37 ГБ |
| Горячее восстановление (`fast-restore`) | **0.53-0.77 с** | `cgroup_peak` 352-425 MiB | `documents_read=0` |
| Простой с двумя загруженными ERP | - | `current` **423 MiB** (`heapUsed` 207 MiB) | `headroom` 3.09 GiB, работает `IdleTuning` |
| Инкрементальная дельта (1 файл) | **0.4-1.0 с** | без заметного роста пика | in-place ACID WAL без копирования БД |

### Рекомендации по ресурсам

Для анализатора достаточно **3–3,5 ГБ оперативной памяти** даже на крупных конфигурациях вроде 1С:ERP. В Compose для контейнера `bsl` задан лимит `3.5 GiB` без swap, из них до `2400m` отведено под кучу JVM. Это общий бюджет анализатора для всех пользователей.

Для одной-двух активных ERP ориентир — `ActiveProcessorCount=2` и от 20 ГБ на SSD/NVMe под исходники и кэш. При параллельной работе с несколькими проектами оценивайте нагрузку по фактическому потреблению памяти и частоте вытеснения проектов.

*(В планах развития: разделение холодной индексации с отдельной квотой/очередью и горячей песочницы чтения, чтобы массовые переиндексации не вытесняли активные рабочие проекты.)*

---

## 3. Docker-образы (`ghcr.io` и офлайн-архивы)

Основной способ получения образов - GitHub Container Registry (`ghcr.io`), без лимитов Docker Hub:
- Анализатор (Semeru 25 OpenJ9 `jlink` + распакованный `bslls-sqlite.jar` + `bsl-budget.jar`): `ghcr.io/tetraren/bslls-sqlite:0.2.6` (или `:latest`)
- Шлюз `BSLHub` (статический Go-бинарник, ~15 МБ): `ghcr.io/tetraren/bsl-sync-hub:0.4.12` (или `:latest`)

```bash
docker pull ghcr.io/tetraren/bslls-sqlite:0.2.6
docker pull ghcr.io/tetraren/bsl-sync-hub:0.4.12
```

### Офлайн-развертывание (архивы из GitHub Releases)
Для закрытых контуров без доступа к `ghcr.io` в каждом релизе `1c-bsl-mcp-suite` и `BSLHub` приложены готовые `.docker.tar.gz` архивы:

```bash
docker load -i bslls-sqlite-0.2.30-linux-amd64.docker.tar.gz
docker load -i bsl-sync-hub-0.4.12-linux-amd64.docker.tar.gz
```

### Сборка образа вручную (`server/Dockerfile`)
Вместо полного образа JDK (~616 МБ на диске / 162 МБ сжатый) используется минимальный multi-stage образ [Dockerfile](Dockerfile) на базе **IBM Semeru Runtime Open Edition 25 (Eclipse OpenJ9)** (21 модуль `jlink`, GPLv2+CPE / EPL-2.0) и `debian:trixie-slim` (~90 МБ сжатый) с предварительно распакованным `bslls-sqlite.jar` и встроенным агентом метрик `/opt/bsl-budget.jar` (собирается из [BudgetAgent.java](BudgetAgent.java)):

```bash
# Положите bslls-sqlite.jar рядом с server/Dockerfile и соберите образ
docker build -t ghcr.io/tetraren/bslls-sqlite:0.2.6 -f server/Dockerfile server
```

---

## 4. Варианты развертывания в Docker Compose

Базовый шаблон all-in-one (3 контейнера: `casdoor`, `hub`, `bsl`) находится в [compose.yaml](compose.yaml), скрипт первичной инициализации - в [init.sh](init.sh), шаблон переменных окружения - в [.env.example](.env.example).

### Быстрый старт на чистом Linux-сервере

Контейнеры `bsl` и `hub` работают от непривилегированного пользователя `65532:65532` с `read_only: true` и `cap_drop: [ALL]`, `casdoor` - от UID `1000`. Скрипт [init.sh](init.sh) автоматически создаёт каталоги, выставляет права, генерирует `control-token`, стартовый `directory.json` и `.env` (агент `bsl-budget.jar` уже встроен в образ `bslls-sqlite`):

```bash
cd server
sudo ./init.sh https://bsl.example.com
docker compose up -d
```

Все три контейнера (`casdoor`, `bsl`, `hub`) сразу запустятся и будут готовы к настройке OAuth.

### Вариант A: Комплектный Casdoor (OAuth 2.0 из коробки, 3 контейнера)

`casdoor` (`casbin/casdoor:v4.29.0`, SQLite-бэкенд в `/opt/bsl/casdoor/data`) уже включен в [compose.yaml](compose.yaml) и слушает `127.0.0.1:18551` (внутри Docker-сети `auth` доступен как `http://casdoor:8000`):

1. После `sudo ./init.sh https://bsl.example.com && docker compose up -d` откройте Casdoor (через HTTPS `/bsl/auth` или локально `http://127.0.0.1:18551`):
   - создайте организацию `bsl` и пользователей;
   - создайте OAuth-приложение для Sync (`PKCE`, redirect на loopback клиента `http://127.0.0.1/callback`, scope `sync:write`) и запишите его Client ID в `BSL_SYNC_CLIENT_ID` в `.env`;
   - создайте OAuth-приложение / права `bsl:read` для MCP;
   - для автоматической инициализации на чистом сервере можно раскомментировать монтирование `init_data.json` в `compose.yaml` перед первым запуском.
2. Запишите реальные `clientId` и `clientSecret` приложения Casdoor в `/opt/bsl/private/directory.json` (`0400`, владелец `65532:65532`) и перезапустите `hub`:
   ```bash
   docker compose restart hub
   ```

### Вариант B: Собственный OAuth 2.0 / OIDC (Keycloak, корпоративный Casdoor)

Если в организации уже есть OIDC-провайдер, просто удалите сервис `casdoor` из [compose.yaml](compose.yaml) (и блок `casdoor:` из `hub.depends_on`) и укажите конечные точки вашего IdP в `.env`:
- `ISSUER` - URL издателя токенов (совпадает с `iss` в JWT);
- `JWKS` - URL набора открытых ключей (`/.well-known/jwks.json`);
- `USERINFO` - URL endpoint `/userinfo`;
- `BSL_SYNC_CLIENT_ID` - Client ID PKCE-приложения для Windows-клиента;
- `BSL_ENDPOINT_OWNER` - `sub` (UUID) владельца профиля по умолчанию.

### Настройка HTTPS (Nginx / Caddy)

`BSLHub` слушает `127.0.0.1:18550`, комплектный `Casdoor` - `127.0.0.1:18551`. Снаружи перед ними ставится Reverse Proxy с TLS:
- проксируйте `/bsl/mcp` и `/bsl/sync` на `http://127.0.0.1:18550` (с выключенной буферизацией `proxy_buffering off;` для Streamable HTTP / SSE);
- для `/bsl/sync/v1/data-relay` нужна поддержка WebSocket: в Nginx передавайте на upstream заголовки `Upgrade` и `Connection: upgrade` по HTTP/1.1;
- проксируйте `/.well-known/oauth-protected-resource` на `http://127.0.0.1:18550`, а `/bsl/auth` - на `http://127.0.0.1:18551` (Casdoor);
- в Caddy достаточно 6 строк в `Caddyfile` с автоматическим Let's Encrypt сертификатом.

---

## 5. Развертывание в Kubernetes

### Хранение SQLite-кэша: `emptyDir` vs `PVC`

SQLite-кэш (`/hub-cache`) - полностью производный артефакт, а не источник истины (исходники и журнал ревизий хранятся отдельно). Это делает кэш **устойчивым к миграции Pod в Kubernetes**:

| Режим тома `/hub-cache` | Поведение при миграции Pod на другую ноду | Когда выбирать |
|---|---|---|
| **`emptyDir`** (на локальном диске ноды) | Кэш очищается, при старте на новой ноде проходит автоматическая холодная индексация (~4 мин на ERP), данные и ревизии не теряются | Нужна максимальная простота миграции между нодами без привязки к локальному RWO-тому |
| **`PVC` (`ReadWriteOnce`, локальный SSD/NVMe)** | При рестарте контейнера срабатывает мгновенный `fast-restore` (**~0.5-1.0 с**, `documents_read=0`) | Рекомендуется для стабильного `StatefulSet` с минимальным временем простоя |

**Важно:** не размещайте SQLite-кэш (`/hub-cache`) на сетевых ФС (NFS / CephFS / SMB) - SQLite WAL требует надежных локальных POSIX-блокировок и высокой скорости случайного чтения.

### Обязательные параметры Pod-спецификации для `bsl`

- `securityContext`: `runAsUser: 65532`, `runAsGroup: 65532`, `readOnlyRootFilesystem: true`, `allowPrivilegeEscalation: false`, `capabilities.drop: ["ALL"]`.
- `resources`: `limits.memory: "3584Mi"` (`requests.memory: "1Gi"`), без swap.
- `emptyDir` тома:
  - `/tmp` (`sizeLimit: 128Mi`);
  - `/run/bsl-sqlite-jni` (`sizeLimit: 16Mi`, **без `noexec`** - сюда `sqlite-jdbc` распаковывает нативную `.so`);
  - `/run/bsl-scc` (`sizeLimit: 200Mi`, либо `PVC` для сохранения AOT-кэша OpenJ9 между рестартами).
- `bsl-budget.jar` и `bsl` + `hub` можно разместить как два контейнера в одном Pod (общий `emptyDir` для `/run/bsl-budget` с файлом `sample.json` и localhost-связь `127.0.0.1:8080`).

---

## 6. Справочник переменных окружения и ключей

### Сервис `bsl` (анализатор)

| Переменная / Ключ | Значение по умолчанию | Назначение |
|---|---|---|
| `BSL_JAVA_IMAGE` | `ghcr.io/tetraren/bslls-sqlite:0.2.6` | Docker-образ анализатора (Semeru 25 OpenJ9 `jlink` + `bslls-sqlite.jar` + `/opt/bsl-budget.jar`) |
| `BSL_MEM_LIMIT` | `3758096384` (3.5 GiB) | Жесткий лимит cgroup (`mem_limit` и `memswap_limit`) |
| `BSL_JAVA_HEAP` | `2400m` | Лимит кучи `-Xmx` для JVM |
| `BSL_CPU_COUNT` | `2` | `-XX:ActiveProcessorCount` (потоки парсера и GC) |
| `BSL_SCC_DIR` | `/opt/bsl/scc` | Постоянный каталог OpenJ9 Shared Classes Cache (`/run/bsl-scc`) |
| `BSL_CACHE_DIR` | `/opt/bsl/cache` | Каталог SQLite-снимков (`/hub-cache`) |
| `BSL_BUDGET_METRICS_DIR` | `/opt/bsl/budget-metrics` | Общий каталог с файлом метрик `sample.json` (`/run/bsl-budget`) |
| `BSL_CONTROL_TOKEN` | `/opt/bsl/private/control-token` | Файл общего токена для `/_hub/v1` |

**Ключевые флаги OpenJ9 в `_JAVA_OPTIONS`:**
- `-Xms128m -Xmx2400m` - начальная и максимальная куча.
- `-XX:+IdleTuningGcOnIdle -XX:+IdleTuningCompactOnIdle -XX:IdleTuningMinIdleWaitTime=30` - сжатие кучи и возврат страниц ОС через 30 с простоя.
- `-Xshareclasses:name=bslls-sqlite,cacheDir=/run/bsl-scc,nonfatal -Xscmx160m -Xscmaxaot48m` - кэш классов и AOT-кода.

**Обязательные ключи `entrypoint` / `command`:**
- `--enable-native-access=ALL-UNNAMED` - доступ к JNI `sqlite-jdbc` в Java 25 без предупреждений.
- `-Dorg.sqlite.tmpdir=/run/bsl-sqlite-jni` - каталог с правом `exec` для `.so` библиотеки SQLite.
- `mcp --protocol streamable --hub-managed --hub-workspace-root=/workspaces --hub-cache-root=/hub-cache --hub-control-token-file=/run/bsl-hub-control-token --server.port=8080`.

### Сервис `hub` (`BSLHub`)

| Переменная | Назначение |
|---|---|
| `BSL_ORIGIN` | Внешний HTTPS URL сервера (например `https://bsl.example.com`) |
| `BSL_HUB_PORT` | Локальный loopback-порт на хосте (по умолчанию `18550`) |
| `BSL_SYNC_CLIENT_ID` | OAuth Client ID для `BSL Sync Client` |
| `BSL_ENDPOINT_OWNER` | UUID владельца профиля по умолчанию |
| `BSL_HUB_EXCLUSIVE_SYNC_ROOT` | `1` - гарантирует, что деревья в `/workspaces` меняет только Hub (включает `fast-restore`) |
| `BSL_ALTERNATIVES` | JSON-массив дополнительных анализаторов `[{id, owner, endpoint}]` (по умолчанию `[]`) |
| `BSL_MEMORY_SAMPLE` | Путь к `/run/bsl-budget/sample.json` для контроля бюджета памяти и LRU-вытеснения |
| `BSL_DATA_KEY_FILE` | Путь к файлу с 32-байтным ключом для шифрования паролей личных прямых подключений. Без ключа их создание отключено. |
| `BSL_DATA_SOURCES_FILE` | Путь к JSON-файлу с общими прямыми подключениями, которые BSLHub загружает при запуске. |

Базовый `compose.yaml` не задаёт эти две переменные. Для соответствующего режима передайте переменную контейнеру `hub` и смонтируйте указанный файл только для чтения.

### Сервис `casdoor` (комплектный OAuth 2.0 / OIDC)

| Переменная | Значение по умолчанию | Назначение |
|---|---|---|
| `BSL_CASDOOR_IMAGE` | `casbin/casdoor:v4.29.0` | Docker-образ Casdoor |
| `BSL_CASDOOR_PORT` | `18551` | Локальный loopback-порт Casdoor на хосте (`127.0.0.1:18551 -> 8000`) |
| `BSL_CASDOOR_DATA_DIR` | `/opt/bsl/casdoor/data` | Каталог с SQLite-базой `casdoor.db` |
| `BSL_CASDOOR_ORIGIN` | `${BSL_ORIGIN}/bsl/auth` | Внешний URL Casdoor для OIDC/OAuth редиректов |
| `BSL_CASDOOR_MEM_LIMIT` | `512m` | Лимит памяти контейнера Casdoor |

---

## 7. Проверка после запуска и диагностика

```bash
# 1. Статус контейнеров
docker ps --filter name=bsl-sync

# 2. Проверка Sync metadata endpoint
curl -sS http://127.0.0.1:18550/bsl/sync

# 3. Проверка внешнего MCP (без токена должен вернуть 401 с OAuth-заголовком, не 502/503)
curl -sS -i https://bsl.example.com/bsl/mcp | head -n 12

# 4. Текущие метрики памяти и OOM-счетчик от bsl-budget.jar
cat /opt/bsl/budget-metrics/sample.json

# 5. Логи восстановления снимков и запросов
docker logs --tail 40 bsl-sync-hub-1
docker logs --tail 40 bsl-sync-bsl-1
```

В `sample.json` отслеживайте `oomKills` (должен быть `0`), `headroom` (свободный запас до `limit`) и `current` / `used`. Перед обновлением `compose.yaml` всегда сохраняйте копию в `/opt/bsl/backup/` - для отката достаточно вернуть старый `compose.yaml` и выполнить `docker compose up -d --no-deps bsl` (кэш SQLite и состояние Sync сохраняются).
