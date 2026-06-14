#!/bin/bash -ex
#
# Extract the .deb built by packaging/Dockerfile into packaging/packages/.
# Mirrors the prom-arc-adapter / *-debian-arm extractdeb pattern: the build
# image just holds the artifact in /tmp, so spin a throwaway container, copy
# the package tree out, and tear it down.
#
#   ./extractdeb.sh [image]   (default: $DEB_IMAGE, else arc-deb:latest)

DIRNAME=$(dirname "$0")
IMAGE="${1:-${DEB_IMAGE:-arc-deb:latest}}"

containerID=$(docker run --detach "$IMAGE" /bin/sleep 120)
docker exec "$containerID" bash -c "mkdir -p /tmp/packages && mv /tmp/arc_*.deb /tmp/arc_*.deb.sha256 /tmp/packages/"
docker cp "$containerID:/tmp/packages" "$DIRNAME/"
sleep 1
docker kill "$containerID"
docker rm "$containerID"

echo "extracted:"
ls -l "$DIRNAME/packages/"
