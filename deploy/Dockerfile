# Stage 1: Build Vue 3 Web SPA
FROM node:22-alpine AS web-builder
WORKDIR /src/web
RUN corepack enable
COPY web/package.json web/pnpm-lock.yaml* ./
RUN pnpm install --frozen-lockfile || pnpm install
COPY web/ ./
RUN pnpm build

# Stage 2: Build static Go single binary with embedded webdist
FROM golang:1.27-alpine AS go-builder
WORKDIR /src/server
COPY server/go.mod server/go.sum ./
RUN go mod download
COPY server/ ./
COPY --from=web-builder /src/web/dist ./webdist/dist
RUN CGO_ENABLED=0 GOOS=linux go build -buildvcs=false -ldflags="-s -w" -o /out/server-master ./cmd/server-master

# Stage 3: Minimal runtime image
FROM alpine:3.21
RUN apk add --no-cache ca-certificates tzdata
WORKDIR /app
COPY --from=go-builder /out/server-master /usr/local/bin/server-master
VOLUME ["/app/data"]
EXPOSE 8080
ENTRYPOINT ["server-master", "serve", "--listen", ":8080", "--data", "/app/data"]
