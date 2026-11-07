#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILDROOT_DIR="$PROJECT_DIR/buildroot"
BR2_EXTERNAL_DIR="$PROJECT_DIR/br2-external"
BUILDROOT_OUT="$PROJECT_DIR/output/buildroot"
FIRMWARE_DIR="$PROJECT_DIR/output/firmware"
UPDATE_WORK_DIR="$PROJECT_DIR/output/update/Image"
LOG_DIR="$PROJECT_DIR/output/log"
TOOLS_DIR="$PROJECT_DIR/tools/linux"

DEFCONFIG="rk3568_ai_camera_defconfig"
JOBS="${JOBS:-$(nproc)}"

export BR2_DL_DIR="$BUILDROOT_DIR/dl"
export LC_ALL=C

log()  { printf '\033[36m[%s]\033[0m %s\n' "$(date +%H:%M:%S)" "$*"; }
die()  { printf '\033[31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

require_file() {
    [ -f "$1" ] || die "缺少文件: $1"
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "缺少命令: $1"
}
