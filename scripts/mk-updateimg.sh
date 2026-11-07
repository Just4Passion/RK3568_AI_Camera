#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"

require_file "$TOOLS_DIR/afptool"
require_file "$TOOLS_DIR/rkImageMaker"
require_file "$FIRMWARE_DIR/MiniLoaderAll.bin"
require_file "$FIRMWARE_DIR/parameter.txt"

rm -rf "$PROJECT_DIR/output/update"
mkdir -p "$UPDATE_WORK_DIR"

# 把所有烧录文件放进 Image/，afptool 会按 package-file 读取
cp -L "$FIRMWARE_DIR"/*.img "$UPDATE_WORK_DIR"/ 2>/dev/null || true
cp -L "$FIRMWARE_DIR"/MiniLoaderAll.bin "$UPDATE_WORK_DIR"/
cp -L "$FIRMWARE_DIR"/parameter.txt      "$UPDATE_WORK_DIR"/
rm -f "$UPDATE_WORK_DIR"/update.img

cat > "$UPDATE_WORK_DIR/package-file" <<'EOF'
# NAME        PATH
package-file  package-file
parameter     parameter.txt
bootloader    MiniLoaderAll.bin
uboot         uboot.img
misc          misc.img
boot          boot.img
backup        RESERVED
rootfs        rootfs.img
oem           oem.img
userdata      userdata.img
EOF

cd "$UPDATE_WORK_DIR"

"$TOOLS_DIR/afptool" -pack ./ update.raw.img

# RK3568 的 loader tag 固定；也可用 hexdump 从 MiniLoaderAll.bin 偏移 21 提取
"$TOOLS_DIR/rkImageMaker" -RK3568 MiniLoaderAll.bin update.raw.img update.img \
    -os_type:androidos

install -m 0644 "$UPDATE_WORK_DIR/update.img" "$FIRMWARE_DIR/update.img"
( cd "$FIRMWARE_DIR" && sha256sum update.img >> SHA256SUMS )

log "整机镜像打包完成"
ls -lh "$FIRMWARE_DIR/update.img"
