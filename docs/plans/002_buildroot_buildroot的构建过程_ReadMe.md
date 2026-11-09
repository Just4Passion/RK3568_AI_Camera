# Buildroot 构建过程全要素说明

> 适用版本：Buildroot 2021.11（含 Rockchip 补丁）
>
> 文档目标：从目录结构、宿主机程序、交叉工具链、目标包、rootfs、U-Boot、Kernel，一直到整机镜像，说明 Buildroot 到底先构建什么、后构建什么，以及依赖关系写在哪些文件里。
>
> 说明：本文描述 Buildroot 的通用构建模型。当前工程的 defconfig 只启用了 rootfs，没有启用 `BR2_LINUX_KERNEL` 和 `BR2_TARGET_UBOOT`；U-Boot/Kernel 部分说明的是"如果启用它们，Buildroot 会怎么构建"，以及 Rockchip SDK/本工程目前如何复用预编译镜像。

---

## 0. 先校正对 Buildroot 的理解

你目前的概括是：

1. 先构建运行在宿主机上的程序：
   - 编译宿主机程序的编译工具和编译目标板的交叉编译工具
   - 自动构建工具
   - 创建 rootfs 的工具
2. 然后编译目标板上的程序
3. 然后构建根文件系统目录结构
4. 最后把根文件系统打包成某种文件系统格式

大方向是对的，但有几个关键修正：

| 你的理解 | 实际情况 |
|---|---|
| Buildroot 先构建"宿主机编译器" | Buildroot **不构建宿主机原生编译器**，而是直接使用系统自带的 `gcc`/`g++`（`HOSTCC`/`HOSTCXX`）来编译 host 包。Buildroot 构建的是**交叉工具链**：它运行在宿主机上，但生成目标板代码 |
| 先构建所有宿主机程序，再构建目标程序 | Host 程序是**按需构建**的。哪个包依赖 `host-xxx`，就构建哪个。工具链、host 工具、rootfs 工具之间很多可以并行 |
| 目标程序全部编译完后，再构建 rootfs 目录 | rootfs 目录 `output/target` 是**边编译边填充**的：skeleton 包先建立目录，目标包安装时不断往里写文件 |
| 最后一步才是打包 rootfs | 打包前还有 `target-finalize`：strip、删除文档、生成 os-release、fix-rpath、应用 overlay、执行 post-build 脚本、depmod 等 |
| U-Boot、Kernel 一定属于 Buildroot 构建流程 | U-Boot/Kernel 是**可选的 Buildroot 包**。当前工程使用预编译的 `uboot.img`/`boot.img`，Buildroot 不构建它们 |
| Buildroot 会生成"整机镜像" | Buildroot 默认只生成 `output/images/` 下的**单体外设镜像**（kernel、dtb、rootfs、u-boot 等）。Rockchip 的 `update.img` 是 Buildroot 之外的 `afptool + rkImageMaker` 打包出来的 |

一句话总结：

```text
Kconfig 配置
  -> 构建 host 前置包
  -> 构建交叉工具链
  -> 按依赖顺序构建目标包 / U-Boot / Kernel
  -> target-finalize 整理 output/target
  -> fs/* 生成 rootfs 镜像
  -> post-image 生成整机/磁盘镜像（可选）
  -> Rockchip 打包脚本生成 update.img（Buildroot 之外）
```

---

## 1. Buildroot 目录结构

以下路径均相对于 `buildroot/`。

### 1.1 顶层目录

| 目录/文件 | 作用 | 关键内容 |
|---|---|---|
| `arch/` | 体系结构定义 | `arch/Config.in`、`arch/arch.mk`；CPU、ABI、FPU、浮点、指令集等 |
| `board/` | 板级支持文件 | 板级 kernel/uboot 配置、rootfs overlay、genimage 配置、post-build/post-image 脚本 |
| `boot/` | Bootloader 包 | `boot/uboot/`、`boot/arm-trusted-firmware/`、`boot/optee-os/`、`boot/barebox/`、`boot/grub2/`、`boot/opensbi/` 等 |
| `configs/` | 官方/厂商 defconfig | `*_defconfig`，`make <board>_defconfig` 使用 |
| `dl/` | 下载缓存 | 源码 tarball、git 镜像；由 `BR2_DL_DIR` 指定 |
| `docs/` | 文档源码 | Buildroot manual |
| `fs/` | 文件系统镜像生成 | `fs/common.mk`、`fs/ext2/`、`fs/tar/`、`fs/cpio/`、`fs/squashfs/`、`fs/ubifs/` 等 |
| `linux/` | Linux 内核包 | `linux/Config.in`、`linux/linux.mk`、内核扩展/工具 |
| `output/` | 构建输出目录（`O=`） | `build/`、`host/`、`staging/`、`target/`、`images/`、`buildroot-config/` |
| `package/` | 所有 target/host 包及包基础设施 | `pkg-*.mk`、`<pkg>/<pkg>.mk`、`<pkg>/Config.in`、`Config.in`、`Config.in.host` |
| `support/` | 构建辅助脚本 | `dependencies/`、`gnuconfig/`、`kconfig/`、`misc/`、`scripts/`、`testing/`、`download/`、`legal-info/` |
| `system/` | 系统级配置 | `system/Config.in`、`system/system.mk`、`system/skeleton/`、`device_table*.txt` |
| `toolchain/` | 工具链后端 | `toolchain-buildroot/`（内部工具链）、`toolchain-external/`（外部工具链）、`toolchain-wrapper.c` |
| `utils/` | 开发者工具 | `brmake`、`check-package`、`diffconfig`、`size-stats-compare`、`genrandconfig` 等 |

### 1.2 关键顶层文件

| 文件 | 作用 |
|---|---|
| `Makefile` | 顶层构建入口；定义 `world`、`target-post-image`、`target-finalize`、`host-finalize` 等目标 |
| `Config.in` | 顶层 Kconfig 菜单；按顺序 source `arch/`、`toolchain/`、`system/`、`linux/`、`package/`、`fs/`、`boot/`、`package/Config.in.host` |
| `Config.in.legacy` | 旧配置项兼容/迁移提示 |
| `Makefile.legacy` | 旧 Makefile 目标兼容 |
| `CHANGES` | 版本变更记录 |
| `COPYING` | 许可证 |
| `DEVELOPERS` | 包维护者列表 |
| `README` | 快速说明 |
| `.config` | 当前配置（`make menuconfig` 生成） |
| `.defconfig` | 当前配置的最小化保存（`make savedefconfig` 生成） |

顶层 `Config.in` 的 source 顺序（简化）：

```kconfig
source "arch/Config.in"
source "toolchain/Config.in"
source "system/Config.in"
source "linux/Config.in"
source "package/Config.in"
source "fs/Config.in"
source "boot/Config.in"
source "package/Config.in.host"
```

### 1.3 `output/` 目录

当执行 `make O=output/buildroot` 时：

| 目录 | 作用 |
|---|---|
| `output/buildroot/build/` | 每个包的源码目录、构建目录和 `.stamp_*` 状态文件 |
| `output/buildroot/host/` | 运行在宿主机上的工具：host tools + 交叉工具链 |
| `output/buildroot/host/bin/` | `aarch64-buildroot-linux-gnu-gcc`、`pkg-config`、`cmake`、`autoconf` 等 |
| `output/buildroot/staging/` | 目标 sysroot：目标头文件、库、pkg-config 文件；供交叉编译使用 |
| `output/buildroot/target/` | 目标 rootfs 目录树；包安装到这里，但**它不是最终镜像** |
| `output/buildroot/images/` | 最终镜像：`Image`、`*.dtb`、`u-boot*.bin`、`rootfs.ext2` 等 |
| `output/buildroot/build/buildroot-config/` | 内部 Kconfig 工具（`conf`、`mconf`）和生成的 `auto.conf`、`autoconf.h` |
| `output/buildroot/build/build-time.log` | 每个包的构建耗时记录 |
| `output/buildroot/graphs/` | `make graph-depends` / `graph-build` 生成的图 |
| `output/buildroot/legal-info/` | `make legal-info` 生成的许可证信息 |
| `output/buildroot/.config` | 当前构建配置 |
| `output/buildroot/.br2-external.mk` | `BR2_EXTERNAL` 路径信息 |

一个包在 `output/buildroot/build/` 下的典型状态文件：

```text
.stamp_downloaded
.stamp_extracted
.stamp_patched
.stamp_configured
.stamp_built
.stamp_installed
.stamp_target_installed
.stamp_staging_installed
.stamp_images_installed
.stamp_host_installed
```

这些 stamp 文件就是 Buildroot 的"增量构建数据库"。

---

## 2. 构建系统的两个阶段：Kconfig 与 Make
1. **建立认知**
    - make命令基于Makefile中的目标执行任务
    - 如果Makefile中没有解析Kconfig的任务, 那么就不会有配置阶段

### 2.1 配置阶段

命令：

```bash
make -C buildroot O=output/buildroot rk3568_ai_camera_defconfig
```

流程：

```text
Config.in
  + br2-external/Config.in
  + Config.in.legacy
        │
        ▼
Kconfig 解析
        │
        ▼
output/buildroot/.config
        │
        ▼
make syncconfig
        │
        ├── output/buildroot/build/buildroot-config/auto.conf
        ├── output/buildroot/build/buildroot-config/autoconf.h
        └── output/buildroot/build/buildroot-config/tristate.config
```

- `Config.in` 决定"有哪些配置项"。
- `*_defconfig` 决定"这些配置项取什么值"。
- `.config` 是最终配置。
- `auto.conf` 被主 Makefile include，变成 Make 变量（例如 `BR2_PACKAGE_BUSYBOX=y`）。
- `autoconf.h` 供 C 代码使用（target 包构建时可能包含它）。

### 2.2 构建阶段

命令：

```bash
make -C buildroot O=output/buildroot -j$(nproc)
```

默认目标：

```make
world: target-post-image
```

主 Makefile 会 include：

```make
include system/system.mk
include package/Makefile.in
include arch/arch.mk
include support/dependencies/dependencies.mk
include toolchain/*.mk
include toolchain/*/*.mk
include package/*/*.mk
include boot/common.mk
include linux/linux.mk
include fs/common.mk
```

注意：

- `package/*/*.mk` 会把所有包的 `.mk` 都解析一遍。
- 但只有 Kconfig 变量为 `y` 的包才会进入 `PACKAGES`，才会被真正构建。
- 未启用包的 `.mk` 只是被解析，不会下载、编译或安装。

### 2.3 `PACKAGES` 和 `TARGETS_ROOTFS`

`package/pkg-generic.mk` 中：

```make
ifeq ($($(2)_KCONFIG_VAR),y)
...
PACKAGES += $(1)
endif
```

- 对 target 包，`_KCONFIG_VAR` 通常是 `BR2_PACKAGE_<NAME>`。
- 对 host 包，通常是 `BR2_PACKAGE_HOST_<NAME>`。
- 对 U-Boot，是 `BR2_TARGET_UBOOT`。
- 对 Kernel，是 `BR2_LINUX_KERNEL`。

`fs/common.mk` 中：

```make
ifeq ($(BR2_TARGET_ROOTFS_$(2)),y)
TARGETS_ROOTFS += rootfs-$(1)
PACKAGES += $(filter-out rootfs-%,$(ROOTFS_$(2)_FINAL_RECURSIVE_DEPENDENCIES))
endif
```

因此：

```text
PACKAGES         = 所有已启用的 target/host/boot/kernel 包
TARGETS_ROOTFS   = 所有已启用的文件系统镜像目标，例如 rootfs-ext2、rootfs-tar、rootfs-cpio
```

---

## 3. 顶层依赖关系

定义在 `Makefile`：

```make
world: target-post-image                                   # Makefile:624

target-post-image: $(TARGETS_ROOTFS) target-finalize staging-finalize
                                                           # Makefile:860

$(TARGETS_ROOTFS): target-finalize                         # Makefile:751

target-finalize: $(PACKAGES) $(TARGET_DIR) host-finalize   # Makefile:769

host-finalize: $(PACKAGES) $(HOST_DIR) $(HOST_DIR_SYMLINK) # Makefile:761
```

整体依赖图：

```text
world
└── target-post-image
    ├── $(TARGETS_ROOTFS)
    │   └── rootfs-<type>
    │       ├── rootfs-common
    │       │   ├── host-fakeroot
    │       │   ├── host-makedevs
    │       │   ├── host-mkpasswd
    │       │   └── target-finalize
    │       ├── host-<fs tools>       # ext2: host-e2fsprogs
    │       └── fs/<type> 的生成命令
    ├── target-finalize
    │   ├── $(PACKAGES)               # 所有已启用包
    │   ├── target 目录
    │   └── host-finalize
    └── staging-finalize
```

关键结论：

1. 所有已启用的包（包括 U-Boot、Kernel、target 包、被选中的 host 包）都属于 `PACKAGES`。
2. `target-finalize` 要等 `PACKAGES` 全部完成。
3. `rootfs-<type>` 要等 `rootfs-common`，而 `rootfs-common` 要等 `target-finalize`。
4. 所以 **rootfs 镜像在所有包之后生成**。
5. `target-post-image` 最后执行 post-image 脚本。

例外：initramfs 模式下，Kernel 会在 rootfs-cpio 生成后重新编译一次，见第 8.5 节。

---

## 4. 宿主机程序（Host Programs）

Buildroot 中的 host 程序分四类：

```text
A. 宿主机原生工具       host-xxx，运行在宿主机，产出也用于宿主机
B. 交叉工具链           host-binutils / host-gcc-* / glibc，运行在宿主机，产出目标代码
C. 自动构建工具         host-autoconf / host-cmake / host-meson / host-pkgconf ...
D. rootfs 制作工具      host-fakeroot / host-makedevs / host-e2fsprogs ...
```

### 4.1 宿主机原生工具

这类工具运行在宿主机上，不依赖交叉工具链。

常见包：

| 包 | 用途 |
|---|---|
| `host-skeleton` | 创建 `output/host` 基本目录结构 |
| `host-ccache` | 编译缓存（`BR2_CCACHE=y` 时所有包依赖它） |
| `host-tar` / `host-xz` / `host-lzip` | 解压源码（宿主机工具不满足时构建） |
| `host-fakedate` | 可复现构建（`BR2_REPRODUCIBLE=y`） |
| `host-pkgconf` | pkg-config 替代 |
| `host-m4` | autoconf/bison/gmp 等的前置 |
| `host-autoconf` | 生成 configure 脚本 |
| `host-automake` | 生成 Makefile.in |
| `host-libtool` | 生成 libtool |
| `host-cmake` | CMake 构建系统 |
| `host-meson` / `host-ninja` | Meson/Ninja 构建系统 |
| `host-python3` | Python 构建/脚本 |
| `host-perl` | Perl 包/脚本 |
| `host-bison` / `host-flex` | 语法/词法分析器 |
| `host-gettext` / `host-intltool` | 国际化 |
| `host-swig` | SWIG 绑定 |
| `host-openssl` | 签名/加密工具 |
| `host-elfutils` / `host-pahole` | 内核 BTF/ELF 处理 |
| `host-kmod` | 内核模块工具（depmod 等） |
| `host-dtc` | 设备树编译器 |
| `host-uboot-tools` | mkimage 等 U-Boot 工具 |
| `host-e2fsprogs` | mke2fs / e2fsck / resize2fs |
| `host-fakeroot` | rootfs 打包时模拟 root 权限 |
| `host-makedevs` | 根据设备表创建设备节点 |
| `host-mkpasswd` | 生成 root 密码哈希 |
| `host-genimage` | 生成磁盘/整机镜像 |
| `host-mtd` | mkfs.jffs2 / ubinize 等 |
| `host-squashfs` | mksquashfs |
| `host-cpio` | cpio 归档 |
| `host-dosfstools` / `host-mtools` | FAT 文件系统工具 |
| `host-lz4` / `host-lzop` / `host-lzma` / `host-xz` / `host-zstd` | 压缩工具 |

这些包**不是一次性全部构建**，而是被其他包或文件系统镜像按需拉入。

### 4.2 交叉工具链

Buildroot 支持两种工具链：

```text
BR2_TOOLCHAIN_BUILDROOT   # Buildroot 自己从头构建（当前工程使用）
BR2_TOOLCHAIN_EXTERNAL    # 使用外部预编译工具链
```

#### 内部工具链（Buildroot toolchain）

入口：

- `toolchain/Config.in`
- `toolchain/toolchain-buildroot/Config.in`
- `toolchain/toolchain-buildroot/toolchain-buildroot.mk`

依赖链：

```text
host-m4
  └── host-gmp
        ├── host-mpfr
        └── host-mpc
host-binutils
host-gcc-initial
linux-headers
glibc
host-gcc-final
toolchain-buildroot
toolchain
```

具体关系：

| 包 | 依赖 | 定义 |
|---|---|---|
| `host-gmp` | `host-m4` | `package/gmp/gmp.mk` |
| `host-mpfr` | `host-gmp` | `package/mpfr/mpfr.mk` |
| `host-mpc` | `host-gmp`、`host-mpfr` | `package/mpc/mpc.mk` |
| `host-isl` | `host-gmp`（仅 `BR2_GCC_ENABLE_GRAPHITE=y`） | `package/isl/isl.mk` |
| `host-binutils` | 一般无交叉依赖；从 git 构建时需要 `host-flex`/`host-bison` | `package/binutils/binutils.mk` |
| `host-gcc-initial` | `host-binutils`、`host-gmp`、`host-mpc`、`host-mpfr` | `package/gcc/gcc-initial/gcc-initial.mk` |
| `linux-headers` | `skeleton`、`host-skeleton`、`host-ccache`；设置 `ADD_TOOLCHAIN_DEPENDENCY=NO` | `package/linux-headers/linux-headers.mk` |
| `glibc` | `host-gcc-initial`、`linux-headers`、`host-bison`、`host-gawk` | `package/glibc/glibc.mk` |
| `host-gcc-final` | `host-binutils`、`host-gmp`、`host-mpc`、`host-mpfr`、`glibc` | `package/gcc/gcc-final/gcc-final.mk` |
| `toolchain-buildroot` | `host-gcc-final` | `toolchain/toolchain-buildroot/toolchain-buildroot.mk` |
| `toolchain` | `toolchain-buildroot` | `toolchain/toolchain/toolchain.mk` |

产物：

```text
output/host/bin/aarch64-buildroot-linux-gnu-gcc
output/host/bin/aarch64-buildroot-linux-gnu-ld
output/host/aarch64-buildroot-linux-gnu/
output/host/lib/gcc/...
output/staging/usr/include/
output/staging/usr/lib/
```

`toolchain/toolchain-wrapper.c` 会生成 `toolchain-wrapper`，对交叉 gcc 进行包装，处理 sysroot、rpath、ccache 等。

#### 外部工具链

- 入口：`toolchain/toolchain-external/`
- 不从头编译 binutils/gcc/glibc，而是使用预编译工具链。
- 仍然会检查、复制/链接到 `output/host`，并生成 sysroot。
- 相关逻辑：`toolchain/helpers.mk`、`toolchain/toolchain-external/pkg-toolchain-external.mk`。

### 4.3 自动构建工具

这类工具由包基础设施按需加入依赖：

| 构建系统 | 文件 | 自动加入的 host 工具 |
|---|---|---|
| Autotools | `package/pkg-autotools.mk` | `host-autoconf`、`host-automake`、`host-libtool`（`AUTORECONF=YES` 时） |
| CMake | `package/pkg-cmake.mk` | `host-cmake`、`host-ninja` |
| Meson | `package/pkg-meson.mk` | `host-meson`、`host-ninja` |
| Kconfig | `package/pkg-kconfig.mk` | 按项目需要加入 `host-flex`、`host-bison`、`toolchain` 等 |
| Python | `package/pkg-python.mk` | `host-python3`、`host-python-setuptools` 等 |
| Perl | `package/pkg-perl.mk` | `host-perl` 等 |
| Golang | `package/pkg-golang.mk` | `host-go` 等 |
| QMake | `package/pkg-qmake.mk` | Qt host 工具 |
| Waf | `package/pkg-waf.mk` | `host-python3` 等 |
| Rebar | `package/pkg-rebar.mk` | Erlang 工具 |
| LuaRocks | `package/pkg-luarocks.mk` | Lua 工具 |
| Kernel module | `package/pkg-kernel-module.mk` | 内核头文件/工具 |

例如 `pkg-autotools.mk`：

```make
ifeq ($($(2)_AUTORECONF),YES)
$(2)_DEPENDENCIES += host-automake host-autoconf host-libtool
endif
```

`pkg-kconfig.mk`：

```make
$(2)_DEPENDENCIES += $($(2)_KCONFIG_DEPENDENCIES)
```

### 4.4 rootfs 制作工具

这些工具只在生成 rootfs 镜像时需要：

| 工具 | 用途 | 依赖来源 |
|---|---|---|
| `host-fakeroot` | 在非 root 环境下模拟 root 权限 | `fs/common.mk` |
| `host-makedevs` | 根据 device table 创建设备节点 | `fs/common.mk` |
| `host-mkpasswd` | 生成密码哈希 | `fs/common.mk` / `system/Config.in` |
| `host-e2fsprogs` | `mke2fs`、`e2fsck`、`resize2fs` | `fs/ext2/ext2.mk` |
| `host-mtd` | JFFS2/UBI/UBIFS | `fs/jffs2`、`fs/ubi`、`fs/ubifs` |
| `host-squashfs` | `mksquashfs` | `fs/squashfs` |
| `host-cpio` | cpio 归档 | `fs/cpio` |
| `host-genimage` | 生成磁盘/整机镜像 | `BR2_ROOTFS_POST_IMAGE_SCRIPT` + `support/scripts/genimage.sh` |
| `host-dosfstools` | FAT 文件系统 | `fs/vfat` 等 |
| `host-mtools` | FAT 文件复制 | `fs/vfat` 等 |
| `host-lz4` / `host-lzop` / `host-lzma` / `host-xz` / `host-zstd` | 镜像压缩 | 各 `fs/*/Config.in` 的压缩选项 |

### 4.5 宿主机程序的构建顺序

严格依赖顺序（不是实际并行启动顺序）：

```text
host-skeleton
host-ccache                 (BR2_CCACHE=y)
host-tar / host-xz / host-lzip   (按宿主机工具与源码格式)
host-m4
host-gmp                    (host-m4)
host-mpfr                   (host-gmp)
host-mpc                    (host-gmp + host-mpfr)
host-binutils
host-gcc-initial            (host-binutils + host-gmp + host-mpc + host-mpfr)
host-bison                  (host-m4)
host-gawk
linux-headers
glibc                       (host-gcc-initial + linux-headers + host-bison + host-gawk)
host-gcc-final              (host-binutils + host-gmp + host-mpc + host-mpfr + glibc)
toolchain-buildroot
toolchain

host-pkgconf
host-libtool                (host-m4)
host-autoconf               (host-m4 + host-libtool)
host-automake               (host-autoconf)
host-zlib -> host-libzlib   (按需)
host-util-linux             (host-pkgconf + host-autoconf/automake/libtool + host-zlib)
host-e2fsprogs              (host-pkgconf + host-util-linux)
host-mkpasswd
host-fakeroot
host-makedevs
```

注意：

- `host-skeleton`、`host-ccache` 是几乎所有包的前置。
- `host-m4/gmp/mpfr/mpc/binutils/gcc-*` 属于工具链分支。
- `host-pkgconf`、`host-util-linux`、`host-e2fsprogs`、`host-fakeroot` 等属于 rootfs 工具分支，可以和工具链并行。
- `host-autoconf/automake/libtool` 只有在包设置 `AUTORECONF=YES` 时才会被拉入。

---

## 5. 目标板程序（Target Packages）

### 5.1 每个包的六个阶段

`package/pkg-generic.mk` 定义：

```text
source / download
      ↓
extract
      ↓
patch
      ↓
configure
      ↓
build
      ↓
install
  ├── install-staging     # 安装到 output/staging
  ├── install-target      # 安装到 output/target
  ├── install-images      # 安装到 output/images
  └── install-host        # 安装到 output/host（host 包）
```

对应 stamp：

```text
.stamp_downloaded
.stamp_extracted
.stamp_patched
.stamp_configured
.stamp_built
.stamp_installed
.stamp_target_installed
.stamp_staging_installed
.stamp_images_installed
.stamp_host_installed
```

关键 Makefile 规则：

```make
$(1)-install:        $($(2)_TARGET_INSTALL)
$($(2)_TARGET_INSTALL): $($(2)_TARGET_BUILD)

$($(2)_TARGET_BUILD):   $($(2)_TARGET_CONFIGURE)
$($(2)_TARGET_CONFIGURE): | $($(2)_FINAL_DEPENDENCIES)
$($(2)_TARGET_CONFIGURE): $($(2)_TARGET_PATCH)
$($(2)_TARGET_PATCH):   $($(2)_TARGET_EXTRACT)
$($(2)_TARGET_EXTRACT): $($(2)_TARGET_SOURCE)
```

其中 `FINAL_DEPENDENCIES` 是 order-only 依赖：依赖包先构建完成，但不会因为时间戳变化而反复触发 configure。

### 5.2 staging / target / host / images

| 安装位置 | 变量 | 用途 |
|---|---|---|
| `output/host` | `HOST_DIR` | 宿主机工具、交叉工具链 |
| `output/staging` | `STAGING_DIR` | 目标 sysroot：头文件、库、pkg-config，供交叉编译 |
| `output/target` | `TARGET_DIR` | 目标 rootfs 目录树 |
| `output/images` | `BINARIES_DIR` | 最终 kernel/dtb/u-boot/rootfs 镜像 |

一个库包通常：

```make
FOO_INSTALL_STAGING = YES
FOO_INSTALL_TARGET = YES
```

一个纯工具包可能只装 target；一个 host 包只装 host。

### 5.3 目标包依赖规则

`package/pkg-generic.mk` 会自动加：

| 自动依赖 | 条件 | 位置 |
|---|---|---|
| `skeleton` | target 包且 `ADD_SKELETON_DEPENDENCY=YES` | `pkg-generic.mk:808-810` |
| `toolchain` | target 包且 `ADD_TOOLCHAIN_DEPENDENCY=YES` | `pkg-generic.mk:811-813` |
| `host-skeleton` | 几乎所有包 | `pkg-generic.mk:817` |
| `host-ccache` | `BR2_CCACHE=y` | `pkg-generic.mk:836-839` |
| `host-tar` | 宿主机 tar 不满足要求 | `pkg-generic.mk:820-827` |
| `host-xz` / `host-lzip` | 解压对应格式需要 | `pkg-generic.mk:829-834` |
| `host-fakedate` | `BR2_REPRODUCIBLE=y` | `pkg-generic.mk:842-845` |

包自己声明的依赖：

```make
FOO_DEPENDENCIES = bar baz
HOST_FOO_DEPENDENCIES = host-pkgconf host-zlib
```

举例：

```make
# busybox
BUSYBOX_DEPENDENCIES = ... host-pkgconf ...

# e2fsprogs
E2FSPROGS_DEPENDENCIES = host-pkgconf util-linux
HOST_E2FSPROGS_DEPENDENCIES = host-pkgconf host-util-linux

# util-linux
HOST_UTIL_LINUX_DEPENDENCIES = host-pkgconf
# UTIL_LINUX_AUTORECONF = YES 时还会自动加 host-autoconf/automake/libtool
```

### 5.4 目标包的典型构建系统

| 类型 | 文件 | 典型流程 |
|---|---|---|
| Autotools | `pkg-autotools.mk` | `./configure` → `make` → `make install` |
| CMake | `pkg-cmake.mk` | `cmake` → `ninja/make` → `install` |
| Meson | `pkg-meson.mk` | `meson` → `ninja` → `install` |
| Kconfig | `pkg-kconfig.mk` | `make <defconfig>` → `make` → `install` |
| Python | `pkg-python.mk` | `setup.py` / `pip` |
| Perl | `pkg-perl.mk` | `Makefile.PL` |
| Golang | `pkg-golang.mk` | `go build` |
| QMake | `pkg-qmake.mk` | `qmake` → `make` |
| Kernel module | `pkg-kernel-module.mk` | 编译外部内核模块 |
| 虚拟包 | `pkg-virtual.mk` | 只定义 provider 关系，不实际构建 |

虚拟包例子：

- `skeleton`：provider 是 `skeleton-init-sysv`
- `toolchain`：provider 是 `toolchain-buildroot` 或 `toolchain-external`
- `zlib` / `host-zlib`：provider 是 `libzlib` / `host-libzlib`

---

## 6. rootfs 目录构造与打包

### 6.1 skeleton 和 init

目标 rootfs 的目录结构不是最后才创建，而是由 skeleton 包先建立：

```text
skeleton-init-common
  └── 安装 system/skeleton 到 output/target
skeleton-init-sysv
  └── 安装 /etc/inittab 等 SysV/BusyBox init 文件
skeleton (virtual)
  └── provider = skeleton-init-sysv
initscripts
  └── 安装 /etc/init.d/rcS、rcK 等
busybox
  └── 安装 /bin/busybox 及 applet 符号链接
```

依赖关系：

```text
skeleton-init-common
        │
        ▼
skeleton-init-sysv      (DEPENDENCIES = skeleton-init-common)
        │
        ▼
skeleton (virtual)
        │
        ├── busybox
        └── initscripts
```

`skeleton-init-common` 和 `skeleton-init-sysv` 设置了：

```make
ADD_TOOLCHAIN_DEPENDENCY = NO
ADD_SKELETON_DEPENDENCY = NO
```

因此它们可以在工具链完成前构建。

### 6.2 target-finalize

`target-finalize` 在 `Makefile` 中：

```make
target-finalize: $(PACKAGES) $(TARGET_DIR) host-finalize
```

主要工作：

1. 等待所有 `PACKAGES` 完成。
2. 执行各包的 `TARGET_FINALIZE_HOOKS`。
3. 删除文档、man、info、cmake、.la、.a（按配置）。
4. strip 目标二进制。
5. 生成 `/usr/lib/os-release` 和 `/etc/os-release`。
6. `fix-rpath`。
7. 检查 merged /usr。
8. 应用 `BR2_ROOTFS_OVERLAY`（`Makefile:830`）。
9. 执行 `BR2_ROOTFS_POST_BUILD_SCRIPT`（`Makefile:853`）。
10. 内核模块 `depmod`（`LINUX_TARGET_FINALIZE_HOOKS`）。

### 6.3 rootfs-common

`fs/common.mk`：

```make
ROOTFS_COMMON_DEPENDENCIES = \
    host-fakeroot host-makedevs \
    $(BR2_TAR_HOST_DEPENDENCY) \
    $(if $(PACKAGES_USERS)$(ROOTFS_USERS_TABLES),host-mkpasswd)

rootfs-common: $(ROOTFS_COMMON_DEPENDENCIES) target-finalize
```

它生成：

```text
output/buildroot/build/buildroot-fs/full_users_table.txt
output/buildroot/build/buildroot-fs/full_devices_table.txt
```

这些表来自：

- 各包声明的 `USERS` / `PERMISSIONS` / `DEVICES`
- `system/device_table.txt`
- `system/device_table_dev.txt`
- `BR2_ROOTFS_USERS_TABLES`

### 6.4 文件系统镜像生成

以 ext2/3/4 为例，`fs/ext2/ext2.mk`：

```make
ROOTFS_EXT2_DEPENDENCIES = host-e2fsprogs
```

生成流程：

```text
rootfs-common
  │
  ▼
rsync output/target -> output/buildroot/build/buildroot-fs/ext2/target
  │
  ▼
生成 fakeroot 脚本：
  chown -R 0:0
  mkusers  (创建用户/组)
  makedevs (创建设备节点)
  执行 ROOTFS_PRE_CMD_HOOKS
  执行 BR2_ROOTFS_POST_FAKEROOT_SCRIPT
  │
  ▼
fakeroot 执行脚本
  │
  ▼
mkfs.ext4 -d <rootfs 目录> ...
  │
  ▼
resize2fs -M
  │
  ▼
e2fsck -fy
  │
  ▼
output/buildroot/images/rootfs.ext2
（并生成 rootfs.ext4 符号链接）
```

其他文件系统：

| 类型 | 文件 | 依赖/命令 |
|---|---|---|
| tar | `fs/tar/tar.mk` | tar 打包 |
| cpio | `fs/cpio/cpio.mk` | cpio 归档；可作为 initramfs 输入 |
| squashfs | `fs/squashfs/squashfs.mk` | `mksquashfs` |
| jffs2 | `fs/jffs2/jffs2.mk` | `mkfs.jffs2` |
| ubifs | `fs/ubifs/ubifs.mk` | `mkfs.ubifs` + `ubinize` |
| erofs | `fs/erofs/erofs.mk` | `mkfs.erofs` |
| f2fs | `fs/f2fs/f2fs.mk` | `mkfs.f2fs` |
| initramfs | `fs/initramfs/initramfs.mk` | 触发 kernel 重新编译 |

### 6.5 post-image

`Makefile`：

```make
target-post-image: $(TARGETS_ROOTFS) target-finalize staging-finalize
    ...
    $(foreach s, $(call qstrip,$(BR2_ROOTFS_POST_IMAGE_SCRIPT)), \
        $(EXTRA_ENV) $(s) $(BINARIES_DIR) ...)
```

用途：

- 生成 SD 卡/eMMC 整盘镜像
- 生成 Rockchip `update.img`（如果脚本实现了）
- 拷贝/重命名最终产物
- 计算校验和

典型做法：

```bash
BR2_ROOTFS_POST_IMAGE_SCRIPT="support/scripts/genimage.sh"
BR2_ROOTFS_POST_SCRIPT_ARGS="-c board/<vendor>/<board>/genimage.cfg"
```

`genimage.cfg` 描述分区表、每个分区的镜像来源、偏移等。

---

## 7. U-Boot 镜像

### 7.1 配置入口

```text
Config.in
  └── boot/Config.in
        └── boot/uboot/Config.in
              └── BR2_TARGET_UBOOT=y
```

关键配置：

- `BR2_TARGET_UBOOT_BOARD_DEFCONFIG`
- `BR2_TARGET_UBOOT_CUSTOM_CONFIG_FILE`
- `BR2_TARGET_UBOOT_CONFIG_FRAGMENT_FILES`
- `BR2_TARGET_UBOOT_FORMAT_*`（bin/img/itb/dtb-img/...）
- `BR2_TARGET_UBOOT_SPL`
- `BR2_TARGET_UBOOT_NEEDS_ATF_BL31`
- `BR2_TARGET_UBOOT_NEEDS_OPENSBI`
- `BR2_TARGET_UBOOT_NEEDS_DTC`
- `BR2_TARGET_UBOOT_NEEDS_PYTHON3`
- `BR2_TARGET_UBOOT_NEEDS_PYLIBFDT`
- `BR2_TARGET_UBOOT_NEEDS_PYELFTOOLS`
- `BR2_TARGET_UBOOT_NEEDS_OPENSSL`
- `BR2_TARGET_UBOOT_NEEDS_LZOP`

### 7.2 构建逻辑

`boot/uboot/uboot.mk`：

```make
UBOOT_INSTALL_IMAGES = YES
UBOOT_DEPENDENCIES = host-pkgconf $(BR2_MAKE_HOST_DEPENDENCY)
```

- 下载 U-Boot 源码。
- 执行 `<board>_defconfig` 或使用自定义配置。
- 使用交叉工具链编译：

```make
UBOOT_MAKE_OPTS += \
    CROSS_COMPILE="$(TARGET_CROSS)" \
    ARCH=$(UBOOT_ARCH) \
    HOSTCC="$(HOSTCC) ..." \
    ...
```

- 安装镜像到 `output/images/`。

### 7.3 依赖

U-Boot 的依赖分几类：

1. **工具链**
   - kconfig 构建方式下，`UBOOT_KCONFIG_DEPENDENCIES += toolchain`。
   - 因此 U-Boot 等待交叉工具链完成。

2. **host 工具**
   - `host-pkgconf`
   - `host-dtc`（`BR2_TARGET_UBOOT_NEEDS_DTC`）
   - `host-python3` / `host-python3-setuptools`（Python 相关）
   - `host-swig`（`BR2_TARGET_UBOOT_NEEDS_SWIG`）
   - `host-python3-pyelftools`（`BR2_TARGET_UBOOT_NEEDS_PYELFTOOLS`）
   - `host-openssl`（签名/FIT）
   - `host-lzop`（SPL LZO）
   - `host-flex` / `host-bison`（legacy 构建或从 git 构建）

3. **固件/安全组件**
   - `arm-trusted-firmware`（`BR2_TARGET_UBOOT_NEEDS_ATF_BL31`）
   - `optee-os`（如果 U-Boot 需要 BL32）
   - `opensbi`（RISC-V）
   - `firmware-imx`（i.MX）

4. **kernel/dtb**
   - Buildroot 主线的 U-Boot 包**默认不依赖 kernel**。
   - 如果要做 FIT/ITB 且包含 kernel/dtb，需要自定义 hook/脚本把 `output/images/Image`、`*.dtb` 引入，并显式加依赖。
   - Rockchip SDK 的 `uboot.img` 是 FIT，包含 trust（ATF + OP-TEE）+ U-Boot + U-Boot DTB，由 `u-boot/make.sh` / `mk-fitimage.sh` 生成，不走 Buildroot 的 U-Boot 包。

### 7.4 产物

典型输出在 `output/images/`：

```text
u-boot.bin
u-boot.img
u-boot-dtb.bin
u-boot-dtb.img
u-boot.itb
spl/u-boot-spl.bin
tpl/u-boot-tpl.bin
```

安装逻辑：

```make
define UBOOT_INSTALL_IMAGES_CMDS
    $(foreach f,$(UBOOT_BINS), cp -dpf $(@D)/$(f) $(BINARIES_DIR)/)
    $(if $(BR2_TARGET_UBOOT_SPL), ...)
endef
```

### 7.5 与 rootfs/kernel 的关系

- U-Boot 本身通常**不依赖 rootfs**。
- U-Boot 可以依赖 kernel/dtb（FIT/ITB、boot script、环境变量中的镜像）。
- U-Boot 和 kernel 都属于 `PACKAGES`，`target-finalize` 会等它们完成。
- rootfs 镜像在 `target-finalize` 之后生成，所以**通常情况下 U-Boot/Kernel 先于 rootfs 镜像完成**。
- 如果 kernel 使用 initramfs，kernel 会在 rootfs-cpio 生成后重新编译（见第 8.5 节），此时顺序会变化。

### 7.6 Rockchip 场景

Rockchip Linux SDK 的 U-Boot 构建不是直接使用 Buildroot 的 `boot/uboot`：

```text
u-boot/make.sh
  -> 生成 MiniLoaderAll.bin（TPL+SPL）
  -> 生成 uboot.img（FIT：trust + u-boot + u-boot dtb）
```

当前工程：

```text
u-boot/uboot.img      # 预编译 FIT
rkbin/MiniLoaderAll.bin
```

它们只在 `scripts/mk-firmware.sh` 中被拷贝到 `output/firmware/`，不经过 Buildroot。

---

## 8. Kernel 镜像

### 8.1 配置入口

```text
Config.in
  └── linux/Config.in
        └── BR2_LINUX_KERNEL=y
```

关键配置：

- `BR2_LINUX_KERNEL_VERSION` / custom tarball / git / local
- `BR2_LINUX_KERNEL_DEFCONFIG` / custom config / fragments
- `BR2_LINUX_KERNEL_DTS_SUPPORT`
- `BR2_LINUX_KERNEL_INTREE_DTS_NAME`
- `BR2_LINUX_KERNEL_CUSTOM_DTS_PATH`
- `BR2_LINUX_KERNEL_IMAGE_NAME`
- `BR2_LINUX_KERNEL_INSTALL_TARGET`
- `BR2_TARGET_ROOTFS_INITRAMFS`

### 8.2 构建逻辑

`linux/linux.mk`：

```make
LINUX_INSTALL_IMAGES = YES
LINUX_DEPENDENCIES = host-kmod
LINUX_KCONFIG_DEPENDENCIES = ...
LINUX_KCONFIG_DEPENDENCIES += toolchain
```

流程：

```text
下载内核源码
  -> 应用 patch
  -> 生成 .config（defconfig + fragments + 自动 fixup）
  -> make <Image/zImage/uImage>
  -> make dtbs（如果启用 DTS）
  -> 安装 Image 和 dtb 到 output/images
  -> 安装 modules 到 output/target/lib/modules
  -> target-finalize 阶段执行 depmod
```

### 8.3 依赖

| 依赖 | 条件 |
|---|---|
| `toolchain` | kconfig 阶段需要交叉编译器 |
| `host-kmod` | 模块/depmod |
| `host-lz4/lzma/lzop/xz/zstd` | 对应内核压缩方式 |
| `host-openssl` | `BR2_LINUX_KERNEL_NEEDS_HOST_OPENSSL` |
| `host-elfutils`、`host-pkgconf` | `BR2_LINUX_KERNEL_NEEDS_HOST_LIBELF` |
| `host-pahole` | `BR2_LINUX_KERNEL_NEEDS_HOST_PAHOLE` / BTF |
| `host-bison`、`host-flex` | kconfig 需要时 |
| `host-uboot-tools` | `BR2_PACKAGE_HOST_UBOOT_TOOLS=y` |
| `intel-microcode`、`linux-firmware`、`firmware-imx`、`wireless-regdb` | `CONFIG_EXTRA_FIRMWARE` 需要时 |

### 8.4 产物

```text
output/images/Image            # arm64 常见
output/images/zImage           # arm 常见
output/images/uImage           # 某些平台
output/images/*.dtb
output/target/lib/modules/<version>/
output/target/boot/...         # 如果 BR2_LINUX_KERNEL_INSTALL_TARGET=y
```

### 8.5 initramfs 的特殊顺序

如果启用：

```kconfig
BR2_TARGET_ROOTFS_INITRAMFS=y
```

Kconfig 阶段会先写入一个**假的** `rootfs.cpio`：

```make
$(if $(BR2_TARGET_ROOTFS_INITRAMFS),
    mkdir -p $(BINARIES_DIR)
    touch $(BINARIES_DIR)/rootfs.cpio
    $(call KCONFIG_SET_OPT,CONFIG_INITRAMFS_SOURCE,"$${BR_BINARIES_DIR}/rootfs.cpio")
    ...)
```

真正的顺序：

```text
target-finalize
  -> rootfs-cpio（生成真正的 rootfs.cpio）
  -> linux-rebuild-with-initramfs
       -> 重新编译 kernel
       -> 把 rootfs.cpio 嵌入 kernel
  -> rootfs-initramfs
```

`fs/initramfs/initramfs.mk`：

```make
rootfs-initramfs: linux-rebuild-with-initramfs
ROOTFS_INITRAMFS_DEPENDENCIES = rootfs-cpio linux
```

`linux/linux.mk`：

```make
linux-rebuild-with-initramfs: ... rootfs-cpio
```

因此 **initramfs 模式下，kernel 会在 rootfs-cpio 之后重建一次**，这是"kernel 在 rootfs 之前构建"的唯一常见例外。

### 8.6 与 rootfs 的关系

- 普通模式：kernel 和 rootfs 相互独立。
- kernel 模块安装到 `output/target/lib/modules`，属于 target 目录的一部分。
- kernel 镜像安装到 `output/images`，不属于 rootfs。
- 如果 `BR2_LINUX_KERNEL_INSTALL_TARGET=y`，kernel 镜像和 dtb 也会被复制到 `output/target/boot`。
- Rockchip 的 `boot.img` 是 FIT：kernel + dtb + resource.img，由 SDK 的 `mk-kernel.sh` / `mk-fitimage.sh` 生成；Buildroot 只负责 `Image` 和 dtb 的话，需要自定义脚本再打包。

---

## 9. 整机镜像

### 9.1 Buildroot 的"整机镜像"

Buildroot 默认在 `output/images/` 生成单体镜像：

```text
Image / zImage / uImage
*.dtb
u-boot.bin / u-boot.img / u-boot.itb
rootfs.ext2 / rootfs.tar / rootfs.cpio / rootfs.squashfs
```

它**不直接生成 Rockchip 的 `update.img`**。

要生成"整盘镜像"（SD/eMMC 镜像），常用：

```kconfig
BR2_ROOTFS_POST_IMAGE_SCRIPT="support/scripts/genimage.sh"
BR2_ROOTFS_POST_SCRIPT_ARGS="-c board/<vendor>/<board>/genimage.cfg"
```

`genimage.cfg` 描述：

```text
分区表
每个分区的起始偏移、大小、镜像文件
bootloader 写入位置
```

`support/scripts/genimage.sh` 调用 `genimage`，从 `output/images` 读取各镜像，生成整盘镜像。

### 9.2 Rockchip 的 update.img

Rockchip 的整机镜像由 Buildroot 之外的脚本完成：

```text
rootfs.img
boot.img
uboot.img
MiniLoaderAll.bin
parameter.txt
misc.img
oem.img
userdata.img
        │
        ▼
package-file
        │
        ▼
afptool -pack ./ update.raw.img
        │
        ▼
rkImageMaker -RK3568 MiniLoaderAll.bin update.raw.img update.img
        │
        ▼
update.img
```

各文件作用：

| 文件 | 作用 |
|---|---|
| `parameter.txt` | GPT 分区表、CMDLINE、rootfs PARTUUID |
| `MiniLoaderAll.bin` | TPL + SPL，上电第一级 loader |
| `uboot.img` | FIT：trust（ATF + OP-TEE）+ U-Boot + U-Boot DTB |
| `boot.img` | FIT：kernel + dtb + resource |
| `rootfs.img` | 根文件系统 ext4 |
| `misc.img` | BCB（Bootloader Control Block），48K 空白或 recovery 命令 |
| `oem.img` | 厂商分区 |
| `userdata.img` | 用户数据分区 |
| `package-file` | 告诉 afptool 每个分区对应哪个文件 |
| `update.img` | 最终可烧录整机镜像 |

### 9.3 本工程的脚本

`scripts/mk-firmware.sh`：

```text
parameter.txt
rkbin/MiniLoaderAll.bin
u-boot/uboot.img
kernel/boot.img
output/buildroot/images/rootfs.ext2 -> rootfs.img
misc.img（48K 空白）
oem.img / userdata.img（空 ext4 占位）
        │
        ▼
output/firmware/
```

`scripts/mk-updateimg.sh`：

```text
output/firmware/*.img
MiniLoaderAll.bin
parameter.txt
        │
        ▼
生成 package-file
        │
        ▼
afptool -pack ./ update.raw.img
        │
        ▼
rkImageMaker -RK3568 MiniLoaderAll.bin update.raw.img update.img
        │
        ▼
output/firmware/update.img
```

`./build.sh all` 的顺序：

```text
./build.sh rootfs       -> Buildroot 生成 rootfs.ext2
./build.sh firmware     -> 组装 output/firmware/
./build.sh updateimg    -> 生成 update.img
```

---

## 10. 完整构建顺序总表

### 10.1 当前 defconfig（仅 rootfs）

当前 `rk3568_ai_camera_defconfig`：

- `BR2_TOOLCHAIN_BUILDROOT_GLIBC=y`
- 没有 `BR2_LINUX_KERNEL`
- 没有 `BR2_TARGET_UBOOT`
- `BR2_TARGET_ROOTFS_EXT2=y`

因此 `./build.sh rootfs` 的顺序是：

```text
1. Kconfig 配置
   └── .config / auto.conf / autoconf.h

2. host 前置
   ├── host-skeleton
   ├── host-ccache
   └── host-tar/xz/lzip（按需）

3. 工具链
   ├── host-m4
   ├── host-gmp / host-mpfr / host-mpc
   ├── host-binutils
   ├── host-gcc-initial
   ├── linux-headers
   ├── host-bison / host-gawk
   ├── glibc
   ├── host-gcc-final
   └── toolchain

4. host rootfs 工具（与工具链并行）
   ├── host-pkgconf
   ├── host-m4 / host-libtool / host-autoconf / host-automake
   ├── host-libzlib（按需）
   ├── host-util-linux
   ├── host-e2fsprogs
   ├── host-mkpasswd
   ├── host-fakeroot
   └── host-makedevs

5. 目标包
   ├── skeleton-init-common
   ├── skeleton-init-sysv
   ├── skeleton (virtual)
   ├── busybox
   └── initscripts

6. target-finalize
   ├── 等待所有 PACKAGES
   ├── strip / 清理
   ├── os-release
   ├── fix-rpath
   ├── overlay
   └── post-build script

7. rootfs-common
   ├── host-fakeroot
   ├── host-makedevs
   ├── host-mkpasswd
   └── 生成 users/devices tables

8. rootfs-ext2
   ├── host-e2fsprogs
   ├── fakeroot 脚本
   ├── mkfs.ext4
   ├── resize2fs -M
   ├── e2fsck -fy
   └── output/images/rootfs.ext2

9. target-post-image
   └── post-image 脚本（如有）
```

### 10.2 全要素（含 U-Boot / Kernel）

如果启用 `BR2_TARGET_UBOOT` 和 `BR2_LINUX_KERNEL`，完整的依赖顺序是：

```text
1. Kconfig 配置
2. host 前置（host-skeleton / host-ccache / host-tar 等）
3. 交叉工具链
   └── host-m4 -> gmp -> mpfr/mpc -> binutils -> gcc-initial
       -> linux-headers -> glibc -> gcc-final -> toolchain
4. host 工具（按需，和工具链并行）
   ├── autoconf/automake/libtool/pkgconf/cmake/meson/...
   ├── host-dtc / host-python3 / host-openssl / host-uboot-tools
   └── rootfs 工具（fakeroot/makedevs/e2fsprogs/...）

5. 安全固件 / Bootloader
   ├── arm-trusted-firmware（如启用）
   ├── optee-os（如启用）
   └── uboot
       ├── 依赖 toolchain
       ├── 依赖 host-dtc / host-python3 / host-openssl / ...
       ├── 可选依赖 ATF/OP-TEE/opensbi
       └── 安装 u-boot.bin / u-boot.img / u-boot.itb / SPL 到 images/

6. Kernel
   ├── 依赖 toolchain（kconfig 用）
   ├── 依赖 host-kmod
   ├── 依赖压缩工具（按配置）
   ├── 依赖 host-openssl/libelf/pahole/bison/flex（按配置）
   ├── 编译 Image/zImage/uImage + dtb
   ├── 安装到 output/images
   └── 安装 modules 到 output/target/lib/modules

7. 目标包
   ├── skeleton 链（可早于工具链）
   ├── busybox / initscripts（依赖 toolchain）
   ├── 其他 BR2_PACKAGE_*（按依赖顺序）
   └── 安装到 output/target / output/staging

8. target-finalize
   ├── 等待 PACKAGES（含 U-Boot、Kernel、target 包）
   ├── strip / 清理 / os-release / fix-rpath
   ├── overlay
   ├── post-build
   └── depmod

9. rootfs 镜像
   ├── rootfs-common（users/devices）
   ├── fs/ext2 或其他 fs
   └── output/images/rootfs.*

10. post-image
    ├── genimage / 自定义脚本
    └── 整盘镜像（如 sdcard.img）

11. Rockchip 整机镜像（Buildroot 之外）
    ├── mk-firmware.sh
    └── mk-updateimg.sh -> update.img
```

initramfs 例外：

```text
target-finalize
  -> rootfs-cpio
  -> linux-rebuild-with-initramfs（重新编译 kernel）
  -> rootfs-initramfs
```

---

## 11. 依赖定义文件索引

| 依赖类型 | 文件 | 说明 |
|---|---|---|
| 顶层 `world` / `target-post-image` / `target-finalize` | `Makefile:624,751,761,769,860` | 构建总入口 |
| 包通用依赖、自动依赖 | `package/pkg-generic.mk:803-869` | skeleton/toolchain/host-skeleton/host-ccache 等 |
| 包注册进 `PACKAGES` | `package/pkg-generic.mk:1277` | Kconfig 变量为 y 才加入 |
| 包构建阶段/stamp | `package/pkg-generic.mk:884-1040` | download/extract/patch/configure/build/install |
| Autotools 依赖 | `package/pkg-autotools.mk:257` | AUTORECONF 时加 host-autoconf/automake/libtool |
| Kconfig 包依赖 | `package/pkg-kconfig.mk:92` | 加 `_KCONFIG_DEPENDENCIES` |
| 虚拟包 provider | `package/pkg-virtual.mk` | skeleton/toolchain/zlib 等 |
| 内部工具链入口 | `toolchain/toolchain-buildroot/toolchain-buildroot.mk:13` | `TOOLCHAIN_BUILDROOT_DEPENDENCIES = host-gcc-final` |
| toolchain 入口 | `toolchain/toolchain/toolchain.mk:8` | `TOOLCHAIN_DEPENDENCIES += toolchain-buildroot` |
| gcc 公共依赖 | `package/gcc/gcc.mk:63-70` | host-binutils/gmp/mpc/mpfr/isl |
| gcc-initial 依赖 | `package/gcc/gcc-initial/gcc-initial.mk:17` | `HOST_GCC_INITIAL_DEPENDENCIES` |
| gcc-final 依赖 | `package/gcc/gcc-final/gcc-final.mk:11-13` | `HOST_GCC_FINAL_DEPENDENCIES` |
| glibc 依赖 | `package/glibc/glibc.mk:32` | host-gcc-initial/linux-headers/host-bison/host-gawk |
| linux-headers | `package/linux-headers/linux-headers.mk:139` | `ADD_TOOLCHAIN_DEPENDENCY=NO` |
| U-Boot 配置 | `boot/uboot/Config.in` | `BR2_TARGET_UBOOT_*` |
| U-Boot 构建/依赖/安装 | `boot/uboot/uboot.mk:17,20,154,355,522` | images、host 工具、ATF/OP-TEE |
| ATF | `boot/arm-trusted-firmware/` | BL31 |
| OP-TEE | `boot/optee-os/` | BL32 |
| Kernel 配置 | `linux/Config.in` | `BR2_LINUX_KERNEL_*` |
| Kernel 构建/依赖/安装 | `linux/linux.mk:75-140,500-565,635-650` | host-kmod、压缩工具、Image/dtb/modules、initramfs |
| rootfs common | `fs/common.mk:39-45,75` | fakeroot/makedevs/mkpasswd/users/devices |
| fs 镜像框架 | `fs/common.mk:100-215` | rootfs-<type> 生成、fakeroot、压缩 |
| ext2/3/4 | `fs/ext2/ext2.mk:36` | host-e2fsprogs、mkfs.ext4 |
| overlay/post-build/post-image | `Makefile:830,853,860` | overlay、post-build、post-image |
| 系统配置/init/skeleton | `system/Config.in`、`system/system.mk`、`system/skeleton/` | 骨架、getty、hostname、init 选择 |
| host 工具检测 | `support/dependencies/dependencies.mk` | host-tar/xz/lzip/faketime 等变量 |
| gnuconfig | `support/gnuconfig/` | config.guess/config.sub |
| genimage | `support/scripts/genimage.sh` | 整盘镜像 |
| Kconfig 工具 | `support/kconfig/` | conf/mconf |
| 顶层 Config.in source 顺序 | `Config.in:88-923` | arch/toolchain/system/linux/package/fs/boot/host |

---

## 12. 观察和调试构建顺序

### 12.1 查看当前配置启用的包

```bash
cd /home/ybf/RK3568_AI_Camera/RK3568_AI_Camera
make -C buildroot O="$PWD/output/buildroot" show-targets
```

输出：

```text
PACKAGES + TARGETS_ROOTFS
```

### 12.2 查看包级拓扑顺序

```bash
make -C buildroot O="$PWD/output/buildroot" show-build-order
```

它递归访问每个包的 `FINAL_ALL_DEPENDENCIES`，然后打印包名，得到拓扑顺序。

### 12.3 查看某个包的直接/递归依赖

```bash
make -C buildroot O="$PWD/output/buildroot" busybox-show-depends
make -C buildroot O="$PWD/output/buildroot" host-gcc-final-show-depends
make -C buildroot O="$PWD/output/buildroot" linux-show-depends
make -C buildroot O="$PWD/output/buildroot" uboot-show-depends

make -C buildroot O="$PWD/output/buildroot" busybox-show-recursive-depends
```

### 12.4 生成依赖图

```bash
# 需要 graphviz
make -C buildroot O="$PWD/output/buildroot" graph-depends
```

输出在 `output/buildroot/graphs/`。

### 12.5 查看实际构建耗时

```bash
cat output/buildroot/build/build-time.log
```

每个包的 configure/build/install 时间都会记录。

### 12.6 查看某个包的状态

```bash
ls output/buildroot/build/busybox-*/
ls output/buildroot/build/busybox-*/.stamp_*
```

### 12.7 常用单包操作

```bash
make -C buildroot O=... busybox-rebuild
make -C buildroot O=... busybox-reconfigure
make -C buildroot O=... busybox-reinstall
make -C buildroot O=... busybox-dirclean
```

---

## 13. 当前工程与本文的对应关系

| 本文描述的通用机制 | 当前工程 |
|---|---|
| Buildroot 顶层 `Makefile` / `Config.in` | `buildroot/Makefile`、`buildroot/Config.in` |
| 外部树 | `br2-external/`（`external.desc`、`Config.in`、`external.mk`、`configs/`、`board/`） |
| defconfig | `br2-external/configs/rk3568_ai_camera_defconfig` |
| `output` | `output/buildroot/` |
| rootfs 镜像 | `output/buildroot/images/rootfs.ext2` |
| U-Boot 镜像 | 预编译 `u-boot/uboot.img`，未启用 `BR2_TARGET_UBOOT` |
| Kernel 镜像 | 预编译 `kernel/boot.img`，未启用 `BR2_LINUX_KERNEL` |
| Loader | 预编译 `rkbin/MiniLoaderAll.bin` |
| 分区表 | `parameter.txt` |
| 整机镜像 | `scripts/mk-firmware.sh` + `scripts/mk-updateimg.sh` -> `output/firmware/update.img` |
| 统一入口 | `build.sh rootfs / firmware / updateimg / all` |

当前 defconfig 的构建范围：

```text
Buildroot 只负责：
  - host 工具
  - 交叉工具链（glibc）
  - busybox
  - skeleton / initscripts
  - rootfs.ext2

不负责：
  - U-Boot
  - Kernel
  - 整机 update.img
```

U-Boot、Kernel、Loader 由预编译资源提供，最终由本工程的打包脚本组装成 `update.img`。
