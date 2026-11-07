#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"

require_file "$BUILDROOT_DIR/Makefile"
require_cmd make
[ "$(make --version | sed -n 's/^GNU Make \([0-9]*\).*/\1/p' | head -1)" -ge 4 ] \
    || die "需要 GNU make >= 4.0"

mkdir -p "$BUILDROOT_OUT" "$FIRMWARE_DIR" "$LOG_DIR"

# 应用 defconfig（每次都应用，保证配置可复现）
make -C "$BUILDROOT_DIR" O="$BUILDROOT_OUT" \
     BR2_EXTERNAL="$BR2_EXTERNAL_DIR" "$DEFCONFIG"

# 构建
make -C "$BUILDROOT_DIR" O="$BUILDROOT_OUT" \
     BR2_EXTERNAL="$BR2_EXTERNAL_DIR" -j"$JOBS"

ROOTFS_SRC="$BUILDROOT_OUT/images/rootfs.ext2"
[ -f "$ROOTFS_SRC" ] || ROOTFS_SRC="$BUILDROOT_OUT/images/rootfs.ext4"
require_file "$ROOTFS_SRC"

install -m 0644 "$ROOTFS_SRC" "$FIRMWARE_DIR/rootfs.img"

log "rootfs 构建完成: $FIRMWARE_DIR/rootfs.img"
ls -lh "$FIRMWARE_DIR/rootfs.img"
