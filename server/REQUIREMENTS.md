# REQUIREMENTS · BSLLSmod `1.1.0-rc.9-try2.26` в Linux Docker (`server + hub`)

Итоговые требования и параметры контейнера для развёртывания анализатора BSLLSmod в режиме
`server + hub` (`mcp --protocol streamable --hub-managed`) в связке с `bsl-sync-hub:0.4.6`.

## 0. Идентификация артефакта и режима

| Параметр | Значение |
| --- | --- |
| Анализатор | BSLLSmod `1.1.0-rc.9-try2.26` (тег `try2.26`) |
| Ревизия | `bdd99d4febb` (2 декабря 2026) |
| SHA-256 JAR | `91dab3b8ae98bd3a5143da3c5645c7284755c3d78a7d6fc88e581ac90fc37844` |
| Образ JVM | `bsl-semeru-jlink:25.0.5.0` (IBM Semeru Runtime Open Edition 25.0.5.0.3 / Eclipse OpenJ9, `jlink` 21 модуль, `debian:trixie-slim`, GPLv2+CPE / EPL-2.0; ранее `eclipse-temurin:25-jdk`) |
| Режим анализатора | `mcp --protocol streamable --hub-managed --server.port=8080` |
| Hub | `bsl-sync-hub:0.4.6` |
| Compose-проект | `bsl-sync` |
| Пользователь контейнера | `65532:65532` (nonroot), `read_only: true` |
| Сети | `analysis` (`internal: true`) + внешняя `casdoor-auth` |

Источники подтверждений: [`BSLLSmod/try2/CONTEXT.md`](BSLLSmod/try2/CONTEXT.md) ·
[`tmp/try2-hub-integration/aitest-clean-and-deploy.sh`](tmp/try2-hub-integration/aitest-clean-and-deploy.sh).

---

## 1. Эталонная конфигурация Docker Compose (`bsl-sync`)

### 1.1 Сервис `bsl` — готовый YAML-блок

```yaml
name: bsl-sync

services:
  bsl:
    restart: unless-stopped
    security_opt:
      - no-new-privileges:true
    cap_drop:
      - ALL
    logging:
      driver: json-file
      options:
        max-size: 5m
        max-file: '2'
    image: eclipse-temurin@sha256:ce2ef9d2d67a68de5e196d4de9d743327c44a10b57fe02ec39f572c652cacfd3
    user: "65532:65532"
    read_only: true
    # CPU: жёсткой квоты нет — cgroup v2 `cpu.max = "max 100000"`.
    # Альтернатива: `cpus: 2.0` (даёт `cpu.max = "200000 100000"`, т.е. ровно под -XX:ActiveProcessorCount=2).
    mem_limit: 3758096384       # 3.5 GiB
    memswap_limit: 3758096384   # swap = 0 (значение равно mem_limit)
    ulimits:
      nofile:
        soft: 65536
        hard: 65536
    tmpfs:
      - /tmp:size=128m,mode=1777
      - /run/bsl-sqlite-jni:rw,exec,nosuid,nodev,size=16m,uid=65532,gid=65532,mode=0700
    environment:
      LANG: C.UTF-8
      JAVA_TOOL_OPTIONS: -XX:ActiveProcessorCount=2 -Duser.home=/tmp -javaagent:/opt/bsl-budget.jar=/run/bsl-budget/sample.json
      _JAVA_OPTIONS: -Xms128m -Xmx2400m -XX:+UseG1GC -XX:+StartAttachListener
      BSL_HUB_WORKSPACE_ROOT: /workspaces
      BSL_HUB_CACHE_ROOT: /hub-cache
      BSL_HUB_CONTROL_TOKEN_FILE: /run/bsl-hub-control-token
    volumes:
      - /opt/bsl/workspaces/fffa1230-7d90-4bf7-8185-c5636f1ea122:/workspaces/fffa1230-7d90-4bf7-8185-c5636f1ea122:ro
      - /opt/bsl/analyzer-budget/bsl-budget.jar:/opt/bsl-budget.jar:ro
      - /opt/bsl/analyzer-budget/metrics:/run/bsl-budget:rw
      - type: bind
        source: /opt/bsl/prototype/vendor/bsllsmod-1.1.0-rc.9-try2.26.jar
        target: /opt/bsllsmod.jar
        read_only: true
        bind:
          create_host_path: false
      - type: bind
        source: /opt/bsl/prototype/cache-main-try2.26
        target: /hub-cache
        read_only: false
        bind:
          create_host_path: false
      - type: bind
        source: /opt/bsl/prototype/private/control-token
        target: /run/bsl-hub-control-token
        read_only: true
        bind:
          create_host_path: false
    entrypoint:
      - java
      - -XX:+UseCompactObjectHeaders
      - --enable-native-access=ALL-UNNAMED
      - -Dorg.sqlite.tmpdir=/run/bsl-sqlite-jni
      - -jar
      - /opt/bsllsmod.jar
    command:
      - mcp
      - --protocol
      - streamable
      - --hub-managed
      - --server.port=8080
    networks:
      - analysis
```

Пояснения к параметрам:

- **`entrypoint`.** `--enable-native-access=ALL-UNNAMED` — рекомендован для JDK 25: устраняет
  предупреждения `SQLiteJDBCLoader` и обеспечивает будущую совместимость нативного доступа.
  `-Dorg.sqlite.tmpdir=/run/bsl-sqlite-jni` обязателен: в этот каталог распаковывается нативная
  библиотека `sqlite-jdbc` (см. узкое место №2).

> [!IMPORTANT]
> **НЕ добавлять** несуществующий в JDK 25 флаг `--add-modules=jdk.incubator.foreign`.
- **`environment`.** Устаревшую `BSL_REFERENCE_CACHE_DIR=/var/cache/bsl-ls` в `read_only`-контейнере
  можно убрать: в режиме `hub-managed` используется `BSL_HUB_CACHE_ROOT=/hub-cache`.
  `JAVA_TOOL_OPTIONS` несёт `-javaagent` бюджет-агента, `-XX:ActiveProcessorCount=2` и
  `-Duser.home=/tmp` (в `read_only`-rootfs домашний каталог недоступен).
  `_JAVA_OPTIONS` — единственный источник `-Xmx` (штатный лаунчер BSL LS добавляет `-Xmx4g`
  после `JAVA_TOOL_OPTIONS`, поэтому лимит кучи задаётся именно здесь).
- **`volumes`.** Bind-монтирования с `create_host_path: false` (каталог обязан существовать на хосте).
  Права: `/hub-cache` — `65532:65532`, `0700`; токен `/run/bsl-hub-control-token` — `0400`,
  владелец `65532:65532` (его читают оба сервиса); JAR — `0444` (в эталонной выкладке `root:root`).
  Режимы: `:ro` для `/workspaces/...`, `/opt/bsllsmod.jar`, `/opt/bsl-budget.jar` и токена;
  `:rw` для `/hub-cache` и `/run/bsl-budget`.
- **`ulimits`.** `nofile: {soft: 65536, hard: 65536}` задаётся через Compose; добавлять
  `CAP_SYS_RESOURCE` для его расширения **не нужно** (и нельзя — `cap_drop: [ALL]`).
- **`tmpfs`.** `/tmp` — только 128 MiB, без `exec`; `/run/bsl-sqlite-jni` — 16 MiB **с `exec`**.
  Разделение намеренное: см. узкие места №1 и №2.

### 1.2 Парный сервис `hub` (`bsl-sync-hub:0.4.6`) — краткие требования

```yaml
  hub:
    restart: unless-stopped
    security_opt:
      - no-new-privileges:true
    cap_drop:
      - ALL
    logging:
      driver: json-file
      options:
        max-size: 5m
        max-file: '2'
    image: bsl-sync-hub:0.4.6
    user: "65532:65532"
    read_only: true
    mem_limit: 96m
    depends_on:
      - bsl
    environment:
      RESOURCE: ${BSL_ORIGIN:-https://myvpn.mytunnel.org}/bsl/mcp
      ISSUER: ${BSL_ORIGIN:-https://myvpn.mytunnel.org}/bsl/auth/orgs/bsl
      JWKS: http://casdoor:8000/.well-known/jwks
      USERINFO: http://casdoor:8000/api/userinfo
      BSL_ENDPOINT: http://bsl:8080/mcp
      CASDOOR_DIRECTORY_API: http://casdoor:8000/api
      WORKSPACE_ROOT: /workspaces
      SYNC_CLIENT_ID: 32903e5e4303e07ca8fe
      SYNC_RESOURCE: ${BSL_ORIGIN:-https://myvpn.mytunnel.org}/sync
      SYNC_STATE_ROOT: /sync-state
      BSL_MEMORY_SAMPLE: /run/bsl-budget/sample.json
      BSL_ENDPOINT_OWNER: fffa1230-7d90-4bf7-8185-c5636f1ea122
      BSL_ALTERNATIVES: '[]'
      BSL_HUB_CONTROL_URL: http://bsl:8080/_hub/v1
      BSL_HUB_CONTROL_TOKEN_FILE: /run/bsl-hub-control-token
      BSL_HUB_EXCLUSIVE_SYNC_ROOT: '1'
    volumes:
      - ./private/directory.json:/run/bsl-directory.json:ro
      - ${BSL_DATA_ROOT:-/opt/bsl}/workspaces:/workspaces
      - type: bind
        source: ${BSL_SYNC_STATE_DIR:-/opt/bsl/hub/data/sync}
        target: /sync-state
        bind:
          create_host_path: false
      - /opt/bsl/analyzer-budget/metrics:/run/bsl-budget:ro
      - type: bind
        source: /opt/bsl/prototype/private/control-token
        target: /run/bsl-hub-control-token
        read_only: true
        bind:
          create_host_path: false
    ports:
      - 127.0.0.1:${BSL_HUB_PORT:-18550}:8080
    networks:
      - analysis
      - auth
```

Ключевые связи:

- `hub` обращается к анализатору по внутренней сети `analysis`:
  `BSL_ENDPOINT=http://bsl:8080/mcp`, `BSL_HUB_CONTROL_URL=http://bsl:8080/_hub/v1`;
  обе точки обслуживают один и тот же файл токена `/run/bsl-hub-control-token` (`:ro`).
- `hub` — единственный владелец `/workspaces` (право записи), анализатор видит ту же папку в `:ro`.
- Метрики памяти: `hub` читает `/run/bsl-budget/sample.json` (том анализатора смонтирован `:ro`).
- Публикация наружу — только через `127.0.0.1:${BSL_HUB_PORT:-18550}:8080` (reverse proxy/Casdoor
  обращается к контейнеру по HTTPS, сам контейнер наружу не выставлен).

### 1.3 Сети

```yaml
networks:
  analysis:
    internal: true
  auth:
    name: casdoor-auth
    external: true
```

- `analysis` — `internal: true`: контейнеры `bsl` и `hub` общаются только между собой, выход в
  интернет отсутствует.
- `casdoor-auth` — внешняя сеть `casdoor-auth` для обращения к Casdoor (`JWKS`, `USERINFO`,
  `CASDOOR_DIRECTORY_API`); к `analysis` подключён и `hub`, и `bsl`.

---

## 2. ⚠️ Критически важные узкие места

### ⚠️ Узкое место №1 · `read_only: true` + `tmpfs /tmp` (128 MiB) vs внешняя сортировка SQLite

**Инцидент на `aitest`.** При отложенном `CREATE INDEX` по ERP (3,3 млн строк `blocks`,
3,2 млн строк `declarations`) SQLite исчерпал `128m` `/tmp` и вернул `SQLITE_FULL`. К этому
моменту `publish()` уже успел записать `snapshot` **до** отработки `finishBuildWrites()`, то есть
снимок мог быть опубликован незавершённым.

**Что исправлено в `try2.26`** (`ReferenceDatabase.java`):

- отложенный сброс/пересоздание индексов убран — индексы создаются до публикации;
- `BUILD_CACHE_SIZE_KIB = 32 MiB` — кеш страниц SQLite держится в памяти, а не на диске;
- `finishBuildWrites()` перенесён **внутрь** `publish()` — до `PRAGMA quick_check` и записи `snapshot`.

> [!WARNING]
> **НЕ направлять `SQLITE_TMPDIR` / `TMPDIR` в 16m `/run/bsl-sqlite-jni`.** Этот tmpfs
> предназначен только для распаковки нативной библиотеки `sqlite-jdbc`; тяжёлая внешняя сортировка
> на нём немедленно упрётся в `SQLITE_FULL`. Если когда-либо понадобятся тяжёлые операции сортировки
> SQLite (`VACUUM`, `REINDEX`), `SQLITE_TMPDIR` должен указывать на **дисковый том** (например,
> подкаталог на томе `/hub-cache`), а не на tmpfs.

### ⚠️ Узкое место №2 · обязательный `exec` на `tmpfs /run/bsl-sqlite-jni` и `-Dorg.sqlite.tmpdir`

- Нативная `.so` библиотека `sqlite-jdbc` распаковывается в `/run/bsl-sqlite-jni`; без флага `exec`
  на tmpfs загрузка падает с `UnsatisfiedLinkError`.
- Поэтому `tmpfs` задаётся именно как
  `/run/bsl-sqlite-jni:rw,exec,nosuid,nodev,size=16m,uid=65532,gid=65532,mode=0700`, а в
  `entrypoint` присутствует `-Dorg.sqlite.tmpdir=/run/bsl-sqlite-jni`.
- На JDK 25 дополнительно требуется `--enable-native-access=ALL-UNNAMED` (см. §1.1).

### ⚠️ Узкое место №3 · `-XX:ActiveProcessorCount` vs `ForkJoinPool.getCommonPoolParallelism()` (баг «1 потока»)

**Было (до `try2.26`).** Custom `ForkJoinPool` в `ExecutorConfiguration.java` брал размер пула из
`ForkJoinPool.getCommonPoolParallelism()` = `max(1, availableProcessors - 1)`. При
`-XX:ActiveProcessorCount=2` и чтение метаданных, и весь `populate` шли в **1 поток** — 50 % CPU
простаивало.

**Стало (`try2.26`).** Размер пула берётся из `Runtime.getRuntime().availableProcessors()`, если
явно не задано `-Djava.util.concurrent.ForkJoinPool.common.parallelism`.

Дополнительно: холодный планировщик в `ServerContext.java` ограничен
`COLD_MAX_CONCURRENT_WORKERS = 6` — это удерживает пик G1GC, поэтому рост `ActiveProcessorCount`
сам по себе не даёт линейного ускорения.

> [!IMPORTANT]
> `ActiveProcessorCount` нужно **явно** приравнивать к числу выделенных контейнеру vCPU.
> `cpu.max` без жёсткой квоты (или `cpu.max`, равный `ActiveProcessorCount`) и
> `-XX:ActiveProcessorCount` — две стороны одного ограничения: квота CPU ограничивает потребителя,
> `ActiveProcessorCount` — саму JVM.

### ⚠️ Узкое место №4 · cgroup v2 `mem_limit` vs `anon` RSS vs `file` page cache (формула памяти)

Замеры на `aitest`, `try2.26`:

| Метрика | Значение |
| --- | --- |
| `heap_peak` | 1 789 МиБ |
| `committed` | 1 884 МиБ |
| Реальный RSS процесса (`anon`) | 2,21 ГиБ |
| `cgroup memory.peak` | 3,5 ГиБ (касается лимита) |

Для сравнения: `try2.24` — `heap_peak` 2 395 МиБ и `anon` ~3,3+ ГиБ. Причина, по которой
`cgroup memory.peak` в `try2.26` всё равно касается 3,5 ГиБ: Linux заполняет оставшиеся
**~1,3 ГиБ освобождаемым файловым кэшем SQLite** (`file` page cache), который не является утечкой.

**Формула:**

> `mem_limit >= -Xmx + 1,1..1,2 GiB`

Для ERP: `-Xmx2400m` → `mem_limit = 3.5 GiB` (`memory.pressure avg300 = 0.12 %`, `oom = 0`).

> [!IMPORTANT]
> **`memswap_limit` обязан равняться `mem_limit` (swap = 0).** При разрешённом swap
> происходит трэшинг диска и деградация `PRAGMA quick_check` (в подтверждённом замере финализация
> ERP занимает ~75,9 с на 2,37 ГБ базы).

### ⚠️ Узкое место №5 · диск `/hub-cache` под 2 снимка + `PRAGMA quick_check` (~75 с на 2,37 ГБ)

- `HubWorkspaceService` держит бюджет до **8 GiB** (`CACHE_BYTES`) на экземпляр: актуальный
  подтверждённый `.verified` снимок **плюс** рабочая/предыдущая копия для дельты и отката.
- Для ERP (один `index.sqlite` ~2,37 ГБ) требуется **минимум 6–8 ГБ на проект**;
  рекомендуется **≥ 10 ГБ свободного места** на томе `/hub-cache`.
- Права на каталог строго `65532:65532`, режим `0700`; том монтируется `:rw`.

### ⚠️ Узкое место №6 · `ulimit nofile`, флаги JVM и диагностика в `read_only`-контейнере

- `nofile: 65536` задаётся в Compose (`soft`/`hard`), без `CAP_SYS_RESOURCE`.
- `-XX:+UseCompactObjectHeaders` — экономия heap на JDK 25.
- `-XX:+StartAttachListener` — живая диагностика (`jcmd`) без записи в rootfs.

> [!WARNING]
> **НЕ направлять `-XX:HeapDumpPath` в `128m` `/tmp`** — дамп не поместится и не будет
> записан. Для дампов нужен отдельный дисковый том.

---

## 3. Профили ресурсов

| Профиль | vCPU | `ActiveProcessorCount` | `-Xmx` | `mem_limit` | `memswap_limit` | `/tmp` | `/run/bsl-sqlite-jni` | Свободно на томе `/hub-cache` | Ожидаемое время холодного старта |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **Small** (до ~2–3 тыс. модулей) | 1 | 1 | `1024m` | `2684354560` (2.5 GiB) | = `mem_limit` (swap=0) | `128m` | `16m` (exec) | ≥ 4 ГБ | ~15–30 с *(оценка)* |
| **Medium** (~5–10 тыс. модулей) | 2 | 2 | `1600m` | `3221225472` (3 GiB) | = `mem_limit` (swap=0) | `128m` | `16m` (exec) | ≥ 6 ГБ | ~60–120 с *(оценка)* |
| **ERP рекомендованный** (25 789 модулей; измерено на `aitest`) | 2 | 2 | `2400m` | `3758096384` (3.5 GiB) | = `mem_limit` (swap=0) | `128m` | `16m` (exec) | ≥ 10 ГБ | **282,1 с (4m 42.1s)** — измерено |
| **Heavy ERP** (расширенный контур, 2+ проекта) | 4 | 4 | `3200m` | `4831838208` (4.5 GiB) | = `mem_limit` (swap=0) | `256m` *(рекомендация)* | `16m` (exec) | ≥ 16 ГБ | ~300–420 с *(оценка)* |

Пояснения к таблице:

- `mem_limit` для Small/Medium/Heavy получен по подтверждённой формуле
  `mem_limit >= -Xmx + 1,1..1,2 GiB` (§2, узкое место №4) с округлением вверх; **единственный
  измеренный профиль — ERP рекомендованный** (`aitest`).
- Время холодного старта для Small/Medium/Heavy — **оценка по масштабу**, а не измерение.
- `memswap_limit = mem_limit` во всех профилях (swap = 0) — обязательно.
- `/tmp` 128 MiB достаточно для штатного построения в `try2.26` (внешняя сортировка индексов
  устранена). Для Heavy ERP рекомендуется 256 MiB под редкие операции обслуживания;
  тяжёлые `VACUUM`/`REINDEX` всё равно должны идти на дисковый том, а не в tmpfs.
- `ActiveProcessorCount` во всех профилях равен числу выделенных vCPU; при `cpu.max` без квоты
  ограничителем остаётся только `COLD_MAX_CONCURRENT_WORKERS = 6`.

---

## 4. Подтверждённые замеры

### 4.1 `aitest` — Linux Docker (`3.5 GiB`, `-Xmx2400m`, `ActiveProcessorCount=2`, Hub `0.4.6`, ERP 25 789 модулей)

| Сборка | Полное холодное | Метаданные | Типы | Наполнение | Финализация | `heap_peak` | `committed` | `anon` (RSS) | Тёплое восстановление |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `try2.23` (1 дек 2026) | `437,0 с` (`7m 17.0s`) | — | — | — | — | 2 320 МиБ | — | ~3,3+ ГиБ | `52,272 с` (cgroup 2,13 ГиБ) |
| `try2.24` (1 дек 2026) | `403,0 с` (`6m 43.0s`) | `47,3 с` | `6,6 с` | `273,9 с` | — | 2 395 МиБ | — | ~3,3+ ГиБ | — |
| **`try2.26`** (2 дек 2026, `bdd99d4febb`) | **`282,1 с` (`4m 42.1s`)** (`-30,0 %` к `try2.24`, `-35,4 %` к `try2.23`) | `14,4 с` | `1,4 с` | `187,5 с` | `75,9 с` | 1 789 МиБ | 1 884 МиБ | 2,21 ГиБ | **`1,151 с`** (`heap_peak` 87,7 МиБ, `cgroup_peak` 363,7 МиБ; `16,7 с` от рестарта контейнера) |

Дополнительно для `try2.26` на `aitest`: `memory.pressure avg300 = 0.12 %`, `oom = 0`;
SQLite `2 370 322 432` Б, `wal = 0`, `quick_check = ok`, маркер `.verified` на месте, все 10 индексов;
живые MCP-вызовы (`type_info`, `find_references`, `symbol_text`) — `13–125 мс`.

### 4.2 Контрольный Windows (`-Xmx6g`, `ActiveProcessorCount=8`, standalone MCP)

| Сборка | Готовность MCP | Наполнение | Пик рабочего набора |
| --- | ---: | ---: | ---: |
| `try2.25` | `182,003 с` | — | 4,777 ГБ (4 777 050 112 Б) |
| **`try2.26`** | **`155,063 с`** | `118,411 с` | **2,583 ГБ** (2 582 896 640 Б) |

`try2.26` на Windows: `24/24` точных совпадений с `rc.9` в холодном (`1,224 с`) и горячем
(`4,270 с`) режимах; SQLite 8, 25 789 документов, `quick_check = ok`, `.verified = true`,
SHA-256 базы не изменён после горячего прогона, `issues = []`.

---

## 5. Чек-лист перед выкладкой на Linux Docker

```bash
# 1. UID/GID и права
docker exec bsl-sync-bsl-1 id                     # ожидается uid=65532 gid=65532
stat -c '%u:%g %a %n' /opt/bsl/prototype/cache-main-try2.26 \
  /opt/bsl/prototype/private/control-token \
  /opt/bsl/prototype/vendor/bsllsmod-1.1.0-rc.9-try2.26.jar
# ожидается: 65532:65532 700 (кэш), 65532:65532 400 (токен), 444 (JAR)

# 2. SHA-256 JAR
sha256sum /opt/bsl/prototype/vendor/bsllsmod-1.1.0-rc.9-try2.26.jar
# ожидается: 91dab3b8ae98bd3a5143da3c5645c7284755c3d78a7d6fc88e581ac90fc37844

# 3. Место на томе /hub-cache
df -h /opt/bsl/prototype/cache-main-try2.26        # свободно >= 10 ГБ (ERP)

# 4. Capabilities и безопасность
docker inspect bsl-sync-bsl-1 --format '{{.HostConfig.CapDrop}} {{.HostConfig.SecurityOpt}} {{.HostConfig.ReadonlyRootfs}} {{.HostConfig.Memory}} {{.HostConfig.MemorySwap}}'
docker exec bsl-sync-bsl-1 sh -c 'ulimit -n; grep -E "CapEff|CapBnd" /proc/self/status'
# ожидается: CapDrop=[ALL], no-new-privileges:true, ReadonlyRootfs=true,
#            Memory=3758096384, MemorySwap=3758096384, nofile=65536, CapEff=0

# 5. Лимиты cgroup v2
docker exec bsl-sync-bsl-1 sh -c 'cat /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory.swap.max /sys/fs/cgroup/cpu.max'
# ожидается: 3758096384 / 0 / max 100000 (или квота == ActiveProcessorCount)

# 6. Состояние SQLite-снимка (из одноразового контейнера с sqlite3, том монтируется :ro)
docker run --rm -v /opt/bsl/prototype/cache-main-try2.26:/c:ro python:3-alpine python -c "
import sqlite3, glob, os
for db in glob.glob('/c/**/index.sqlite', recursive=True):
    con = sqlite3.connect('file:' + db + '?mode=ro', uri=True)
    print(db, os.path.getsize(db), con.execute('PRAGMA quick_check').fetchone(),
          con.execute('select count(*) from sqlite_master where type=\"index\"').fetchone())
    print('wal:', os.path.exists(db + '-wal'))
"
# ожидается: quick_check = ok, wal = False, 10 индексов, размер ~2 370 322 432 Б (ERP)
find /opt/bsl/prototype/cache-main-try2.26 -name '.verified' -ls  # маркер подтверждённого снимка

# 7. Отсутствие OOM
docker inspect bsl-sync-bsl-1 --format '{{.State.OOMKilled}}'
docker exec bsl-sync-bsl-1 cat /sys/fs/cgroup/memory.events   # oom_kill 0
```

Дополнительно до выкладки:

- проверить, что `entrypoint` содержит `--enable-native-access=ALL-UNNAMED` и
  `-Dorg.sqlite.tmpdir=/run/bsl-sqlite-jni`, а tmpfs `/run/bsl-sqlite-jni` создан с `exec`;
- убедиться, что `SQLITE_TMPDIR` / `TMPDIR` **не** указывают на `/run/bsl-sqlite-jni` (16 MiB);
- убедиться, что `memswap_limit == mem_limit` (swap = 0), а `mem_limit` соответствует формуле
  `-Xmx + 1,1..1,2 GiB`;
- сверить `ActiveProcessorCount` с числом выделенных vCPU и с `cpu.max`;
- убедиться, что `BSL_REFERENCE_CACHE_DIR` не возвращён в `read_only`-контейнер, а
  `BSL_HUB_CACHE_ROOT=/hub-cache` задан.

---

## 6. Источники подтверждений

- [`BSLLSmod/try2/CONTEXT.md`](BSLLSmod/try2/CONTEXT.md) — релиз `try2.26`, SHA-256, замеры
  `aitest` и контрольного Windows, ключевые исправления (`ReferenceDatabase.java`,
  `ExecutorConfiguration.java`, `ServerContext.java`).
- [`tmp/try2-hub-integration/aitest-clean-and-deploy.sh`](tmp/try2-hub-integration/aitest-clean-and-deploy.sh) —
  эталонный Compose-стек `bsl-sync` (`bsl` + `hub`), tmpfs, тома, сети, права.
- [`DEPLOYMENT.md`](DEPLOYMENT.md) — лимиты рабочего анализатора (`cpu.max = max 100000`,
  `memory.max = 3758096384`, `memory.swap.max = 0`).
