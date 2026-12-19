# syntax=docker/dockerfile:1.7

# ---------- Build ----------
FROM golang:1.27.5 AS builder
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download && go mod verify
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/self-healing .

# ---------- Runtime ----------
# distroless/static: sem shell nem gerenciador de pacotes; :nonroot = UID 65532.
FROM gcr.io/distroless/static-debian13:nonroot
WORKDIR /app
COPY --from=builder /out/self-healing /app/self-healing
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/app/self-healing"]
