FROM haskell:9.12.4-slim-bookworm AS backend-build
RUN apt-get update && apt-get install -y --no-install-recommends libpq-dev pkg-config \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /build
COPY ledgerforge.cabal cabal.project ./
RUN cabal update && cabal build --only-dependencies ledgerforge-server -j2
COPY src ./src
COPY server ./server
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
