FROM debian:trixie-slim AS builder

ARG SEMERU_VERSION=25.0.5.0
ARG SEMERU_URL=https://github.com/ibmruntimes/semeru25-binaries/releases/download/jdk-${SEMERU_VERSION}/ibm-semeru-open-jdk_x64_linux_${SEMERU_VERSION}.tar.gz

RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates tar binutils && rm -rf /var/lib/apt/lists/*

WORKDIR /work
RUN curl -fsSL "${SEMERU_URL}" -o semeru-jdk.tar.gz \
    && mkdir -p /work/jdk \
    && tar -xzf semeru-jdk.tar.gz -C /work/jdk --strip-components=1 \
    && rm semeru-jdk.tar.gz \
    && /work/jdk/bin/jlink \
        --add-modules java.base,java.compiler,java.desktop,java.instrument,java.logging,java.management,java.naming,java.net.http,java.prefs,java.scripting,java.security.jgss,java.sql,java.xml,jdk.charsets,jdk.crypto.ec,jdk.jfr,jdk.localedata,jdk.management,jdk.unsupported,jdk.zipfs,openj9.sharedclasses \
        --strip-debug \
        --no-man-pages \
        --no-header-files \
        --compress=zip-6 \
        --output /opt/java/semeru25 \
    && chmod -R a+rX /opt/java/semeru25

COPY BudgetAgent.java /work/BudgetAgent.java
RUN mkdir -p /work/budget-build \
    && /work/jdk/bin/javac --release 25 -d /work/budget-build /work/BudgetAgent.java \
    && printf 'Manifest-Version: 1.0\nPremain-Class: BudgetAgent\n' > /work/budget-build/MANIFEST.MF \
    && /work/jdk/bin/jar cfm /opt/bsl-budget.jar /work/budget-build/MANIFEST.MF -C /work/budget-build BudgetAgent.class \
    && chmod 0444 /opt/bsl-budget.jar \
    && rm -rf /work/budget-build /work/BudgetAgent.java

COPY bslls-sqlite.jar /work/bslls-sqlite.jar
RUN mkdir -p /opt/bslls-sqlite \
    && /opt/java/semeru25/bin/java -Djarmode=tools -jar /work/bslls-sqlite.jar extract --destination /opt/bslls-sqlite \
    && if [ ! -f /opt/bslls-sqlite/bslls-sqlite.jar ]; then mv /opt/bslls-sqlite/*.jar /opt/bslls-sqlite/bslls-sqlite.jar; fi \
    && chmod -R a+rX /opt/bslls-sqlite \
    && rm /work/bslls-sqlite.jar

FROM debian:trixie-slim
ENV JAVA_HOME=/opt/java/semeru25 \
    PATH=/opt/java/semeru25/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    LANG=C.UTF-8

COPY --from=builder /opt/java/semeru25 /opt/java/semeru25
COPY --from=builder /opt/bsl-budget.jar /opt/bsl-budget.jar
COPY --from=builder /opt/bslls-sqlite /opt/bslls-sqlite

USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["java", "--enable-native-access=ALL-UNNAMED", "-Dorg.sqlite.tmpdir=/run/bsl-sqlite-jni", "-jar", "/opt/bslls-sqlite/bslls-sqlite.jar"]
CMD ["mcp", "--protocol", "streamable", "--hub-managed", "--server.port=8080"]
