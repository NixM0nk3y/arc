# syntax=docker/dockerfile:1
#
# Dockerised build of the arc arm64 Debian (trixie) .deb — openenterprise fork.
#
# Mirrors the prom-arc-adapter / wal-g-debian-arm pattern (pinned Go in a
# debian:trixie builder), adapted for arc: the build is CGO (DuckDB) and the
# .deb is assembled with dpkg-deb via packaging/build-deb.sh (same packaging
# as upstream's release-build.yml debian-build job, kept self-contained here
# so the fork's patch stack rebases cleanly onto upstream).
#
# Build on an arm64 host (jarvis) or via buildx --platform=linux/arm64:
#   docker build -f packaging/Dockerfile -t arc-deb:26.09.4-oe1 .
#   packaging/extractdeb.sh arc-deb:26.09.4-oe1
#     -> packaging/packages/arc_26.09.4-oe1_arm64.deb
FROM debian:trixie

LABEL maintainer="Nick Gregory <docker@openenterprise.co.uk>"

ARG GOLANG_VERSION="1.26.10"
ARG GOLANG_SHA256="3f4227ce7b206a513e794f1393adb473a07b46e94d18bd15d1c684bbb7319797"

# .deb metadata — override at build time with --build-arg.
ARG ARC_VERSION="26.09.4"
ARG ARC_ITERATION="oe1"
ARG ARC_ARCH="arm64"

RUN apt-get -y update \
    && apt-get -y dist-upgrade \
    && apt-get -y install --no-install-recommends \
         curl build-essential ca-certificates git-core dpkg-dev \
    && rm -rf /var/lib/apt/lists/*

# Go from go.dev — trixie's packaged Go predates arc's 1.26 requirement.
RUN cd /tmp \
    && curl -fSL https://go.dev/dl/go${GOLANG_VERSION}.linux-arm64.tar.gz -o go.tar.gz \
    && echo "${GOLANG_SHA256}  go.tar.gz" | sha256sum -c - \
    && tar -C /usr/local -xzf go.tar.gz \
    && rm go.tar.gz

ENV PATH="/usr/local/go/bin:${PATH}"
ENV GOFLAGS="-mod=readonly"
ENV CGO_ENABLED=1

WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download

COPY . .

# CGO build; duckdb_arrow enables the Arrow query path. DuckDB links the
# prebuilt static lib shipped by the duckdb-go-bindings module (no source build).
RUN go build -tags=duckdb_arrow \
      -ldflags "-s -w -X main.Version=${ARC_VERSION}" \
      -o /out/arc ./cmd/arc

# Assemble the .deb (control + arc.toml conffile + upgrade-safe postinst/prerm).
RUN ARC_VERSION="${ARC_VERSION}" ARC_ITERATION="${ARC_ITERATION}" ARC_ARCH="${ARC_ARCH}" \
    BIN=/out/arc CONFIG=/src/arc.toml OUTDIR=/tmp \
    bash packaging/build-deb.sh

STOPSIGNAL SIGTERM
