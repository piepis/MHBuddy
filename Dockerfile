# Local image for MH伙伴助手: Flutter web, the Go API, and fixture content.
# Flutter 3.50.1 is the stable release that satisfies apps/web (Dart >=3.14, Flutter >=3.47).
# This image turns on dev sign-in. Do not put it on a public host.

FROM ubuntu:24.04 AS web
# Retry the default Ubuntu archive, then a mirror. apt exits 100 when the first archive is unreachable.
RUN set -eu; \
    install_tools() { \
      apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git unzip xz-utils; \
    }; \
    if ! install_tools; then \
      sed -i \
        -e 's|http://archive.ubuntu.com/ubuntu|https://mirrors.aliyun.com/ubuntu|g' \
        -e 's|http://security.ubuntu.com/ubuntu|https://mirrors.aliyun.com/ubuntu|g' \
        /etc/apt/sources.list.d/ubuntu.sources; \
      rm -rf /var/lib/apt/lists/*; \
      install_tools; \
    fi; \
    rm -rf /var/lib/apt/lists/*
ARG FLUTTER_VERSION=3.50.1
RUN set -eu; \
    official="https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz"; \
    mirror="https://storage.flutter-io.cn/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz"; \
    rm -f /tmp/flutter.tar.xz; \
    if curl -fsSL --retry 3 --retry-all-errors --retry-delay 2 -o /tmp/flutter.tar.xz "$official"; then \
      echo official > /opt/flutter-source; \
    else \
      rm -f /tmp/flutter.tar.xz; \
      curl -fsSL --retry 3 --retry-all-errors --retry-delay 2 -o /tmp/flutter.tar.xz "$mirror"; \
      echo mirror > /opt/flutter-source; \
    fi; \
    mkdir -p /opt; \
    tar -C /opt -xf /tmp/flutter.tar.xz; \
    rm /tmp/flutter.tar.xz
ENV PATH="/opt/flutter/bin:${PATH}"
ENV FLUTTER_SUPPRESS_ANALYTICS=true
RUN set -eu; \
    if [ "$(cat /opt/flutter-source)" = "mirror" ]; then \
      export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn; \
      export PUB_HOSTED_URL=https://pub.flutter-io.cn; \
    fi; \
    git config --global --add safe.directory /opt/flutter; \
    flutter config --no-analytics --no-cli-animations --enable-web; \
    flutter precache --web
WORKDIR /src
COPY packages/catalog packages/catalog
COPY packages/builds packages/builds
COPY packages/player_store packages/player_store
COPY apps/web apps/web
WORKDIR /src/apps/web
RUN set -eu; \
    if [ "$(cat /opt/flutter-source)" = "mirror" ]; then \
      export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn; \
      export PUB_HOSTED_URL=https://pub.flutter-io.cn; \
    fi; \
    if ! flutter pub get; then \
      export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn; \
      export PUB_HOSTED_URL=https://pub.flutter-io.cn; \
      flutter pub get; \
    fi; \
    flutter build web --release --pwa-strategy=none --no-web-resources-cdn

FROM golang:1.22-bookworm AS api
WORKDIR /src/services/api
COPY services/api/go.mod services/api/go.sum ./
RUN go mod download || GOPROXY=https://goproxy.cn,direct go mod download
COPY services/api/ ./
RUN CGO_ENABLED=0 GOOS=linux go build -o /out/mhbuddy ./cmd/mhbuddy

# The runtime image does not run apt-get. debian:bookworm-slim returns exit 100
# when deb.debian.org cannot be fetched, and that step is not needed: the API
# binary is static, CA certificates are copied from the Go image, and the
# health check is `/app/mhbuddy health`.
FROM debian:bookworm-slim
WORKDIR /app
COPY --from=api /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=api /out/mhbuddy /app/mhbuddy
COPY --from=web /src/apps/web/build/web /app/apps/web/build/web
COPY content/fixtures /app/content/fixtures
COPY services/api/migrations /app/services/api/migrations
COPY docs/GROK_BUILD_SPEC.md /app/docs/GROK_BUILD_SPEC.md
COPY apps/web/fonts/NotoSansSC-400.ttf /app/apps/web/fonts/NotoSansSC-400.ttf
COPY tools/docker-entrypoint.sh /app/docker-entrypoint.sh
RUN chmod 755 /app/mhbuddy /app/docker-entrypoint.sh
ENV CONTENT_DIR=/app/content/fixtures \
    WEB_ROOT=/app/apps/web/build/web \
    PORT=8080 \
    MH_DEV_AUTH=1 \
    MH_ADMINS=hunter-a \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
EXPOSE 8080
USER 10001
ENTRYPOINT ["/app/docker-entrypoint.sh"]
