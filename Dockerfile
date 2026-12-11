FROM haskell:9.12.4-slim-bookworm AS backend-build
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl libpq-dev pkg-config xz-utils \
    && rm -rf /var/lib/apt/lists/*
RUN set -eu; \
    case "$(dpkg --print-architecture)" in \
      amd64) arch=x86_64; digest=b4f4c83135da77cfc18ccd6056398ca714a2dad86d5f635621ffdda8f9afe587 ;; \
      arm64) arch=aarch64; digest=e4d940131ab0b78943a4b5ce64a9ef5acc452ea849df197787eaeecb1c3bf276 ;; \
      *) exit 1 ;; \
    esac; \
    curl -fsSL "https://downloads.haskell.org/~cabal/cabal-install-3.18.2.0/cabal-install-3.18.2.0-${arch}-linux-unknown.tar.xz" -o /tmp/cabal.tar.xz; \
    printf '%s  /tmp/cabal.tar.xz\n' "$digest" | sha256sum -c -; \
    tar -xJf /tmp/cabal.tar.xz -C /usr/local/bin cabal; \
    rm /tmp/cabal.tar.xz
ENV PATH="/usr/local/bin:${PATH}"
WORKDIR /build
RUN test "$(cabal --numeric-version)" = 3.18.2.0 && cabal update
COPY LICENSE ledgerforge.cabal cabal.project ./
COPY src ./src
COPY server ./server
COPY app ./app
COPY test ./test
COPY bench ./bench
COPY demo ./demo

COPY migrations ./migrations
RUN cabal build ledgerforge-server -j2 \
    && cp "$(cabal list-bin ledgerforge-server)" /usr/local/bin/ledgerforge-server

FROM debian:bookworm-slim AS backend
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libpq5 libgmp10 libnuma1 \
    && rm -rf /var/lib/apt/lists/*
COPY --from=backend-build /usr/local/bin/ledgerforge-server /usr/local/bin/ledgerforge-server
USER 65534:65534
ENV HOST=0.0.0.0 PORT=8080
EXPOSE 8080
ENTRYPOINT ["ledgerforge-server"]

FROM node:24-bookworm-slim AS frontend-build
WORKDIR /build
COPY web/package.json web/package-lock.json ./
RUN npm ci
COPY web/ ./
RUN npm run build

FROM nginx:stable-alpine AS frontend
COPY web/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=frontend-build /build/dist /usr/share/nginx/html
