# syntax=docker/dockerfile:1

FROM --platform=linux/amd64 golang:1.27-alpine AS builder
WORKDIR /src

COPY go.mod go.sum ./
RUN go mod download

COPY cmd/ ./cmd/
COPY internal/ ./internal/

ARG GIT_COMMIT=dev
ARG BUILD_TIME=unknown
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
    go build -trimpath \
    -ldflags="-s -w -X main.gitCommit=${GIT_COMMIT} -X main.buildTime=${BUILD_TIME}" \
    -o /out/e2ee-server ./cmd/server

FROM --platform=linux/amd64 alpine:3.21 AS runtime
RUN apk add --no-cache ca-certificates \
    && adduser -D -u 10001 -H appuser

WORKDIR /app
COPY --from=builder /out/e2ee-server /app/e2ee-server
COPY --chown=appuser:appuser web/index.html web/styles.css web/app.js web/crypto.js /app/web/

USER appuser
EXPOSE 8080

ENV PORT=8080 \
    WEB_DIR=/app/web \
    TRUST_PROXY_TLS=true

ENTRYPOINT ["/app/e2ee-server"]
