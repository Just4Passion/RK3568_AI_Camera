#!/usr/bin/env bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$PROJECT_DIR/scripts/common.sh"
echo "PROJECT_DIR = $PROJECT_DIR, BASH_SOURCE[0] = ${BASH_SOURCE[0]}"
echo "BUILDROOT_DIR = $BUILDROOT_DIR, BR2_EXTERNAL_DIR = $BR2_EXTERNAL_DIR"

# 预编译资源指纹校验（sources.sha256 存在时才校验）
if [ -f "$BR2_EXTERNAL_DIR/board/rk3568_ai_camera/sources.sha256" ]; then
    ( cd "$PROJECT_DIR" && \
      sha256sum -c br2-external/board/rk3568_ai_camera/sources.sha256 )
fi

usage() {
    cat <<EOF
用法: ./build.sh <命令>

命令:
  rootfs        仅构建 buildroot 根文件系统
  firmware      组装 output/firmware（需要先完成 rootfs 构建）
  updateimg     打包 update.img（需要先有 firmware）
  all           依次执行 rootfs -> firmware -> updateimg
  menuconfig    打开 buildroot menuconfig
  savedefconfig 保存当前配置到 br2-external/configs/
  clean         清理 output/（保留 buildroot 源码）
  distclean     clean + 清理 buildroot O= 目录
  help          显示本帮助
EOF
}

case "${1:-help}" in
    rootfs)       "$PROJECT_DIR/scripts/mk-rootfs.sh" ;;
    firmware)     "$PROJECT_DIR/scripts/mk-firmware.sh" ;;
    updateimg)    "$PROJECT_DIR/scripts/mk-updateimg.sh" ;;
    all)
        "$PROJECT_DIR/scripts/mk-rootfs.sh"
        "$PROJECT_DIR/scripts/mk-firmware.sh"
        "$PROJECT_DIR/scripts/mk-updateimg.sh"
        ;;
    menuconfig)
        make -C "$BUILDROOT_DIR" O="$BUILDROOT_OUT" \
             BR2_EXTERNAL="$BR2_EXTERNAL_DIR" menuconfig
        ;;
    savedefconfig)
        make -C "$BUILDROOT_DIR" O="$BUILDROOT_OUT" \
             BR2_EXTERNAL="$BR2_EXTERNAL_DIR" savedefconfig
        cp "$BUILDROOT_OUT/defconfig" \
           "$BR2_EXTERNAL_DIR/configs/$DEFCONFIG"
        log "已保存到 $BR2_EXTERNAL_DIR/configs/$DEFCONFIG"
        ;;
    clean)        rm -rf "$PROJECT_DIR/output" ;;
    distclean)    rm -rf "$PROJECT_DIR/output" "$BUILDROOT_OUT" ;;
    help|-h|--help) usage ;;
    *) usage; exit 1 ;;
esac
