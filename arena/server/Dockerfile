# The community-runs server (eval/bin/arena_server.dart). Build from the root:
#   docker build -f arena/server/Dockerfile .
# arena/host.sh builds and runs it on Azure.
FROM dart:3.13.7 AS build
WORKDIR /src
COPY arena/server/pubspec.yaml ./
RUN dart pub get
COPY lib/ai lib/ai
COPY lib/game lib/game
COPY eval/src eval/src
COPY eval/bin/arena_server.dart eval/bin/arena_run.dart eval/bin/
RUN dart compile exe eval/bin/arena_server.dart -o /server \
 && dart compile exe eval/bin/arena_run.dart -o /arena_run

# submit.sh uses az, signed in as the container's own identity.
FROM mcr.microsoft.com/azure-cli:2.80.0
WORKDIR /app
COPY --from=build /server /arena_run /app/
COPY eval/sets eval/sets
COPY arena/submit.sh arena/submit.sh
COPY arena/server/start.sh /app/start.sh
# 65532: no account, no rights. Only /work and /tmp can be written.
RUN mkdir /work && chown 65532:65532 /work && chmod 755 /app/start.sh
USER 65532:65532
ENV HOME=/work ARENA_WORK_DIR=/work/runs ARENA_RUN_CMD=/app/arena_run PORT=8080
EXPOSE 8080
CMD ["/app/start.sh"]
