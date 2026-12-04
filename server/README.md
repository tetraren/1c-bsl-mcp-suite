# Серверный режим 1c-bsl-mcp-suite (Docker / Kubernetes)

Документация по развертыванию командного MCP-сервера 1С с OAuth 2.0, изолированными рабочими областями пользователей, персистентным SQLite-кэшем и контролем памяти.

Для локальной работы одного разработчика на Windows используйте Desktop All-in-One: [../README.md](../README.md).

---

## 1. Архитектура и топология

![Топология серверного режима 1c-bsl-mcp-suite](../docs/images/server-topology.svg)

Серверный стек состоит из трех основных слоев:

1. **Вход и TLS (Nginx или Caddy)** - принимает внешний HTTPS-трафик на порту 443 и маршрутизирует:
   - `/bsl/mcp` -> `BSLHub` (Streamable HTTP MCP для ИИ-агентов);
   - `/sync` -> `BSLHub` (дельта-синхронизация от `BSL Sync Client Thin`);
   - `/bsl/auth` -> OAuth 2.0 / OIDC провайдер (комплектный Casdoor или внешний IdP).
2. **Шлюз и планировщик `BSLHub` (Go)** - проверяет JWT-токены (JWKS), изолирует права по `owner` UUID, принимает инкрементальные пакеты синхронизации, ведет очередь публикаций и управляет бюджетом памяти анализатора.
3. **Анализатор `bslls-sqlite` (Java 25 / Eclipse Semeru OpenJ9 `jlink`)** - работает во внутренней изолированной Docker-сети (`internal: true`, без доступа наружу), обслуживает 12 MCP-инструментов, хранит индекс в SQLite и отдает метрики памяти через `-javaagent:/opt/bsl-budget.jar`.

---

## 2. Многопользовательский режим и требования к памяти

### Как это работает сейчас
- На один экземпляр `BSLHub` работает **один общий контейнер `bsl`** (`bslls-sqlite`).
- У каждого пользователя свой изолированный каталог `/workspaces/<owner-uuid>/<project>` (до 32 проектов на владельца; создается автоматически по реестру пользователей OIDC).
- Сессии MCP и Sync жестко привязаны к паре `(owner, project)` - любая попытка обращения к чужому проекту возвращает `HTTP 403`.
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

| Профиль команды | `mem_limit` (`bsl`) | `-Xmx` | CPU (`ActiveProcessorCount`) | Диск (кэш + исходники) |
|---|---:|---:|---:|---|
| 1-3 разработчика (1-2 активные ERP) | `3.5 GiB` (`swap=0`) | `2400m` | `2` (без жесткой CPU-квоты) | от 20 ГБ SSD/NVMe |
| 5-15 разработчиков (несколько ERP / расширений) | `6-8 GiB` (`swap=0`) | `4096m-5120m` | `4` | от 50 ГБ SSD/NVMe |
| Крупная команда / строгая изоляция отделов | Несколько инстансов `bsl` через `BSL_ALTERNATIVES` или отдельные стеки `hub + bsl` | по профилю | по профилю | локальный NVMe под SQLite |

*(В планах развития: разделение холодной индексации с отдельной квотой/очередью и горячей песочницы чтения, чтобы массовые переиндексации не вытесняли активные рабочие проекты.)*

---

## 3. Образ анализатора `bsl-semeru-jlink`

Вместо полного образа JDK (~616 МБ на диске / 162 МБ сжатый) используется минимальный `jlink`-образ на базе **IBM Semeru Runtime Open Edition 25 (Eclipse OpenJ9)** и `debian:trixie-slim` (~276 МБ на диске / **~90 МБ** сжатый):
- Лицензия: **GPLv2 + Classpath Exception** и **EPL-2.0 (Secondary License GPLv2+CPE)** - полностью совместимо со свободной поставкой в контейнере.
- Включен ровно 21 модуль JDK (`java.base`, `java.compiler`, `java.desktop`, `java.instrument`, `java.logging`, `java.management`, `java.naming`, `java.net.http`, `java.prefs`, `java.scripting`, `java.security.jgss`, `java.sql`, `java.xml`, `jdk.charsets`, `jdk.crypto.ec`, `jdk.jfr`, `jdk.localedata`, `jdk.management`, `jdk.unsupported`, `jdk.zipfs`, `openj9.sharedclasses`).
- `bslls-sqlite.jar` предварительно распаковывается командой `java -Djarmode=tools -jar bslls-sqlite.jar extract`, что позволяет OpenJ9 Shared Classes Cache (`-Xshareclasses`) нативно кэшировать классы и AOT-код (старт Tomcat за ~2-3 с).

### Сборка образа вручную (multi-stage)

1. Соберите Linux `jlink` (21 модуль с `--strip-debug --no-man-pages --no-header-files --compress=zip-6`) из архива `ibm-semeru-open-jdk_x64_linux_25.0.5.0.tar.gz`.
2. Соберите минимальный образ:
```dockerfile
FROM debian:trixie-slim
ENV JAVA_HOME=/opt/java/semeru25 \
    PATH=/opt/java/semeru25/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    LANG=C.UTF-8
COPY semeru25-jlink-linux /opt/java/semeru25
```
3. Распакуйте `bslls-sqlite.jar` в read-only каталог хоста (`/opt/bsl/vendor/bslls-sqlite-extracted`) и смонтируйте его в `/opt/bslls-sqlite:ro`.

*(При использовании готовых образов из GHCR / Docker Hub достаточно задать `BSL_JAVA_IMAGE` в `.env`.)*

---

## 4. Варианты развертывания в Docker Compose

Базовый шаблон находится в [compose.yaml](compose.yaml), а расширенный контрольный лист безопасности и лимитов - в [REQUIREMENTS.md](REQUIREMENTS.md).

### Подготовка каталогов и прав (Linux хост)

Контейнеры `bsl` и `hub` работают от непривилегированного пользователя `65532:65532` с `read_only: true` и `cap_drop: [ALL]`.

```bash
# Каталоги данных
sudo mkdir -p /opt/bsl/workspaces \
  /opt/bsl/prototype/cache-main \
  /opt/bsl/prototype/scc-semeru25 \
  /opt/bsl/prototype/private \
  /opt/bsl/prototype/vendor \
  /opt/bsl/hub/data/sync \
  /opt/bsl/analyzer-budget/metrics

# Генерация общего токена управления Hub <-> bsl
openssl rand -hex 32 | sudo tee /opt/bsl/prototype/private/control-token >/dev/null

# Права доступа
sudo chown -R 65532:65532 /opt/bsl/workspaces /opt/bsl/prototype/cache-main \
  /opt/bsl/prototype/scc-semeru25 /opt/bsl/hub/data/sync /opt/bsl/analyzer-budget/metrics
sudo chown 65532:65532 /opt/bsl/prototype/private/control-token
sudo chmod 0700 /opt/bsl/prototype/cache-main /opt/bsl/prototype/scc-semeru25 /opt/bsl/prototype/private
sudo chmod 0400 /opt/bsl/prototype/private/control-token
```

### Вариант A: Комплектный Casdoor (OAuth 2.0 из коробки)

1. Поднимите Casdoor (`casbin/casdoor:v4.29.0`, SQLite-бэкенд) в общей Docker-сети `casdoor-auth`:
   - создайте организацию `bsl`;
   - создайте OAuth-приложение для Sync (`PKCE`, redirect на loopback клиента `http://127.0.0.1/callback`, scope `sync:write`) и запишите его Client ID в `BSL_SYNC_CLIENT_ID`;
   - создайте OAuth-приложение / права `bsl:read` для MCP;
   - для автоматической инициализации на чистом сервере положите файл `/conf/init_data.json` в том Casdoor перед первым запуском (организация, приложения, роли и первый пользователь создадутся без ручной настройки в UI).
2. Сохраните реквизиты Directory API в `/opt/bsl/prototype/private/directory.json` (`0400`, владелец `65532:65532`):
   ```json
   {
     "clientId": "<casdoor-app-client-id>",
     "clientSecret": "<casdoor-app-client-secret>",
     "webhookSecret": "<random-secret>"
   }
   ```
3. Заполните `.env` рядом с `compose.yaml` и запустите стек:
   ```bash
   docker compose up -d
   ```

### Вариант B: Собственный OAuth 2.0 / OIDC (Keycloak, корпоративный Casdoor)

Если в организации уже есть OIDC-провайдер, отдельный Casdoor поднимать не нужно - укажите его конечные точки в `.env`:
- `ISSUER` - URL издателя токенов (совпадает с `iss` в JWT);
- `JWKS` - URL набора открытых ключей (`/.well-known/jwks.json`);
- `USERINFO` - URL endpoint `/userinfo`;
- `BSL_SYNC_CLIENT_ID` - Client ID PKCE-приложения для Windows-клиента;
- `BSL_ENDPOINT_OWNER` - `sub` (UUID) владельца профиля по умолчанию.

### Настройка HTTPS (Nginx / Caddy)

`BSLHub` слушает только `127.0.0.1:18550`. Снаружи перед ним ставится Reverse Proxy с TLS:
- проксируйте `/bsl/mcp` и `/sync` на `http://127.0.0.1:18550` (с выключенной буферизацией `proxy_buffering off;` для Streamable HTTP / SSE);
- проксируйте `/.well-known/oauth-protected-resource` и `/bsl/auth` на Hub / Casdoor;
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
| `BSL_JAVA_IMAGE` | `bsl-semeru-jlink:25.0.5.0` | Docker-образ JVM (Semeru 25 OpenJ9 `jlink`) |
| `BSL_MEM_LIMIT` | `3758096384` (3.5 GiB) | Жесткий лимит cgroup (`mem_limit` и `memswap_limit`) |
| `BSL_JAVA_HEAP` | `2400m` | Лимит кучи `-Xmx` для JVM |
| `BSL_CPU_COUNT` | `2` | `-XX:ActiveProcessorCount` (потоки парсера и GC) |
| `BSL_LS_DIR` | `/opt/bsl/.../extracted` | Хостовый каталог с распакованным `bslls-sqlite.jar` + `lib/` |
| `BSL_SCC_DIR` | `/opt/bsl/prototype/scc-semeru25` | Постоянный каталог OpenJ9 Shared Classes Cache (`/run/bsl-scc`) |
| `BSL_CACHE_DIR` | `/opt/bsl/prototype/cache-main` | Каталог SQLite-снимков (`/hub-cache`) |
| `BSL_CONTROL_TOKEN` | `/opt/bsl/.../control-token` | Файл общего токена для `/_hub/v1` |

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

---

## 7. Проверка после запуска и диагностика

```bash
# 1. Статус контейнеров
docker ps --filter name=bsl-sync

# 2. Проверка Sync metadata endpoint
curl -sS http://127.0.0.1:18550/sync

# 3. Проверка внешнего MCP (без токена должен вернуть 401 с OAuth-заголовком, не 502/503)
curl -sS -i https://bsl.example.com/bsl/mcp | head -n 12

# 4. Текущие метрики памяти и OOM-счетчик от bsl-budget.jar
cat /opt/bsl/analyzer-budget/metrics/sample.json

# 5. Логи восстановления снимков и запросов
docker logs --tail 40 bsl-sync-hub-1
docker logs --tail 40 bsl-sync-bsl-1
```

В `sample.json` отслеживайте `oomKills` (должен быть `0`), `headroom` (свободный запас до `limit`) и `current` / `used`. Перед обновлением `compose.yaml` всегда сохраняйте копию в `/opt/bsl/backup/` - для отката достаточно вернуть старый `compose.yaml` и выполнить `docker compose up -d --no-deps bsl` (кэш SQLite и состояние Sync сохраняются).
