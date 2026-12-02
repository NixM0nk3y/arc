#!/usr/bin/env bash
#
# Build the arc .deb from a prebuilt binary, outside GitHub Actions.
#
# The packaging (control fields, arc.toml conffile, upgrade-safe
# postinst/prerm, systemd unit) mirrors the debian-build job in
# .github/workflows/release-build.yml 1:1 — this script is just that logic
# lifted out so it can run inside the packaging/Dockerfile container build
# (see `make deb`). Keep the two in sync if the workflow packaging changes.
#
# Inputs (env):
#   ARC_VERSION    upstream version, e.g. 26.06.2            (required)
#   ARC_ITERATION  fork build revision, e.g. oe1            (default: 1)
#   ARC_ARCH       dpkg arch, e.g. arm64                    (default: arm64)
#   BIN            path to the built arc binary             (required)
#   CONFIG         path to the default arc.toml             (required)
#   OUTDIR         where to drop the .deb + .sha256         (default: $PWD)
set -euo pipefail

ARC_VERSION="${ARC_VERSION:?set ARC_VERSION (e.g. 26.06.2)}"
ARC_ITERATION="${ARC_ITERATION:-1}"
ARC_ARCH="${ARC_ARCH:-arm64}"
BIN="${BIN:?set BIN to the built arc binary}"
CONFIG="${CONFIG:?set CONFIG to the default arc.toml}"
OUTDIR="${OUTDIR:-$PWD}"

# Debian version: upstream-revision. `26.06.2-oe1` sorts above stock
# `26.06.1`, so apt upgrades onto the fork build cleanly.
PKG_VERSION="${ARC_VERSION}-${ARC_ITERATION}"
WORK="$(mktemp -d)"
PKG_DIR="${WORK}/arc_${PKG_VERSION}_${ARC_ARCH}"

mkdir -p "${PKG_DIR}/DEBIAN" \
         "${PKG_DIR}/usr/bin" \
         "${PKG_DIR}/etc/arc" \
         "${PKG_DIR}/lib/systemd/system" \
         "${PKG_DIR}/var/lib/arc"

install -m 0755 "${BIN}" "${PKG_DIR}/usr/bin/arc"
install -m 0644 "${CONFIG}" "${PKG_DIR}/etc/arc/arc.toml"

cat > "${PKG_DIR}/lib/systemd/system/arc.service" << 'SERVICE'
[Unit]
Description=Arc Time-Series Database
After=network.target

[Service]
Type=simple
User=arc
Group=arc
ExecStart=/usr/bin/arc
WorkingDirectory=/var/lib/arc
Restart=on-failure
RestartSec=5
LimitNOFILE=65535

# Environment
Environment="ARC_STORAGE_LOCAL_PATH=/var/lib/arc/data"

[Install]
WantedBy=multi-user.target
SERVICE

cat > "${PKG_DIR}/DEBIAN/control" << EOF
Package: arc
Version: ${PKG_VERSION}
Section: database
Priority: optional
Architecture: ${ARC_ARCH}
Depends: libc6
Maintainer: Nick Gregory <docker@openenterprise.co.uk>
Description: Arc - High-Performance Time-Series Database (openenterprise fork)
 Arc is a high-performance time-series database built on DuckDB,
 optimized for IoT, observability, and analytics workloads.
 .
 openenterprise fork build of ${ARC_VERSION}: includes the deb-conffile/
 upgrade-safe packaging fix and the glibc/duckdb/pool diagnostic exporters.
Homepage: https://github.com/NixM0nk3y/arc
EOF

# Mark arc.toml as a dpkg conffile so upgrades preserve operator edits rather
# than overwriting them — the Debian equivalent of the RPM spec's
# `%config(noreplace)`. Without this, /etc/arc/arc.toml ships in the data
# archive and dpkg replaces it on every upgrade (silently resetting auth,
# memory limits, etc.).
echo /etc/arc/arc.toml > "${PKG_DIR}/DEBIAN/conffiles"

cat > "${PKG_DIR}/DEBIAN/postinst" << 'POSTINST'
#!/bin/bash
set -e

# Create arc user if not exists
if ! id -u arc > /dev/null 2>&1; then
  useradd --system --home-dir /var/lib/arc --no-create-home --shell /bin/false arc
fi

# Set ownership
chown -R arc:arc /var/lib/arc
if [ -f /etc/arc/arc.toml ]; then chown root:arc /etc/arc/arc.toml; chmod 0640 /etc/arc/arc.toml; fi

if command -v systemctl >/dev/null 2>&1; then
  systemctl daemon-reload
  # $1=configure, $2=previously-installed version (empty on fresh install).
  if [ -z "$2" ]; then
    echo "Arc installed. Enable + start with:"
    echo "  sudo systemctl enable --now arc"
    echo "  Logs: sudo journalctl -u arc -f"
  else
    # Upgrade: re-assert enablement (recovers hosts left disabled by the old
    # prerm) and restart into the new binary. Use `restart` (not try-restart)
    # so the service also comes back up when a prior buggy prerm stopped it
    # mid-upgrade — never leaves an enabled service down after a bump.
    systemctl enable arc.service || true
    systemctl restart arc.service || true
  fi
fi
POSTINST
chmod 0755 "${PKG_DIR}/DEBIAN/postinst"

cat > "${PKG_DIR}/DEBIAN/prerm" << 'PRERM'
#!/bin/bash
set -e
# $1 is "remove" / "purge" on real removal, "upgrade" during an upgrade.
# Only tear the unit down on removal; disabling on upgrade is what left the
# service masked-off after every package bump.
if [ "$1" = "remove" ] || [ "$1" = "purge" ]; then
  if command -v systemctl >/dev/null 2>&1; then
    systemctl stop arc.service || true
    systemctl disable arc.service || true
  fi
fi
PRERM
chmod 0755 "${PKG_DIR}/DEBIAN/prerm"

# --root-owner-group: files in the .deb are owned by root:root regardless of
# the (unprivileged) build uid in the container.
dpkg-deb --build --root-owner-group "${PKG_DIR}"

mkdir -p "${OUTDIR}"
DEB_NAME="arc_${PKG_VERSION}_${ARC_ARCH}.deb"
mv "${PKG_DIR}.deb" "${OUTDIR}/${DEB_NAME}"
( cd "${OUTDIR}" && sha256sum "${DEB_NAME}" > "${DEB_NAME}.sha256" )
rm -rf "${WORK}"

echo "built ${OUTDIR}/${DEB_NAME}"
