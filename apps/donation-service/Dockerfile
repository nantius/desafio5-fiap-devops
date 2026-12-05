# syntax=docker/dockerfile:1.7

# ---------- Build ----------
FROM golang:1.23-alpine3.20 AS builder
WORKDIR /src

# Camada de dependências em cache: só invalida quando go.mod/go.sum mudam.
COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download && go mod verify

COPY . .
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/donation-service .

# ---------- Runtime ----------
# distroless/static: sem shell e sem gerenciador de pacotes (superfície de ataque mínima);
# a tag :nonroot já define o usuário 65532.
FROM gcr.io/distroless/static-debian12:nonroot
WORKDIR /app
COPY --from=builder /out/donation-service /app/donation-service

USER 65532:65532
EXPOSE 8082
ENTRYPOINT ["/app/donation-service"]
