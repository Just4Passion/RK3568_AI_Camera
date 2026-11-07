#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"

require_file "$PROJECT_DIR/parameter.txt"
require_file "$PROJECT_DIR/rkbin/MiniLoaderAll.bin"
require_file "$PROJECT_DIR/u-boot/uboot.img"
require_file "$PROJECT_DIR/kernel/boot.img"

ROOTFS_SRC="$PROJECT_DIR/output/buildroot/images/rootfs.ext2"
[ -f "$ROOTFS_SRC" ] || ROOTFS_SRC="$PROJECT_DIR/output/buildroot/images/rootfs.ext4"
require_file "$ROOTFS_SRC"

rm -rf "$FIRMWARE_DIR"
mkdir -p "$FIRMWARE_DIR"

# 预编译资源
install -m 0644 "$PROJECT_DIR/parameter.txt"            "$FIRMWARE_DIR/parameter.txt"
install -m 0644 "$PROJECT_DIR/rkbin/MiniLoaderAll.bin"  "$FIRMWARE_DIR/MiniLoaderAll.bin"
install -m 0644 "$PROJECT_DIR/u-boot/uboot.img"         "$FIRMWARE_DIR/uboot.img"
install -m 0644 "$PROJECT_DIR/kernel/boot.img"          "$FIRMWARE_DIR/boot.img"

# rootfs（由 mk-rootfs.sh 生成）
install -m 0644 "$ROOTFS_SRC" "$FIRMWARE_DIR/rootfs.img"

# misc.img：48K 空白 BCB
truncate -s 48k "$FIRMWARE_DIR/misc.img"

# oem/userdata：阶段一用空 ext4 占位，保证分区已格式化
HOST_MKE2FS="$PROJECT_DIR/output/buildroot/host/sbin/mke2fs"
[ -x "$HOST_MKE2FS" ] || HOST_MKE2FS="$(command -v mke2fs)"
EMPTY_DIR="$PROJECT_DIR/output/empty"
mkdir -p "$EMPTY_DIR"

"$HOST_MKE2FS" -q -t ext4 -O ^64bit,^metadata_csum_seed \
    -L oem -d "$EMPTY_DIR" "$FIRMWARE_DIR/oem.img" 8M
"$HOST_MKE2FS" -q -t ext4 -O ^64bit,^metadata_csum_seed \
    -L userdata -d "$EMPTY_DIR" "$FIRMWARE_DIR/userdata.img" 8M

# 大小断言（按 parameter.txt）
check_size() {
    local file="$1" limit="$2" name="$3"
    local size
    size=$(stat -c %s "$file")
    [ "$size" -le "$limit" ] || die "$name 超过分区上限: $size > $limit"
}

check_size "$FIRMWARE_DIR/uboot.img"          4194304    "uboot.img"
check_size "$FIRMWARE_DIR/boot.img"           67108864   "boot.img"
check_size "$FIRMWARE_DIR/misc.img"           4194304    "misc.img"
check_size "$FIRMWARE_DIR/rootfs.img"         6442450944 "rootfs.img"
check_size "$FIRMWARE_DIR/oem.img"            134217728  "oem.img"

# 记录校验和
( cd "$FIRMWARE_DIR" && sha256sum *.img *.bin parameter.txt > SHA256SUMS )

log "firmware 组装完成"
ls -lh "$FIRMWARE_DIR"
