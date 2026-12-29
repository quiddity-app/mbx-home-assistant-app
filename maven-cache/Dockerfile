# The base is Home Assistant's own, which brings bashio and the s6 overlay that
# supervises the services in rootfs/etc/services.d.
ARG BUILD_FROM=ghcr.io/home-assistant/base:3.24@sha256:79952bf1e1155b2b2480898792a3168a133bc4c094ed5c0bf343fc2a0d06f858

FROM ${BUILD_FROM}
# Nothing is built here: nginx's own proxy cache does the work, from Alpine's
# package, so the base's pin is the only version that needs moving.
# hadolint ignore=DL3018
RUN apk add --no-cache nginx jq curl ca-certificates tailscale busybox-extras findutils
COPY rootfs /
LABEL org.opencontainers.image.title="Maven cache" \
  org.opencontainers.image.description="A caching proxy for Maven repositories, for Home Assistant" \
  org.opencontainers.image.source="https://github.com/quiddity-app/mbx-home-assistant-app" \
  org.opencontainers.image.licenses="Apache-2.0"
