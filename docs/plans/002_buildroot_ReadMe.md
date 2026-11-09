
# 最小 buildroot 环境搭建执行方案

> 阶段一目标：**基于现有预编译资源搭建最小 buildroot 根文件系统，并实现"一条命令完成 rootfs 构建 + 整机镜像打包"**。
>
> 本阶段只做三件事：
> 1. 用 buildroot 生成一个能启动、能登录的最小 ext4 rootfs；
> 2. 复用现有 `u-boot/uboot.img`、`kernel/boot.img`、`rkbin/MiniLoaderAll.bin`、`parameter.txt`；
> 3. 用 Rockchip 官方 `afptool + rkImageMaker` 打包出 `update.img`。
>
> 不重编 u-boot、不重编 kernel、不做网络/相机/显示/音频，这些留给阶段二之后。

---

## 1. 现状盘点

### 1.1 当前目录资源

| 资源 | 路径 | 格式/大小 | 阶段一处理方式 |
|---|---|---|---|
| U-Boot | `u-boot/uboot.img` | FIT 镜像，4 MiB | 直接复用 |
| Kernel | `kernel/boot.img` | FIT 镜像，12,883,456 B | 直接复用 |
| Loader | `rkbin/MiniLoaderAll.bin` | Rockchip LDR，473,536 B | 直接复用 |
| 分区表 | `parameter.txt` | GPT/CMDLINE | 直接复用，**不要修改** |
| buildroot | `buildroot/` | 空目录 | 导入参考 SDK 的 2021.11 源码 |
| 打包工具 | `tools/` | 空目录 | 从参考 SDK 复制 `afptool`、`rkImageMaker` |
| 应用源码 | `app/` | 空目录 | 阶段二之后使用 |

### 1.2 预编译镜像中的关键信息

`kernel/boot.img` 的 bootargs 已固定为：

```text
console=ttyFIQ0 root=PARTUUID=614e0000-0000 rw rootwait
```

它与 `parameter.txt` 中的：

```text
uuid:rootfs=614e0000-0000-4b53-8000-1d28000054a9
```

成对匹配。**这意味着 rootfs 文件系统自身的 UUID 不重要，真正决定内核挂载哪个分区的是 parameter 生成的 GPT 分区 PARTUUID。** 因此阶段一不能随意改 `parameter.txt`，否则 boot.img 找不到根文件系统。

### 1.3 分区容量上限（由 parameter.txt 计算）

| 分区 | 起始扇区 | 大小 | 上限 |
|---|---:|---:|---:|
| uboot | 0x4000 | 0x2000 | 4 MiB |
| misc | 0x6000 | 0x2000 | 4 MiB |
| boot | 0x8000 | 0x20000 | 64 MiB |
| recovery | 0x28000 | 0x40000 | 128 MiB |
| backup | 0x68000 | 0x10000 | 32 MiB |
| rootfs | 0x78000 | 0xc00000 | 6 GiB |
| oem | 0xc78000 | 0x40000 | 128 MiB |
| userdata | 0xcb8000 | grow | 剩余空间 |

打包脚本必须在打包前做大小断言，尤其是 `boot.img`（64 MiB）和 `uboot.img`（正好 4 MiB，已达上限）。

### 1.4 参考 SDK 的构建逻辑（需要复刻的部分）

参考 SDK 的构建链在 `device/rockchip/common/scripts/` 下，阶段一真正需要复刻的是：

```text
mk-buildroot.sh   make -C buildroot O=buildroot/output/<cfg> <cfg>_defconfig && make
                  -> buildroot/output/<cfg>/images/rootfs.ext2
mk-rootfs.sh      rootfs.ext2 -> output/rootfs/rootfs.<type> -> output/firmware/rootfs.img
mk-firmware.sh    parameter.txt + loader + uboot + misc + boot + rootfs + oem + userdata
                  -> output/firmware/
mk-updateimg.sh   package-file -> afptool -pack -> rkImageMaker -> update.img
```

本工程不需要照搬参考 SDK 的 Kconfig/hook 体系（`build.sh` + `*.sh` 的 hook 机制），只需要用更薄的脚本复刻**阶段顺序**和**产物格式**。

---

## 2. 总体设计

### 2.1 技术选型

| 决策点 | 选择 | 理由 |
|---|---|---|
| buildroot 版本 | **复用参考 SDK 的 2021.11（Rockchip 补丁版）** | 本机已验证、与预编译 kernel 5.10 同源、可离线复用 `dl` 缓存，阶段一风险最低 |
| libc | **glibc** | 阶段三/四的 Rockchip MPP、RGA、RKAIQ、Qt 等预编译库基本都是 glibc；musl 会提前埋坑 |
| init | **BusyBox init** | 最小系统足够；阶段二需要 udev 时再切 eudev/systemd |
| rootfs 文件系统 | **ext4** | 参数表和预编译内核均按 ext4 rootfs 设计 |
| kernel headers | **Linux 5.10** | 与预编译 kernel 5.10 对齐，避免用户态使用内核不支持的新接口 |
| u-boot/kernel | **不重编** | 现有 FIT 镜像已包含 trust + u-boot + dtb / kernel + dtb + resource |
| 打包工具 | **afptool + rkImageMaker** | 与参考 SDK 完全一致，产出的 update.img 可直接用 RKDevTool 烧录 |
| buildroot 集成方式 | **BR2_EXTERNAL 外部树** | 板级配置、overlay、post-build 全部放工程目录，不污染 buildroot 源码 |

> 备选方案（阶段一不采用）：改用上游 Buildroot 2024.02/2025.02 LTS。优点是长期维护好，缺点是需要联网重新下载工具链与软件包，并重新验证 5.10 内核兼容性。等阶段一跑通、构建脚本稳定后再评估迁移。

### 2.2 构建流水线

```text
预编译资源                          buildroot
┌─────────────────────┐            ┌──────────────────────────┐
│ uboot.img           │            │ 最小 defconfig           │
│ boot.img            │            │  -> 交叉工具链(glibc)    │
│ MiniLoaderAll.bin   │            │  -> busybox              │
│ parameter.txt       │            │  -> rootfs.ext2          │
└─────────┬───────────┘            └────────────┬─────────────┘
          │                                     │
          └──────────────┬──────────────────────┘
                         ▼
              output/firmware/
              ├── MiniLoaderAll.bin
              ├── parameter.txt
              ├── uboot.img
              ├── boot.img
              ├── misc.img          (48K 空白 BCB)
              ├── rootfs.img        (rootfs.ext2)
              ├── oem.img           (空 ext4 占位)
              ├── userdata.img      (空 ext4 占位)
              └── package-file
                         │
                         ▼  afptool -pack
                  update.raw.img
                         │
                         ▼  rkImageMaker -RK3568
              output/firmware/update.img   ← 最终烧录产物
```

### 2.3 目标目录结构

```text
RK3568_AI_Camera/
├── build.sh                         # 统一入口：rootfs/firmware/updateimg/all/clean
├── buildroot/                       # buildroot 2021.11 源码（从参考 SDK 导入；阶段一先本地放置，后续可改子模块）
├── br2-external/                    # BR2_EXTERNAL 外部树
│   ├── external.desc
│   ├── external.mk
│   ├── Config.in
│   ├── configs/
│   │   └── rk3568_ai_camera_minimal_defconfig
│   └── board/rk3568_ai_camera/
│       ├── post-build.sh
│       └── rootfs-overlay/
│           └── etc/fstab
├── scripts/
│   ├── common.sh                    # 路径、日志、断言、工具函数
│   ├── mk-rootfs.sh
│   ├── mk-firmware.sh
│   └── mk-updateimg.sh
├── tools/linux/
│   ├── afptool
│   └── rkImageMaker
├── rkbin/MiniLoaderAll.bin
├── u-boot/uboot.img
├── kernel/boot.img
├── parameter.txt
├── output/                          # 全部构建产物（gitignore）
│   ├── buildroot/                   # buildroot O= 目录
│   ├── firmware/                    # 烧录文件
│   ├── update/Image/                # afptool 工作目录
│   └── log/
├── app/
└── docs/
```

---

## 3. 前置环境

### 3.1 宿主机要求

buildroot **不能在 Windows/NTFS 上可靠构建**（大小写不敏感、符号链接、文件权限、CRLF 都会出问题）。必须使用 Linux 文件系统（ext4）。

推荐：

- Ubuntu 22.04 LTS（VM 或 WSL2 均可）；
- WSL2 下工程副本放在 `~/work/RK3568_AI_Camera`，**不要直接放在 `/mnt/d/...` 上构建**；
- CPU 4 核以上，内存 8 GB 以上，磁盘 30 GB 以上（buildroot 首次构建工具链 + 源码缓存）；
- 架构 x86_64（`afptool`/`rkImageMaker` 是 x86_64 Linux 静态二进制）。

### 3.2 安装依赖

```bash
sudo apt update
sudo apt install -y \
    build-essential git bison flex bc rsync cpio unzip wget curl file \
    python3 perl patch libncurses-dev \
    fakeroot e2fsprogs dosfstools mtools \
    bsdextrautils expect
```

检查关键版本：

```bash
make --version | head -1        # 需要 >= 4.0
gcc --version | head -1
python3 --version
```

### 3.3 WSL2 建议流程

```bash
# 1. 在 Windows PowerShell 中安装 Ubuntu 22.04（如未安装）
wsl --install -d Ubuntu-22.04

# 2. 进入 Ubuntu，把工程复制到 ext4 工作区
mkdir -p ~/work
rsync -a --exclude='.git' /mnt/d/Linux/RK3568_AI_Camera/ ~/work/RK3568_AI_Camera/
cd ~/work/RK3568_AI_Camera
```

后续所有构建命令都在 `~/work/RK3568_AI_Camera` 下执行。最终把 `output/firmware/update.img` 复制回 `D:\Linux\RK3568_AI_Camera\output\` 供 Windows 端 RKDevTool 烧录即可：

```bash
cp output/firmware/update.img /mnt/d/Linux/RK3568_AI_Camera/output/
```

> 如果坚持在 Windows 侧编辑文档，建议文档放 D:，代码/构建放 WSL，二者用 `rsync` 或 git 同步。不要在 `/mnt/d` 下直接 `make`。

---

## 4. 实施步骤

### P0：建立目录与基础文件

```bash
cd ~/work/RK3568_AI_Camera

mkdir -p scripts tools/linux br2-external/configs \
         br2-external/board/rk3568_ai_camera/rootfs-overlay/etc \
         output/log

# 防止 Windows 侧 git 把脚本改成 CRLF
cat > .gitattributes <<'EOF'
* text=auto
*.sh text eol=lf
Makefile text eol=lf
EOF

# 构建产物与下载缓存不进入版本库
cat > .gitignore <<'EOF'
/output/
/buildroot/output/
/buildroot/dl/
EOF
```

`build.sh`、`scripts/*.sh` 首次创建后必须 `chmod +x`。

---

### P1：导入 buildroot 源码与打包工具

#### 1. 导入 buildroot 2021.11 源码

从参考 SDK 复制，**排除 `output/`、`dl/`、`.config`**，避免把几 GB 的构建产物和缓存带进工程：

```bash
rsync -a \
    --exclude 'output/' \
    --exclude 'dl/' \
    --exclude '.config' \
    --exclude '.config.old' \
    /mnt/d/Linux/rk3568_linux_sdk/buildroot/ \
    ~/work/RK3568_AI_Camera/buildroot/

# 校验关键文件
grep -E '^export BR2_VERSION' buildroot/Makefile
# 期望：export BR2_VERSION := 2021.11

# 参考源码曾经存放在 Windows 盘，先清理可能的 CRLF
find buildroot -type f \
    \( -name '*.sh' -o -name '*.mk' -o -name 'Makefile*' \
       -o -name 'Config.in*' -o -name '*.config' \) \
    -exec sed -i 's/\r$//' {} +
```

#### 2. 复用参考 SDK 的下载缓存（可选，强烈建议，可离线）

```bash
export BR2_DL_DIR=$HOME/.cache/buildroot-dl
mkdir -p "$BR2_DL_DIR"
rsync -a /mnt/d/Linux/rk3568_linux_sdk/buildroot/dl/ "$BR2_DL_DIR/"
```

建议把 `export BR2_DL_DIR=...` 写进 `scripts/common.sh`，保证每次构建一致。

#### 3. 复制打包工具

```bash
cp /mnt/d/Linux/rk3568_linux_sdk/tools/linux/Linux_Pack_Firmware/rockdev/{afptool,rkImageMaker} \
   tools/linux/
chmod +x tools/linux/afptool tools/linux/rkImageMaker
```

这两个文件是 **x86_64 Linux 静态 ELF**，只能在 WSL/Ubuntu 中执行，不能在 Windows cmd 里直接运行。

#### 4. 记录预编译资源指纹（可选，推荐）

```bash
sha256sum u-boot/uboot.img kernel/boot.img rkbin/MiniLoaderAll.bin parameter.txt \
    > br2-external/board/rk3568_ai_camera/sources.sha256
```

`build.sh` 每次构建前做 `sha256sum -c`，防止预编译资源被误替换。

---

### P2：创建 BR2_EXTERNAL 外部树与最小 defconfig

#### 1. `br2-external/external.desc`

```text
name: RK3568_AI_CAMERA
desc: RK3568 AI Camera board support
```

#### 2. `br2-external/external.mk`

```make
# 阶段一没有外部软件包，留空即可
```

#### 3. `br2-external/Config.in`

```kconfig
# 阶段一没有外部软件包，留空即可
```

#### 4. 最小 defconfig

`br2-external/configs/rk3568_ai_camera_minimal_defconfig`：

```kconfig
# ===== 架构与工具链 =====
BR2_aarch64=y
BR2_cortex_a55=y
BR2_ARM_FPU_AUTO=y
BR2_TOOLCHAIN_BUILDROOT_GLIBC=y
BR2_KERNEL_HEADERS_5_10=y

# ccache（阶段二到阶段五会反复构建，建议开启）
BR2_CCACHE=y
BR2_CCACHE_USE_BASEDIR=y

# ===== 系统骨架 =====
BR2_ROOTFS_SKELETON_DEFAULT=y
BR2_ROOTFS_MERGED_USR=y
BR2_INIT_BUSYBOX=y
BR2_SYSTEM_BIN_SH_BUSYBOX=y
BR2_ROOTFS_DEVICE_CREATION_DYNAMIC_DEVTMPFS=y

BR2_TARGET_GENERIC_HOSTNAME="rk3568-ai-camera"
BR2_TARGET_GENERIC_ISSUE="Welcome to RK3568 AI Camera"
BR2_TARGET_ENABLE_ROOT_LOGIN=y
BR2_TARGET_GENERIC_ROOT_PASSWD="rockchip"
BR2_TARGET_SERIAL_SHELL_GETTY=y
BR2_TARGET_GENERIC_GETTY=y
BR2_TARGET_GENERIC_GETTY_PORT="console"
BR2_TARGET_GENERIC_GETTY_BAUDRATE_KEEP=y
BR2_TARGET_GENERIC_GETTY_TERM="vt100"
BR2_SYSTEM_DEFAULT_PATH="/bin:/sbin:/usr/bin:/usr/sbin"

# ===== 唯一软件包：BusyBox =====
BR2_PACKAGE_BUSYBOX=y

# ===== rootfs 镜像 =====
BR2_TARGET_ROOTFS_EXT2=y
BR2_TARGET_ROOTFS_EXT2_4=y
BR2_TARGET_ROOTFS_EXT2_LABEL="rootfs"
BR2_TARGET_ROOTFS_EXT2_SIZE="auto"
# 关键：不要让 e2fsprogs 1.46.5 生成 5.10 内核不认识的新特性
BR2_TARGET_ROOTFS_EXT2_MKFS_OPTIONS="-O ^64bit,^metadata_csum_seed"

# ===== 板级 overlay / post-build =====
BR2_ROOTFS_OVERLAY="$(BR2_EXTERNAL_RK3568_AI_CAMERA_PATH)/board/rk3568_ai_camera/rootfs-overlay"
BR2_ROOTFS_POST_BUILD_SCRIPT="$(BR2_EXTERNAL_RK3568_AI_CAMERA_PATH)/board/rk3568_ai_camera/post-build.sh"
```

说明：

- `BR2_KERNEL_HEADERS_5_10` 在参考 buildroot 2021.11 中已确认存在；
- **离线提示**：参考 SDK 的 `buildroot/dl/linux/` 里目前只有 `linux-6.1.14.tar.xz`，没有 5.10 头文件。若要完全离线，可把 `BR2_KERNEL_HEADERS_5_10` 改为 `BR2_KERNEL_HEADERS_6_1`（参考 SDK 的 mini 配置实际选择的就是 6.1 头文件，可作为兜底组合）；或者提前把 `linux-5.10.x.tar.xz` 放进 `$BR2_DL_DIR/linux/`；
- `BR2_TARGET_ROOTFS_EXT2_MKFS_OPTIONS` 也已确认存在，默认是 `-O ^64bit`；
- 如果 `mke2fs` 报不认识 `metadata_csum_seed`，退化为 `"-O ^64bit"`，并在 P5 用 `dumpe2fs` 验证；
- `BR2_TARGET_ROOTFS_EXT2_SIZE="auto"` 让镜像最小，但板端 `/` 可用空间也较小。阶段二若需要在板端安装软件，可改为固定大小（如 `"512M"`），或在首次启动脚本里用 `resize2fs` 把 rootfs 扩展到 6 GiB 分区上限（需要把 `e2fsprogs` 加进 rootfs）；
- 阶段一不启用 `e2fsprogs`、`iproute2`、`dropbear`、`libv4l`、MPP/RGA 等，保持最小；阶段二开始逐项加入。

---

### P3：rootfs overlay 与 post-build

#### 1. `br2-external/board/rk3568_ai_camera/rootfs-overlay/etc/fstab`

```fstab
# <file system>  <mount pt>  <type>     <options>                 <dump> <pass>
/dev/root        /           ext4       rw,noauto                 0      1
proc             /proc       proc       defaults                  0      0
devtmpfs         /dev        devtmpfs   defaults                  0      0
devpts           /dev/pts    devpts     mode=0620,ptmxmode=0666,gid=5 0 0
sysfs            /sys        sysfs      defaults                  0      0
tmpfs            /tmp        tmpfs      mode=1777                 0      0
tmpfs            /run        tmpfs      mode=0755,nosuid,nodev    0      0
tmpfs            /dev/shm    tmpfs      nosuid,nodev,noexec       0      0
```

阶段一不挂载 `oem/userdata`。阶段二需要时再加：

```fstab
PARTLABEL=oem       /oem       ext4  defaults  0 2
PARTLABEL=userdata  /userdata  ext4  defaults  0 2
```

#### 2. `br2-external/board/rk3568_ai_camera/post-build.sh`

```bash
#!/bin/sh
set -e

TARGET_DIR="$1"

mkdir -p "$TARGET_DIR/dev"
mkdir -p "$TARGET_DIR/dev/pts"
mkdir -p "$TARGET_DIR/dev/shm"
mkdir -p "$TARGET_DIR/proc"
mkdir -p "$TARGET_DIR/sys"
mkdir -p "$TARGET_DIR/tmp"
mkdir -p "$TARGET_DIR/run"
mkdir -p "$TARGET_DIR/root"
mkdir -p "$TARGET_DIR/oem"
mkdir -p "$TARGET_DIR/userdata"

chmod 1777 "$TARGET_DIR/tmp"
```

```bash
chmod +x br2-external/board/rk3568_ai_camera/post-build.sh
```

---

### P4：构建脚本

#### 1. `scripts/common.sh`

```bash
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

DEFCONFIG="rk3568_ai_camera_minimal_defconfig"
JOBS="${JOBS:-$(nproc)}"

export BR2_DL_DIR="${BR2_DL_DIR:-$HOME/.cache/buildroot-dl}"
export LC_ALL=C

log()  { printf '\033[36m[%s]\033[0m %s\n' "$(date +%H:%M:%S)" "$*"; }
die()  { printf '\033[31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

require_file() {
    [ -f "$1" ] || die "缺少文件: $1"
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "缺少命令: $1"
}
```

#### 2. `scripts/mk-rootfs.sh`

```bash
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
```

> 注意：buildroot 2021.11 即使生成 ext4，文件名通常仍是 `rootfs.ext2`，同时可能生成 `rootfs.ext4` 符号链接。脚本对两者都兼容。

#### 3. `scripts/mk-firmware.sh`

```bash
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
```

#### 4. `scripts/mk-updateimg.sh`

```bash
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
```

> `afptool` 必须 **在 `Image/` 目录内**执行，因为 `package-file` 里的路径是相对路径。
>
> `rkImageMaker` 的 `-RK3568` 可由 loader 推导：`hexdump -s 21 -n 4 -e '4 "%c"' MiniLoaderAll.bin | rev` 得到 `3568`，加前缀 `RK`。当前资源已确认是 RK3568，因此脚本中直接固定。

#### 5. `build.sh`

```bash
#!/usr/bin/env bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$PROJECT_DIR/scripts/common.sh"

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
```

```bash
chmod +x build.sh scripts/*.sh br2-external/board/rk3568_ai_camera/post-build.sh
```

> `mk-rootfs.sh` 每次都会重新应用 defconfig，因此如果你用 `menuconfig` 改了配置，必须先执行 `./build.sh savedefconfig` 把改动写回 `br2-external/configs/`，否则下一次 `./build.sh rootfs` 会覆盖 `.config`。

---

### P5：首次构建 rootfs

```bash
cd ~/work/RK3568_AI_Camera
./build.sh rootfs
```

预期：

1. 首次会下载/解压 binutils、gcc、glibc、linux-headers、busybox、host-e2fsprogs 等源码；
2. 构建内部交叉工具链约 20–40 分钟（8 核），之后增量构建很快；
3. 成功后生成：

```text
output/buildroot/images/rootfs.ext2
output/buildroot/images/rootfs.ext4   (符号链接，可能存在)
output/firmware/rootfs.img
```

检查 rootfs：

```bash
file output/firmware/rootfs.img
# 期望：Linux rev 1.0 ext4 filesystem data ... volume name "rootfs"

dumpe2fs -h output/firmware/rootfs.img 2>/dev/null | grep -E 'Filesystem features|Block size|Inode count'
# 检查 features 中不要出现内核 5.10 不支持的 orphan_file 等新特性

ls -lh output/firmware/rootfs.img
# 最小的 glibc + busybox rootfs 预计 8–20 MiB
```

常见问题：

| 现象 | 处理 |
|---|---|
| `make: *** No rule to make target 'rk3568_ai_camera_minimal_defconfig'` | 确认 `BR2_EXTERNAL` 路径为绝对路径，且 defconfig 在 `br2-external/configs/` |
| 下载超时 | 设置 `BR2_DL_DIR` 并复用参考 SDK 的 `dl/`；或配置代理 |
| 5.10 头文件下载失败 | 改用 `BR2_KERNEL_HEADERS_6_1=y`（与参考 SDK 一致），或手动把 `linux-5.10.x.tar.xz` 放入 `$BR2_DL_DIR/linux/` |
| 宿主编译器过新导致 host 工具报错 | 改用 Ubuntu 22.04（gcc 11），不要用 24.04 的 gcc 13/14 直接编 2021.11 |
| `mke2fs: unknown filesystem feature 'metadata_csum_seed'` | 把 `MKFS_OPTIONS` 改为 `"-O ^64bit"` |
| 磁盘不足 | buildroot 首次构建建议预留 30 GB |

---

### P6：组装 firmware 并打包 update.img

```bash
./build.sh firmware
./build.sh updateimg
# 或者一条命令
./build.sh all
```

预期 `output/firmware/`：

```text
MiniLoaderAll.bin   473,536 B
parameter.txt       约 500 B
uboot.img           4,194,304 B
boot.img            12,883,456 B
misc.img            49,152 B
rootfs.img          8–20 MiB
oem.img             8 MiB（空 ext4 占位）
userdata.img        8 MiB（空 ext4 占位）
package-file
update.img          rootfs + boot + uboot + loader + 其他，约 35–55 MiB
SHA256SUMS
```

## 5. 烧录与启动验证

### 5.1 烧录

Windows：

1. 打开 RKDevTool；
2. 选择"升级固件"页；
3. 固件选择 `update.img`；
4. 开发板进入 Loader/Maskrom 模式（按住 RECOVERY/MASKROM 键上电，具体按键以开发板为准）；
5. 点击"升级"。

或者把 `update.img` 复制回 Windows：

```bash
cp output/firmware/update.img /mnt/d/Linux/RK3568_AI_Camera/output/
```

### 5.2 串口

- 波特率：**1500000**，8N1，无流控（部分板卡为 115200，若 1500000 无输出再尝试 115200）；
- 预期能看到 U-Boot、kernel 日志，最后出现：

```text
Welcome to RK3568 AI Camera
rk3568-ai-camera login:
```

- 登录：`root`，密码 `rockchip`（如果 defconfig 中改成了空密码则直接回车）。

### 5.3 板端检查

```bash
cat /proc/cmdline
# 期望包含：console=ttyFIQ0 root=PARTUUID=614e0000-0000 rw rootwait

mount | grep ' / '
# 期望：/dev/root on / type ext4 (rw,...)

df -h /
cat /proc/partitions
ls -l /dev/ttyFIQ0
dmesg | grep -iE 'ext4|mmc|error|failed'
reboot
```

如果内核报：

```text
VFS: Unable to mount root fs on unknown-block(0,0)
```

优先检查：

1. `rootfs.img` 是否真的是 ext4；
2. 是否生成了 5.10 内核不支持的新 ext4 特性（`dumpe2fs -h`）；
3. `parameter.txt` 是否被改动导致 PARTUUID 不匹配；
4. `rootfs.img` 是否超过 6 GiB 或被 afptool 截断。

---

## 6. 验收标准

| 编号 | 验收项 | 通过标准 |
|---|---|---|
| A1 | 一键构建 | 干净目录下 `./build.sh all` 退出码 0 |
| A2 | rootfs 产物 | `output/firmware/rootfs.img` 存在，`file` 识别为 ext4 |
| A3 | 整机镜像 | `output/firmware/update.img` 存在，约 35–55 MiB |
| A4 | 镜像结构 | `rkImageMaker -unpack` + `afptool -unpack` 能解出 parameter、uboot、boot、rootfs 等 |
| A5 | 分区大小 | 所有镜像不超过 parameter 中对应分区上限 |
| A6 | 启动 | 串口能进入登录提示，无 kernel panic |
| A7 | 根文件系统 | `mount` 显示 `/` 为 ext4 且可读写 |
| A8 | 可重复构建 | 再次执行 `./build.sh all` 成功；`./build.sh clean && ./build.sh all` 成功 |
| A9 | 预编译资源未被修改 | 在工程根目录执行 `sha256sum -c br2-external/board/rk3568_ai_camera/sources.sha256` 通过 |

镜像结构验证命令：

```bash
cd output/firmware
rm -rf /tmp/rk-unpack && mkdir -p /tmp/rk-unpack/parts
../../tools/linux/rkImageMaker -unpack update.img /tmp/rk-unpack
../../tools/linux/afptool -unpack /tmp/rk-unpack/firmware.img /tmp/rk-unpack/parts
ls -lh /tmp/rk-unpack/parts
```

---

## 7. 风险与规避

| 风险 | 影响 | 规避 |
|---|---|---|
| 在 `/mnt/d` 或 Windows 路径构建 | 符号链接、权限、大小写、CRLF 导致随机失败 | 工程副本放 WSL ext4（`~/work`） |
| 脚本 CRLF | `bash^M: bad interpreter` | `.gitattributes` 强制 LF；必要时 `dos2unix` |
| buildroot 源码下载失败 | 构建中断 | 复用参考 SDK `dl/`，设置 `BR2_DL_DIR`；或使用国内镜像 |
| 宿主编译器过新 | host 工具编译失败 | 使用 Ubuntu 22.04（gcc 11） |
| ext4 新特性 | 内核 5.10 无法挂载 rootfs | `MKFS_OPTIONS` 禁用 `metadata_csum_seed`；`dumpe2fs` 验证 |
| 分区超限 | 烧录失败或镜像被截断 | `mk-firmware.sh` 做大小断言；boot 上限 64 MiB，uboot 正好 4 MiB |
| 修改 parameter.txt | boot.img 的 PARTUUID 找不到 rootfs | 阶段一保持 parameter.txt 原样；如必须改，需同步重编 boot.img |
| 预编译 kernel 缺少模块 | 阶段二网络/相机驱动不可用 | 阶段一不依赖模块；阶段二从参考 SDK 提取 `/lib/modules/5.10.x` 或重编 kernel |
| `afptool`/`rkImageMaker` 架构不符 | 无法执行 | 确认 WSL 为 x86_64；这两个是静态 x86-64 Linux 程序 |
| `oem.img`/`userdata.img` 只是占位 | 分区只有 8 MiB 可用 | 阶段一只保证启动；阶段二加首次启动 `resize2fs` 或重新生成合适大小镜像 |
| buildroot 配置变更后增量构建异常 | 产物与配置不一致 | 修改 defconfig 后执行 `./build.sh clean` 或 `rm -rf output/buildroot` |

---

## 8. 后续阶段衔接

阶段一跑通后，后续按依赖顺序扩展，不需要推翻本方案：

1. **阶段二（网络）**
   - defconfig 增加 `BR2_PACKAGE_BUSYBOX` 的 `udhcpc`、`BR2_PACKAGE_IPROUTE2`、`BR2_PACKAGE_ETHTOOL`、`BR2_PACKAGE_DROPBEAR`（可选）；
   - fstab 增加 `PARTLABEL=oem` / `PARTLABEL=userdata`；
   - 如果预编译 kernel 的网络驱动是模块，需要把匹配的 `/lib/modules/5.10.x` 放进 rootfs overlay，或改为重编 kernel。

2. **阶段三（相机）**
   - 增加 `BR2_PACKAGE_LIBV4L`、`BR2_PACKAGE_LIBV4L_UTILS`、Rockchip MPP/RGA、RKAIQ；
   - 内核侧 ISP/摄像头驱动与 firmware 需要在 rootfs 中放置对应文件。

3. **阶段四（显示）**
   - 增加 Weston/Qt/LVGL、GPU 用户态库；
   - rootfs 容量仍远低于 6 GiB 上限，无需改分区。

4. **阶段五（音频）**
   - 增加 ALSA 工具与音频配置文件。

扩展时只改：

- `br2-external/configs/rk3568_ai_camera_minimal_defconfig`（或新增阶段 defconfig）；
- `br2-external/board/rk3568_ai_camera/rootfs-overlay/`；
- `scripts/mk-firmware.sh`（如需新增分区镜像）。

---

## 9. 执行顺序清单

```text
[ ] 1. 准备 Ubuntu 22.04 / WSL2，安装依赖
[ ] 2. 工程复制到 ~/work/RK3568_AI_Camera
[ ] 3. 导入 buildroot 2021.11 源码（排除 output/dl）
[ ] 4. 配置 BR2_DL_DIR 并复用参考 SDK dl 缓存
[ ] 5. 复制 afptool / rkImageMaker 到 tools/linux
[ ] 6. 创建 br2-external（external.desc / defconfig / fstab / post-build.sh）
[ ] 7. 创建 scripts（common/mk-rootfs/mk-firmware/mk-updateimg）与 build.sh
[ ] 8. chmod +x，检查换行为 LF
[ ] 9. ./build.sh rootfs
[ ] 10. 验证 rootfs.img 为 ext4、无 5.10 不支持特性
[ ] 11. ./build.sh firmware
[ ] 12. ./build.sh updateimg（或 ./build.sh all）
[ ] 13. rkImageMaker/afptool 解包验证 update.img
[ ] 14. RKDevTool 烧录 update.img
[ ] 15. 串口验证启动、登录、rootfs 挂载
[ ] 16. 记录 SHA256，提交阶段一成果
```
