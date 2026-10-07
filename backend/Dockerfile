# syntax=docker/dockerfile:1
FROM golang:1.27-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
# Two binaries from one image: the shop API, and the developer's control plane.
# Release builds for shops pin the developer's control plane and its key, so
# a shop can't run without activating with a sign-up code:
#   docker build --build-arg PIN_CONTROL_URL=https://control.example.com #                --build-arg PIN_CONTROL_PUBLIC_KEY=<key from the console> ./backend
# Left empty (development), CONTROL_URL in the environment decides.
ARG PIN_CONTROL_URL=""
ARG PIN_CONTROL_PUBLIC_KEY=""
RUN CGO_ENABLED=0 go build -trimpath     -ldflags="-s -w -X github.com/kentezra21/inventory-system/backend/internal/config.buildControlURL=${PIN_CONTROL_URL} -X github.com/kentezra21/inventory-system/backend/internal/config.buildControlPublicKey=${PIN_CONTROL_PUBLIC_KEY}"     -o /out/api ./cmd/api
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/control ./cmd/control

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/api /api
COPY --from=build /out/control /control
EXPOSE 8080 8090
USER nonroot:nonroot
ENTRYPOINT ["/api"]
