#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUNDLE_DIR="${ROOT_DIR}/build/linux/x64/release/bundle"
VERSION="${1:-3.0.0}"
ARCH="amd64"
PKG_NAME="storium"
STAGE_DIR="${ROOT_DIR}/build/deb/${PKG_NAME}_${VERSION}_${ARCH}"
DIST_DIR="${ROOT_DIR}/dist"
OUT_DEB="${DIST_DIR}/${PKG_NAME}_${VERSION}_${ARCH}.deb"

if [[ ! -x "${BUNDLE_DIR}/storium" ]]; then
  echo "Release bundle not found at ${BUNDLE_DIR}. Run 'flutter build linux --release' first." >&2
  exit 1
fi

rm -rf "${STAGE_DIR}"
mkdir -p "${STAGE_DIR}/DEBIAN"
mkdir -p "${STAGE_DIR}/opt/storium"
mkdir -p "${STAGE_DIR}/usr/bin"
mkdir -p "${STAGE_DIR}/usr/share/applications"
mkdir -p "${STAGE_DIR}/usr/share/metainfo"
mkdir -p "${STAGE_DIR}/usr/share/icons/hicolor/scalable/apps"
mkdir -p "${STAGE_DIR}/usr/libexec/storium"
mkdir -p "${STAGE_DIR}/usr/share/polkit-1/actions"
mkdir -p "${STAGE_DIR}/usr/share/dbus-1/system.d"
mkdir -p "${STAGE_DIR}/usr/share/dbus-1/system-services"
mkdir -p "${STAGE_DIR}/lib/systemd/system"
mkdir -p "${DIST_DIR}"

cp -a "${BUNDLE_DIR}/." "${STAGE_DIR}/opt/storium/"
chmod 0755 "${STAGE_DIR}/opt/storium/storium"
ln -s /opt/storium/storium "${STAGE_DIR}/usr/bin/storium"
ln -s /opt/storium/storium "${STAGE_DIR}/usr/bin/storage_keeper"

install -m 0644 "${ROOT_DIR}/linux/packaging/io.github.omkarkamat.storium.desktop" \
  "${STAGE_DIR}/usr/share/applications/io.github.omkarkamat.storium.desktop"
install -m 0644 "${ROOT_DIR}/linux/packaging/io.github.omkarkamat.storium.metainfo.xml" \
  "${STAGE_DIR}/usr/share/metainfo/io.github.omkarkamat.storium.metainfo.xml"
install -m 0644 "${ROOT_DIR}/linux/packaging/storium.svg" \
  "${STAGE_DIR}/usr/share/icons/hicolor/scalable/apps/storium.svg"
install -m 0755 "${ROOT_DIR}/packaging/helper/storium-maintenance-helper" \
  "${STAGE_DIR}/usr/libexec/storium/storium-maintenance-helper"
install -m 0644 "${ROOT_DIR}/packaging/helper/io.github.omkarkamat.storium.policy" \
  "${STAGE_DIR}/usr/share/polkit-1/actions/io.github.omkarkamat.storium.policy"
install -m 0644 "${ROOT_DIR}/packaging/helper/io.github.omkarkamat.storium.Maintenance.conf" \
  "${STAGE_DIR}/usr/share/dbus-1/system.d/io.github.omkarkamat.storium.Maintenance.conf"
install -m 0644 "${ROOT_DIR}/packaging/helper/io.github.omkarkamat.storium.Maintenance.service" \
  "${STAGE_DIR}/usr/share/dbus-1/system-services/io.github.omkarkamat.storium.Maintenance.service"
install -m 0644 "${ROOT_DIR}/packaging/helper/storium-maintenance.service" \
  "${STAGE_DIR}/lib/systemd/system/storium-maintenance.service"

for size in 48 64 128 256 512; do
  mkdir -p "${STAGE_DIR}/usr/share/icons/hicolor/${size}x${size}/apps"
  install -m 0644 \
    "${ROOT_DIR}/linux/packaging/icons/${size}x${size}/storium.png" \
    "${STAGE_DIR}/usr/share/icons/hicolor/${size}x${size}/apps/storium.png"
done

INSTALLED_SIZE="$(du -sk "${STAGE_DIR}/opt" "${STAGE_DIR}/usr" | awk '{sum += $1} END {print sum}')"

cat > "${STAGE_DIR}/DEBIAN/control" <<EOF
Package: ${PKG_NAME}
Version: ${VERSION}
Section: utils
Priority: optional
Architecture: ${ARCH}
Installed-Size: ${INSTALLED_SIZE}
Maintainer: Omkar Kamat <https://github.com/Omkar-Kamat/storium>
Homepage: https://github.com/Omkar-Kamat/storium
Depends: libgtk-3-0t64 | libgtk-3-0, libglib2.0-0t64 | libglib2.0-0, libmpv2 | libmpv1, libgl1, libgles2, libegl1, libstdc++6
Recommends: ffmpeg, libnotify-bin, xdg-utils, pkexec | policykit-1, python3-gi
Description: Clean, organise, and maintain your Ubuntu storage safely
 Storium (storage_keeper) is a local-first Ubuntu desktop application built
 around Clean, Organise, and Maintain. It surfaces plain-language recommendations
 on Home, explores storage and cleans clutter via recoverable Recovery, sorts
 files and media with File Inbox and Swipe Review, and keeps APT, Snap, and
 Flatpak packages up to date with optional Auto Care.
EOF

cat > "${STAGE_DIR}/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
EOF
chmod 0755 "${STAGE_DIR}/DEBIAN/postinst"

cat > "${STAGE_DIR}/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
EOF
chmod 0755 "${STAGE_DIR}/DEBIAN/postrm"

dpkg-deb --build --root-owner-group "${STAGE_DIR}" "${OUT_DEB}"
echo "Built ${OUT_DEB}"
