FROM maven:3.9-eclipse-temurin-17 AS builder
WORKDIR /build
COPY backend/pom.xml backend/pom.xml
RUN mvn -f backend/pom.xml dependency:go-offline -B
COPY backend/src backend/src
RUN mvn -f backend/pom.xml package -DskipTests -B

FROM eclipse-temurin:17-jre-alpine
WORKDIR /app

RUN addgroup -g 10001 -S pomodoro && \
    adduser -u 10001 -S -G pomodoro pomodoro && \
    mkdir -p /data && \
    chown -R 10001:10001 /app /data

COPY --from=builder --chown=10001:10001 /build/backend/target/pomodoro408-backend-1.0.0.jar /app/app.jar

ENV PORT=8080 \
    SPRING_DATASOURCE_URL=jdbc:sqlite:/data/pomodoro408.db \
    TZ=Asia/Shanghai

VOLUME ["/data"]
EXPOSE 8080

USER 10001:10001

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD wget -qO- http://127.0.0.1:8080/actuator/health || exit 1

ENTRYPOINT ["java", "-jar", "/app/app.jar"]
