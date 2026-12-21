# Сторонние компоненты и лицензии (Third-Party Notices)

Комплект `1c-bsl-mcp-suite` (BSL Suite) включает или использует следующие компоненты с открытым исходным кодом:

| Компонент | Лицензия | Исходный проект | Файл лицензии |
|---|---|---|---|
| **bsl-language-server-sqlite** (`bslls-sqlite.jar`) | GNU LGPL v3.0 | Форк [1c-syntax/bsl-language-server](https://github.com/1c-syntax/bsl-language-server) | [LGPL-3.0-BSLLS.md](LGPL-3.0-BSLLS.md) |
| **IBM Semeru Runtime Open Edition 25 (Eclipse OpenJ9)** | GPLv2 + Classpath Exception и EPL-2.0 (Secondary License GPLv2+CPE) | [ibmruntimes/semeru25-binaries](https://github.com/ibmruntimes/semeru25-binaries), [eclipse-openj9/openj9](https://github.com/eclipse-openj9/openj9) | [GPLv2-CPE-OpenJDK.txt](GPLv2-CPE-OpenJDK.txt), [ASSEMBLY_EXCEPTION-OpenJDK.txt](ASSEMBLY_EXCEPTION-OpenJDK.txt) |
| **ibcmd-bsl** (`ibcmd-bsl.exe`) | MIT | Развитие [Untru/ibcmd-rs](https://github.com/Untru/ibcmd-rs) ([tetraren/ibcmd-bsl](https://github.com/tetraren/ibcmd-bsl)) | [LICENSE-ibcmd-rs.txt](LICENSE-ibcmd-rs.txt) |
| **Casdoor** (опциональный контейнер в серверном режиме) | Apache License 2.0 | [casdoor/casdoor](https://github.com/casdoor/casdoor) | https://www.apache.org/licenses/LICENSE-2.0 |
| **Apache HTTP Server 2.4.66** (`lite-apache`, урезанная сборка Win64 VS17 для локальной публикации 1С) | Apache License 2.0 | [apache/httpd](https://httpd.apache.org/) | `lite-apache/LICENSE.txt`, `lite-apache/NOTICE.txt` |

Полный набор юридических уведомлений для модулей Java Runtime также сохранен внутри каталога `java/legal/` в архиве Desktop All-in-One и внутри `/opt/java/semeru25/legal/` в Docker-образе.
