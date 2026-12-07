# The base is Home Assistant's own, which brings bashio and the s6 overlay that
# supervises the services in rootfs/etc/services.d.
ARG BUILD_FROM=ghcr.io/home-assistant/base:3.24@sha256:5021aac8a4b7f2a1397e23a9749dfe9f736463ffa471df6b200216c68d530fe6

# Upstream has no release that is current (its tags are from before it was
# renamed), so the cache is built from a commit, which is what a pin means here.
# The app's version is separate, in config.yaml: bump both together, with an
# entry in CHANGELOG.md, because a version's image is never rebuilt.
ARG MBX_CACHE_REF=fb60d4f022d2d198f53b0b2aee92a330dfb74b18

# Musl, so that what is built here runs on the base's Alpine.
FROM rust:1.100-alpine3.24@sha256:18f976945a72e7862f00f6aa3b3c96e4abb0db4316dbb098498b0eb1b936c915 AS build
ARG MBX_CACHE_REF
SHELL ["/bin/ash", "-o", "pipefail", "-c"]
# hadolint ignore=DL3018
RUN apk add --no-cache curl musl-dev
WORKDIR /src
# The archive of a commit is named for its content, so a pin that matches is the
# source that was reviewed.
RUN curl --fail --silent --show-error --location --proto "=https" --proto-redir "=https" \
    "https://github.com/jdx/mr-boxington-cache/archive/${MBX_CACHE_REF}.tar.gz" \
  | tar -xz --strip-components=1
ENV MBX_CACHE_BUILD_REVISION=${MBX_CACHE_REF}
RUN cargo build --locked --release

FROM ${BUILD_FROM}
# PostgreSQL is the cache's metadata store, and the only durable one. It is
# pinned to a major version, since the data directory can't be read by another.
# hadolint ignore=DL3018
RUN apk add --no-cache postgresql18 jq tailscale busybox-extras findutils
COPY --from=build /src/target/release/mbx-cache /usr/local/bin/mbx-cache
COPY rootfs /
ENV MBX_CACHE_DATA_DIR=/data/blobs \
  MBX_CACHE_LISTEN=0.0.0.0:8080
LABEL org.opencontainers.image.title="Mr Boxington cache" \
  org.opencontainers.image.description="A Mr Boxington build cache for Home Assistant" \
  org.opencontainers.image.source="https://github.com/quiddity-app/mbx-home-assistant-app" \
  org.opencontainers.image.licenses="Apache-2.0"
