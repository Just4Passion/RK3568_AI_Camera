# Buildroot 工程介绍与项目移植指南

> 本文基于 `D:\Linux\rk3568_linux_sdk\buildroot` 源码（**Buildroot 2021.11 + Rockchip / 正点原子定制**）阅读整理，目标是回答四个问题：
>
> 1. Buildroot 的作用是什么？
> 2. 它的设计原理是什么？
> 3. 它由哪些部分组成？
> 4. 如何编写、移植属于自己项目的 Buildroot？
>
> 文中所有路径、选项名、脚本行为都对应本 SDK 中的实际源码，而不是通用教程的泛泛描述。
> 构建本身需要在 Linux 环境（Ubuntu/WSL）中执行；Windows 下只用于阅读源码与文档。

---

## 目录

- [1. Buildroot 的作用](#1-buildroot-的作用)
- [2. Buildroot 的设计原理](#2-buildroot-的设计原理)
- [3. Buildroot 的主要组成](#3-buildroot-的主要组成)
- [4. 如何编写 / 移植属于自己项目的 Buildroot](#4-如何编写--移植属于自己项目的-buildroot)
- [5. 参考资料与源码索引](#5-参考资料与源码索引)

---

## 1. Buildroot 的作用

### 1.1 一句话定义

**Buildroot 是一个用 Makefile + Kconfig 驱动的嵌入式 Linux 系统构建框架**：它根据一份配置（defconfig），自动完成软件源码的下载、校验、解压、打补丁、交叉编译、安装和根文件系统打包，最终产出一个可以直接烧录到目标板的系统镜像。

它**不是**一个运行在目标板上的包管理器（这点与 Debian/Ubuntu 的 apt 不同），也**不是**一个发行版；它更像一个“**元构建系统（meta build system）**”——把“从源码到镜像”这一整套流程固化、参数化、可重复化。

Buildroot 的典型产物包括：

| 产物 | 说明 |
|---|---|
| 交叉工具链 | 默认由 Buildroot 自己编译（gcc/binutils/glibc 或 musl/uclibc），也可用外部预编译工具链 |
| 根文件系统 | `rootfs.tar`、`rootfs.ext2/ext4`、`rootfs.squashfs`、`rootfs.cpio.gz` 等 |
| 目标板上的用户态软件 | BusyBox、OpenSSH、Qt、GStreamer、v4l-utils、自研应用…… |
| 可选的内核 / Bootloader | `BR2_LINUX_KERNEL`、`BR2_TARGET_UBOOT` 等（本 SDK 未启用，见 1.3） |
| 可重定位 SDK | `make sdk`，生成可在另一台机器上使用的交叉编译环境 |
| 合规材料 | `make legal-info`，导出许可证、源码清单、manifest |

### 1.2 它解决了哪些问题

| 问题 | 手工构建 | Buildroot 的做法 |
|---|---|---|
| 交叉编译参数 | 每个包自己记 `--host=`、`CC=`、`--sysroot=` | 统一注入 `TARGET_CONFIGURE_OPTS`、toolchain wrapper、sysroot |
| 依赖顺序 | 靠人记“先编 zlib 再编 libpng” | `<PKG>_DEPENDENCIES` 自动求拓扑序 |
| 源码获取与校验 | 手工下载，版本容易漂移 | `<PKG>_SITE` + `.hash` 自动下载/校验，`dl/` 缓存 |
| 补丁管理 | 到处散落 `.patch` | 包目录补丁 + 全局补丁目录 |
| 版本固化 | 靠文档和口头约定 | `defconfig` + 包版本变量，进 Git 即固化 |
| 增量构建 | 难以判断哪些要重编 | `.stamp_*` 时间戳状态机，按步骤增量 |
| 配置界面 | 没有 | `menuconfig` / `nconfig` / `xconfig` |
| 许可证合规 | 手工整理 | 包内 `LICENSE` 元数据 + `legal-info` |
| 板级定制 | 散落的 shell 脚本 | overlay、post-build、post-image、外部树（br2-external） |

### 1.3 Buildroot 在 RK3568 SDK 中的实际角色

这一点非常重要：**在本 SDK 里，Buildroot 只负责构建 rootfs，不负责内核和 U-Boot。**

证据（来自 `output/rockchip_atk_dlrk3568_mini/.config`）：

```text
# BR2_LINUX_KERNEL is not set
# BR2_TARGET_UBOOT is not set
# BR2_TARGET_OPTEE_OS is not set
```

内核由 SDK 的 `kernel/` 目录单独编译（当前为 Linux **5.10.160**），U-Boot 在 `u-boot/`，最终由 `device/rockchip/common/scripts/` 下的脚本打包成 `boot.img`、`rootfs.img` 等。

SDK 的调用链是：

```text
./build.sh rootfs / buildroot
        │
        ▼
device/rockchip/common/scripts/mk-rootfs.sh
        │  RK_BUILDROOT_CFG = 选定的 buildroot defconfig 名
        ▼
device/rockchip/common/scripts/mk-buildroot.sh
        │  设置 O=buildroot/output/$RK_BUILDROOT_CFG
        │  执行 <board>_defconfig，再执行 utils/brmake
        ▼
buildroot/output/<defconfig>/
        ├── build/    host/    target/    images/
        └── images/rootfs.ext2 等
        │
        ▼
SDK 将 images 链接为 output/buildroot，并取 rootfs.ext2 打包为 rootfs.img
```

`mk-buildroot.sh` 的关键行为：

- 用 `make -C buildroot O=output/<board> <board>_defconfig` 生成配置；
- 用 `buildroot/utils/brmake` 构建（带时间戳日志，只显示 `>>>` 进度行）；
- 把 `buildroot/output/<board>/images` 软链接到 SDK 的 `output/buildroot`；
- 将 `rootfs.<fstype>` 交给后续镜像打包流程。

Rockchip 对上游 Buildroot 做的主要改造：

1. **按 defconfig 隔离输出目录**：`output/<board>/`，而不是上游默认的单一 `output/`（见 `Makefile` 第 44 行附近的 `O := ...output/$(DEFCONFIG)`）。
2. **defconfig 支持 `#include` 片段**：`build/parse_defconfig.sh` 会把 `#include "chips/xxx.config"` 展开并 merge，片段放在 `configs/rockchip/chips/`、`configs/rockchip/fs/`。
3. **提供 `make update-defconfig`**：在 `menuconfig` 修改后，把差异写回 defconfig 片段（`build/update_defconfig.sh`）。
4. **提供 `build/envsetup.sh`**：交互式选板，并设置 `bmake`、`bconfig`、`bbuild`、`bdeploy`、`breconfig` 等别名。
5. **升级了部分组件版本**：树内版本号仍是 2021.11，但实际构建的是 GCC 10.4.0、binutils 2.40、glibc 2.37、BusyBox 1.36.0 等较新版本（见 `output/.../build/` 与 `.config`）。

当前 SDK 的 buildroot 配置概况（`rockchip_atk_dlrk3568_mini`）：

| 项目 | 取值 |
|---|---|
| 架构 | `aarch64`，Cortex-A55 |
| 工具链 | Buildroot 内部工具链，glibc |
| GCC | 10.4.0 |
| binutils | 2.40 |
| C++ | 启用（`BR2_TOOLCHAIN_BUILDROOT_CXX=y`） |
| init | BusyBox init |
| 设备节点 | devtmpfs |
| rootfs | ext4（`BR2_TARGET_ROOTFS_EXT2_4=y`，size=`auto`） |
| 主要软件包 | 只有 BusyBox 和默认 skeleton，属于“最小系统”配置 |
| 后处理 | `board/rockchip/common/post-build.sh` |

### 1.4 与其它构建方案的对比

| 方案 | 特点 | 适合场景 |
|---|---|---|
| 手工交叉编译 + 手工打包 | 完全可控，但不可维护、不可复现 | 学习、一次性验证 |
| **Buildroot** | 轻量、Make/Kconfig、编译快、包数量多、定制直接 | 中小型嵌入式产品、SDK 厂商 |
| Yocto / OpenEmbedded | 元数据分层、可扩展性最强、学习曲线陡、构建重 | 大型产品线、长期维护、多硬件形态 |
| OpenWrt | 面向路由器/网络设备，自带 opkg 运行时包管理 | 网络设备 |
| Debian/Ubuntu rootfs | 生态最全、体积大、可控性差 | 原型、算力板 |

对本项目（RK3568 + 定制 rootfs）而言，Buildroot 的“**快、小、直接**”比 Yocto 的“**重、全、分层**”更合适；而 Rockchip 已经把内核/U-Boot 拆出去单独构建，Buildroot 只承担用户态和 rootfs，职责更清晰。

---

## 2. Buildroot 的设计原理

Buildroot 的全部设计可以浓缩成四个关键词：**Kconfig 配置驱动、一切皆包、时间戳状态机、目录隔离**。

### 2.1 配置驱动：Kconfig

Buildroot 复用了 Linux 内核的 Kconfig 体系：

- 所有配置项命名为 `BR2_*`；
- 顶层入口是 `Config.in`，逐级 `source` 子目录的 `Config.in`；
- `make menuconfig` 生成 `.config`；
- `make savedefconfig` 把 `.config` 压缩成“只记录非默认值”的 `defconfig`；
- `make <board>_defconfig` 从 `configs/<board>_defconfig` 还原配置。

顶层 `Config.in` 的组织（本树实际内容）：

```text
arch/Config.in              架构、CPU、ABI、浮点
Build options               下载目录、ccache、优化等级、调试、strip、reproducible
toolchain/Config.in         工具链类型、libc、GCC、内核头文件
system/Config.in            skeleton、init、设备节点、hostname、getty、用户
linux/Config.in             内核（本 SDK 未启用）
package/Config.in           约 2600 个目标软件包（按功能分组）
package/Config.in.host      host 工具包
fs/Config.in                根文件系统格式
boot/Config.in              Bootloader
Config.in.legacy            废弃选项迁移
```

Kconfig 的两种关键语义：

```kconfig
config BR2_PACKAGE_NANO
	bool "nano"
	depends on BR2_USE_WCHAR          # 不满足则整个选项不可见
	select BR2_PACKAGE_NCURSES        # 选中它时强制打开依赖

comment "nano needs a toolchain w/ wchar"
	depends on !BR2_USE_WCHAR         # 不满足时给用户提示
```

这带来的直接好处是：**配置本身就能表达依赖关系**。用户不会选出一个“缺依赖”的组合，包作者也不需要写额外的检查脚本。

Rockchip 在此基础上增加了 `#include` 片段机制：

```text
configs/rockchip_atk_dlrk3568_mini_defconfig
    #include "chips/rk3566_rk3568_aarch64.config"
    #include "fs/e2fs.config"
    ...
configs/rockchip/chips/rk3566_rk3568_aarch64.config
configs/rockchip/fs/e2fs.config
```

`build/parse_defconfig.sh` 会递归展开这些 `#include`，用 `build/merge_config.sh` 合并成临时 `.config`，再交给 `conf --defconfig`。这样板级公共配置（芯片、文件系统）可以复用，而 defconfig 只保留板级差异。

### 2.2 一切皆包：recipe + package infrastructure

在 Buildroot 里，**软件包不是一个二进制，而是一份配方（recipe）**。一个包通常长这样：

```text
package/nano/
├── Config.in          # 在 menuconfig 中的选项
├── nano.mk            # 版本、下载地址、依赖、编译/安装命令
├── nano.hash          # 源码与许可证文件的哈希
└── *.patch            # 可选：补丁
```

一个最小 `.mk` 只需要声明元数据，然后选一种“基础设施”收尾：

```make
NANO_VERSION = 5.9
NANO_SITE = https://www.nano-editor.org/dist/v5
NANO_SOURCE = nano-$(NANO_VERSION).tar.xz
NANO_LICENSE = GPL-3.0+
NANO_LICENSE_FILES = COPYING
NANO_DEPENDENCIES = ncurses

$(eval $(autotools-package))
```

`$(eval $(autotools-package))` 这一行会在 make 展开时**生成一整套目标**：下载、解压、打补丁、configure、build、install staging、install target、清理、rebuild、reconfigure…… 包作者不需要自己写这些。

本树提供的构建基础设施（`package/pkg-*.mk`）：

| 基础设施 | 入口 | 适用 |
|---|---|---|
| generic | `$(eval $(generic-package))` | 自定义构建系统、Makefile、脚本 |
| autotools | `$(eval $(autotools-package))` | `configure` + `make` |
| cmake | `$(eval $(cmake-package))` | CMake 工程 |
| meson | `$(eval $(meson-package))` | Meson/Ninja 工程 |
| python | `$(eval $(python-package))` | Python 模块 |
| perl | `$(eval $(perl-package))` | Perl 模块 |
| golang | `$(eval $(golang-package))` | Go 程序 |
| qmake | `$(eval $(qmake-package))` | Qt 工程 |
| waf | `$(eval $(waf-package))` | waf 工程 |
| luarocks | `$(eval $(luarocks-package))` | Lua 模块 |
| rebar | `$(eval $(rebar-package))` | Erlang |
| kconfig | `$(eval $(kconfig-package))` | 自身也用 Kconfig 的包（如 BusyBox、内核） |
| kernel-module | `$(eval $(kernel-module))` | 树外内核模块 |
| virtual | `$(eval $(virtual-package))` | 提供可替换实现（如 openssl/libressl） |

`host-` 前缀用于构建“在主机上运行”的工具，例如 `host-pkgconf`、`host-cmake`；`<PKG>_DEPENDENCIES = host-pkgconf` 表示编译该包前需要主机上的 pkg-config。

### 2.3 时间戳状态机：增量构建的核心

每个包在 `output/<board>/build/<pkg>-<version>/` 下都有自己的源码目录，构建过程被拆成一串**有序步骤**，每一步成功后生成一个 `.stamp_*` 文件：

```text
download  →  .stamp_downloaded
extract   →  .stamp_extracted
patch     →  .stamp_patched
configure →  .stamp_configured
build     →  .stamp_built
install staging → .stamp_staging_installed
install target  → .stamp_target_installed
install images  → .stamp_images_installed
```

下次执行 make 时，只要依赖没有更新、stamp 还在，这一步就会被跳过。这就是 Buildroot 能“改一个包只重编一个包”的原因。

对应源码：`package/pkg-generic.mk` 第 202 行起定义了 `$(BUILD_DIR)/%/.stamp_downloaded`、`.stamp_extracted`、`.stamp_patched`……；第 546 行的 `inner-generic-package` 宏把包变量展开成具体规则。

常用的单包操作就是围绕这些 stamp 做的：

```bash
make <pkg>-rebuild       # 从 build 步骤重来（保留 configure 结果）
make <pkg>-reconfigure   # 从 configure 步骤重来
make <pkg>-reinstall     # 只重跑安装
make <pkg>-dirclean      # 删掉该包 build 目录
make <pkg>-extract       # 只解压
make <pkg>-patch         # 只打补丁
```

### 2.4 三份安装目录：host / staging / target

交叉编译最容易搞混的是“装到哪里”。Buildroot 明确区分三份目录：

| 目录 | 变量 | 内容 | 谁使用 |
|---|---|---|---|
| host | `$(HOST_DIR)` = `output/<board>/host` | 在**主机上运行**的工具：交叉 gcc、cmake、pkg-config、makedevs 等 | 构建过程 |
| staging | `$(STAGING_DIR)` = `host/<tuple>/sysroot` | 目标架构的**头文件和库**，供其它包编译时链接 | 构建过程 |
| target | `$(TARGET_DIR)` = `output/<board>/target` | 最终 rootfs 的目录树 | 打包成镜像 |

关键点：

- `TARGET_DIR` 在打包前**不是一个可启动的 rootfs**，里面有一个 `THIS_IS_NOT_YOUR_ROOT_FILESYSTEM` 标记文件；
- 库包的 `.mk` 通常设置 `<PKG>_INSTALL_STAGING = YES`，把头文件/`.so` 装进 staging，供下游包编译；
- 可执行程序一般只装 target（`<PKG>_INSTALL_TARGET_CMDS`）；
- `target-finalize` 阶段会做 strip、删除 `.a`/头文件/man、修复 RPATH、检查二进制架构、生成 `os-release` 等收尾工作（见 `Makefile` 第 756 行以后）。

### 2.5 交叉编译隔离：toolchain wrapper 与 sysroot

Buildroot 不是简单地把 `CC` 换成 `aarch64-linux-gcc`，而是做了几层隔离：

1. **toolchain wrapper**：`toolchain/toolchain-wrapper.c` 编译出的包装器，自动注入 `--sysroot`、`-march`、`-mtune`、`-I`、`-L` 等参数；
2. **TARGET_CONFIGURE_OPTS**：统一提供 `CC`、`CXX`、`CFLAGS`、`LDFLAGS`、`PKG_CONFIG_PATH` 等，autotools/cmake/meson 基础设施会自动使用；
3. **fix-rpath**：`support/scripts/fix-rpath` 在 `target-finalize` 阶段重写 ELF 的 RPATH，避免引用主机构建路径；
4. **check-bin-arch**：检查 target 中的二进制是否真的是目标架构，防止“误装主机程序”；
5. **libtool 修补**：`pkg-autotools.mk` 里的 `LIBTOOL_PATCH_HOOK` 修正 libtool 在交叉编译下的路径问题。

### 2.6 可定制点：不改 Buildroot 也能定制

Buildroot 把“项目定制”设计成一组**钩子与叠加机制**，优先级从低到高：

| 机制 | 作用 | 典型用法 |
|---|---|---|
| `BR2_ROOTFS_OVERLAY` | 把目录内容 rsync 覆盖到 `target/` | 放 `/etc/init.d/S99myapp`、配置文件、固件 |
| `BR2_ROOTFS_POST_BUILD_SCRIPT` | rootfs 生成前执行脚本（参数是 `$TARGET_DIR`） | 改权限、生成配置、删文件 |
| `BR2_ROOTFS_POST_IMAGE_SCRIPT` | 镜像生成后执行脚本（参数是 `$BINARIES_DIR`） | 打包成 `rootfs.img`、加 header、签名 |
| `BR2_GLOBAL_PATCH_DIR` | 给任意包打全局补丁 | 不修改 Buildroot 树就能修第三方包 |
| `BR2_PACKAGE_OVERRIDE_FILE`（默认 `$(CONFIG_DIR)/local.mk`） | `<pkg>_OVERRIDE_SRCDIR` 指向本地源码 | 开发阶段直接编译工作区源码 |
| `BR2_EXTERNAL` | 把包、板级文件、defconfig 放到树外 | 自有项目与 Buildroot 升级解耦 |
| 自定义 skeleton | 替换默认 rootfs 骨架 | 完全控制 `/etc`、目录结构 |

### 2.7 可重复构建与合规

- **哈希校验**：每个包的 `<pkg>.hash` 记录源码包和许可证文件的 sha256；下载后自动校验。
- **固定时间戳**：`BR2_REPRODUCIBLE` 打开后，构建使用 `SOURCE_DATE_EPOCH`，并把 target 文件时间统一，保证两次构建产物一致。
- **离线构建**：`make source` 预先下载所有源码到 `dl/`；之后可用 `make` 离线构建。
- **许可证合规**：`make legal-info` 生成 `legal-info/`，包含 manifest.csv、licenses/、sources/，用于产品合规审查。

### 2.8 一次完整构建的流程

```text
make <board>_defconfig
        │
        ▼
   .config  ──(Kconfig / defconfig / #include 片段)
        │
        ▼
make world
        │
        ├─► 1. 构建工具链（若 BR2_TOOLCHAIN_BUILDROOT=y）
        │        binutils → gcc-initial → glibc/kernel-headers → gcc-final
        │
        ├─► 2. 按依赖拓扑序构建所有选中的包
        │        download → extract → patch → configure
        │        → build → install staging → install target
        │
        ├─► 3. target-finalize
        │        strip / 删 .a 与头文件 / 修 RPATH / 检查架构
        │        / 拷贝 overlay / 执行 post-build 脚本
        │
        ├─► 4. 生成 rootfs 镜像
        │        tar / ext2 / squashfs / cpio ...
        │
        └─► 5. 执行 post-image 脚本
                 （SDK 在此之后把 rootfs.ext2 打包成 rootfs.img）
```

---

## 3. Buildroot 的主要组成

### 3.1 顶层目录一览

| 目录 / 文件 | 作用 | 本树中的实际内容 |
|---|---|---|
| `Makefile` | 总入口：配置目标、构建目标、目录变量、清理 | Buildroot 2021.11，含 Rockchip 的 `O=output/<defconfig>` 改造 |
| `Config.in` | 顶层 Kconfig | 架构、Build options、toolchain、system、linux、package、fs、boot、legacy |
| `Config.in.legacy` | 废弃选项迁移表 | 升级时把旧选项映射到新选项 |
| `arch/` | CPU 架构定义 | `Config.in`、`arch.mk`，定义 `BR2_aarch64`、`BR2_cortex_a55` 等 |
| `toolchain/` | 工具链构建 | 内部工具链（buildroot）与外部工具链（external）两套逻辑 |
| `system/` | 系统骨架与系统级配置 | `skeleton/`、`device_table.txt`、`system.mk`、getty/init 选项 |
| `linux/` | 内核包基础设施 | `linux.mk`、`Config.in`（本 SDK 未启用） |
| `boot/` | Bootloader 包 | U-Boot、ATF、OP-TEE、GRUB、barebox 等（本 SDK 未启用） |
| `package/` | 软件包与包基础设施 | **约 2600 个包目录**，`pkg-*.mk` 是基础设施 |
| `fs/` | 根文件系统格式 | ext2、tar、cpio、squashfs、ubifs、jffs2、erofs、f2fs 等 18 种 |
| `board/` | 板级支持文件 | 本树主要是 `board/rockchip/`（overlay、post-build、busybox 配置） |
| `configs/` | defconfig | **316 个**，其中 `rockchip_*` 是 Rockchip 板级配置 |
| `support/` | 支撑脚本与数据 | `kconfig/`、`scripts/`、`legal-info/`、`dependencies/`、`docker/` |
| `utils/` | 辅助工具 | `brmake`、`check-package`、`genrandconfig` 等 |
| `docs/` | 官方手册 | `docs/manual/*.txt`（AsciiDoc 源） |
| `dl/` | 下载缓存 | 源码 tarball、git 镜像 |
| `output/` | 构建输出 | 按 defconfig 分目录：`output/<board>/` |
| `build/` | **Rockchip 定制脚本** | `envsetup.sh`、`parse_defconfig.sh`、`update_defconfig.sh`、`merge_config.sh`、`brmake` |
| `README.rockchip` | Rockchip 快速上手 | 选板、menuconfig、update-defconfig、bdeploy、breconfig |

### 3.2 Kconfig 菜单树

`make menuconfig` 里看到的一级菜单，与源码是一一对应的：

```text
Target options            → arch/Config.in
    Target Architecture
    Target Binary Format
    Target Architecture Variant
    Target ABI
    Floating point strategy
Build options             → Config.in（下载、ccache、优化、strip、调试、reproducible）
Toolchain                 → toolchain/Config.in
    Toolchain type
    C library
    Kernel Headers
    GCC compiler Version
    Enable C++ support
System configuration      → system/Config.in
    Root FS skeleton
    Init system
    /dev management
    Hostname / Issue / getty / root password
Kernel                    → linux/Config.in（本 SDK 关闭）
Target packages           → package/Config.in
    Hardware Platforms
    Audio and video applications
    Compressors and decompressors
    Debugging, profiling and benchmark
    Development tools
    Filesystem and flash utilities
    Libraries
    Networking applications
    ...
Filesystem images         → fs/Config.in
Bootloaders               → boot/Config.in（本 SDK 关闭）
Host utilities            → package/Config.in.host
Legacy config options     → Config.in.legacy
```

### 3.3 `package/`：软件包与基础设施

`package/` 是本树最大的目录，约 **2600 个条目**。每个包一个子目录，目录内通常有：

```text
package/<name>/
├── Config.in       # menuconfig 选项
├── <name>.mk       # 版本、URL、依赖、构建/安装命令
├── <name>.hash     # 源码与许可证哈希（可选但推荐）
└── *.patch         # 可选补丁
```

包注册方式：

- `package/Config.in` 负责把各包的 `Config.in` 挂到菜单树上；
- `Makefile` 第 564 行 `include $(sort $(wildcard package/*/*.mk))` 自动包含所有**两层**的 `.mk`；
- 更深层级（如 `package/alientek/atk_installs/atk_installs.mk`）需要在中间层写一个聚合 `.mk`：

```make
# package/alientek/alientek.mk
include $(sort $(wildcard package/alientek/*/*.mk))
include $(sort $(wildcard package/alientek/*/*/*.mk))
```

本树中值得参考的真实例子：

| 包 | 基础设施 | 看点 |
|---|---|---|
| `package/nano` | autotools | 根据 `BR2_PACKAGE_NANO_TINY` 动态改 `CONF_OPTS` 和安装命令 |
| `package/wget` | autotools | 根据选中的 TLS/IDN/zlib 库动态追加依赖和 `--with-*` |
| `package/alientek/atk_installs` | generic + `SITE_METHOD=local` | 厂商自定义包，直接从本地目录安装文件到 target/staging |

### 3.4 `fs/`：根文件系统格式

`fs/Config.in` 下每个子目录对应一种镜像格式：

```text
axfs  btrfs  cloop  cpio  cramfs  erofs  ext2  f2fs  initramfs
iso9660  jffs2  oci  romfs  squashfs  tar  ubi  ubifs  yaffs2
```

生成逻辑统一在 `fs/common.mk`：

- 各格式定义 `ROOTFS_<FSTYPE>_CMD`（生成 `$@` 的命令）；
- 可选 `ROOTFS_<FSTYPE>_DEPENDENCIES`、`PRE_GEN_HOOKS`、`POST_GEN_HOOKS`；
- 若配置了 `_GZIP`/`_BZIP2`/`_LZMA`，自动生成压缩版本。

以 ext2/ext4 为例（`fs/ext2/ext2.mk`）：

```make
ROOTFS_EXT2_DEPENDENCIES = host-e2fsprogs
define ROOTFS_EXT2_CMD
	$(HOST_DIR)/sbin/mkfs.ext$(BR2_TARGET_ROOTFS_EXT2_GEN) $(ROOTFS_EXT2_OPTS) $@ ...
endef
```

本树还支持 `BR2_TARGET_ROOTFS_EXT2_SIZE="auto"`（Rockchip 定制），会根据 target 内容自动计算镜像大小；上游 2021.11 通常需要显式写大小。

### 3.5 `toolchain/`：工具链

两种模式：

| 模式 | 选项 | 说明 |
|---|---|---|
| 内部工具链 | `BR2_TOOLCHAIN_BUILDROOT=y` | 由 Buildroot 从源码编译 binutils/gcc/libc，最可控 |
| 外部工具链 | `BR2_TOOLCHAIN_EXTERNAL=y` | 使用预编译工具链（如 Bootlin、Linaro、芯片厂商提供） |

内部工具链的 libc 三选一：

```text
BR2_TOOLCHAIN_BUILDROOT_GLIBC   功能最全，动态库，体积较大（本 SDK 选择）
BR2_TOOLCHAIN_BUILDROOT_MUSL    轻量，静态友好，部分软件兼容性差
BR2_TOOLCHAIN_BUILDROOT_UCLIBC  更轻量，功能更少
```

内核头文件的选择（`package/linux-headers/Config.in.host`）：

- `BR2_KERNEL_HEADERS_AS_KERNEL`：与“正在构建的内核”一致；
- `BR2_KERNEL_HEADERS_5_10` / `5_15` / `6_1`：按系列选；
- `BR2_KERNEL_HEADERS_VERSION`：手填具体版本；
- `BR2_KERNEL_HEADERS_CUSTOM_TARBALL` / `CUSTOM_LOCAL`：自定义 tarball 或本地源码。

**规则：头文件版本必须 ≤ 目标内核版本。** 本 SDK 主配置用 `BR2_LINUX_KERNEL_CUSTOM_LOCAL_LOCATION="$(TOPDIR)/../kernel"`，即直接用 SDK 的 5.10.160 内核源码生成头文件；`rockchip_atk_dlrk3568_mini` 则用了 6.1.14 官方头文件。移植时应统一到目标内核版本。

### 3.6 `system/`：系统骨架与系统级配置

- `system/skeleton/`：默认 rootfs 骨架（`/etc/passwd`、`/etc/group`、`/etc/profile`、目录结构等）；
- `system/device_table.txt`、`device_table_dev.txt`：设备节点表；
- `system/Config.in`：skeleton 选择、init 系统、`/dev` 管理、hostname、issue、getty、root 密码、`BR2_ROOTFS_OVERLAY`、`BR2_ROOTFS_POST_BUILD_SCRIPT`；
- `system/system.mk`：把 skeleton、设备表、用户表安装到 target。

init 系统的主要选择：

```text
BR2_INIT_BUSYBOX    BusyBox init（本 SDK 选择，最轻量）
BR2_INIT_SYSTEMD    systemd（功能全，体积大）
BR2_INIT_NONE       完全自定义 init
```

### 3.7 `board/` 与 `configs/`

`board/` 放板级文件，`configs/` 放 defconfig。两者配合形成“一块板”的完整描述：

```text
board/rockchip/
├── common/
│   ├── base/busybox-min.config      # BusyBox 最小配置
│   ├── base/busybox.fragment        # BusyBox 配置片段
│   ├── overlays/                    # rootfs 叠加层
│   ├── post-build.sh                # rootfs 后处理
│   └── ...
└── rk3566_rk3568/fs-overlay/        # 芯片级 overlay
configs/
├── rockchip_atk_dlrk3568_mini_defconfig
├── rockchip_atk_dlrk3568_defconfig
├── rockchip/chips/rk3566_rk3568_aarch64.config
└── rockchip/fs/e2fs.config
```

一个 defconfig 的实际内容（`rockchip_atk_dlrk3568_mini_defconfig`，94 行）：

```kconfig
#include "chips/rk3566_rk3568_aarch64.config"
#include "fs/e2fs.config"

BR2_TOOLCHAIN_BUILDROOT_GLIBC=y
BR2_TOOLCHAIN_BUILDROOT_CXX=y
BR2_CCACHE=ycat 

BR2_ROOTFS_SKELETON_DEFAULT=y
BR2_ROOTFS_MERGED_USR=y
BR2_INIT_BUSYBOX=y
BR2_ROOTFS_DEVICE_CREATION_DYNAMIC_DEVTMPFS=y
BR2_TARGET_GENERIC_HOSTNAME="ATK-DLRK3568"
BR2_TARGET_GENERIC_GETTY=y
BR2_TARGET_GENERIC_GETTY_PORT="console"

BR2_PACKAGE_BUSYBOX=y
BR2_PACKAGE_BUSYBOX_CONFIG="board/rockchip/common/base/busybox-min.config"
BR2_PACKAGE_BUSYBOX_CONFIG_FRAGMENT_FILES="board/rockchip/common/base/busybox.fragment"

BR2_TARGET_ROOTFS_EXT2=y
BR2_TARGET_ROOTFS_EXT2_4=y
BR2_TARGET_ROOTFS_EXT2_SIZE="auto"
BR2_ROOTFS_POST_BUILD_SCRIPT="board/rockchip/common/post-build.sh"
```

注意：defconfig 里只出现“**与默认值不同**”的选项，所以它很短；`make savedefconfig` 做的就是这件事。

### 3.8 `support/` 与 `utils/`

常用脚本：

| 路径 | 作用 |
|---|---|
| `support/scripts/br2-external` | 解析 `BR2_EXTERNAL` 外部树，生成 `.br2-external.mk` / `.in` |
| `support/scripts/check-bin-arch` | 检查 target 二进制的架构 |
| `support/scripts/fix-rpath` | 修复 ELF 的 RPATH |
| `support/scripts/graph-depends` | 生成包依赖图 |
| `support/scripts/size-stats` | 统计各包占用空间 |
| `support/scripts/pkg-stats` | 生成包状态（版本、CVE、license） |
| `support/scripts/genimage.sh` | 调用 `genimage` 打包磁盘镜像 |
| `support/kconfig/` | 移植自内核的 Kconfig 工具（conf/mconf/nconf） |
| `support/legal-info/` | 许可证清单模板 |
| `utils/brmake` | 带时间戳/日志过滤的 make 包装器（Rockchip SDK 使用） |
| `utils/check-package` | 检查包 recipe 风格 |

### 3.9 Rockchip 定制脚本

| 路径 | 作用 |
|---|---|
| `build/envsetup.sh` | 交互式选板；设置 `BUILDROOT_OUTPUT_DIR`；提供 `bmake`/`bconfig`/`bbuild`/`bdeploy`/`breconfig` 等别名 |
| `build/parse_defconfig.sh` | 展开 defconfig 中的 `#include` 片段并 merge |
| `build/update_defconfig.sh` | 把 menuconfig 的改动写回 defconfig（含片段差分逻辑） |
| `build/merge_config.sh` | 合并多份 Kconfig 片段 |
| `utils/brmake`（上游） | 构建日志包装 |
| `README.rockchip` | Rockchip 的快速上手说明 |

`build/envsetup.sh` 的核心行为（节选）：

```bash
export BUILDROOT_OUTPUT_DIR="$BUILDROOT_DIR/output/$RK_BOARD"
BMAKE="make -C $BUILDROOT_DIR O=$BUILDROOT_OUTPUT_DIR"
${BMAKE} "${RK_BOARD}_defconfig"

alias bmake='make -C "$BUILDROOT_OUTPUT_DIR"'
alias bconfig='bpkg_run configure'
alias bbuild='bpkg_run build'
alias bdeploy='bpkg_run deploy'
alias breconfig='bpkg_run reconfig'
alias brebuild='bpkg_run rebuild'
```

### 3.10 `output/` 目录详解

以 `output/rockchip_atk_dlrk3568_mini/` 为例：

| 路径 | 内容 |
|---|---|
| `.config` | 当前完整配置 |
| `.config.orig` | SDK 构建前保存的原始配置（用于检测配置漂移） |
| `.br2-external.mk` | 外部树解析结果（未使用外部树时为空） |
| `Makefile` | 递归 make 的 stub，指向 Buildroot 源码树 |
| `build/<pkg>-<ver>/` | 每个包的源码、编译产物、`.stamp_*`、`.files-list*.txt` |
| `build/buildroot-config/` | Kconfig 工具（conf/mconf）与自动生成的头文件 |
| `build/buildroot-fs/` | rootfs 公共表（设备表、用户表）与临时文件 |
| `host/` | 主机工具 + 交叉工具链 |
| `host/aarch64-buildroot-linux-gnu/sysroot/` | **staging**：目标头文件与库 |
| `target/` | rootfs 目录树（未打包，含 `THIS_IS_NOT_YOUR_ROOT_FILESYSTEM`） |
| `images/rootfs.ext2` | 最终 ext4 镜像（本配置 43 MB 左右） |
| `images/rootfs.tar` | tar 格式 rootfs |
| `legal-info/` | `make legal-info` 生成 |
| `graphs/` | `make graph-depends` / `graph-build` 生成 |
| `build-time.log` | 各包构建耗时（`graph-build` 用） |
| `per-package/` | `BR2_PER_PACKAGE_DIRECTORIES=y` 时的每包独立 host/target（本配置未启用） |

---

## 4. 如何编写 / 移植属于自己项目的 Buildroot

这一节面向“把 SDK 里的 Buildroot 改成自己的项目”的实际操作。

### 4.0 先选路线：树外（br2-external）还是树内

| 路线 | 做法 | 优点 | 缺点 | 适用 |
|---|---|---|---|---|
| **A. br2-external** | 在 Buildroot 树外建一个目录，放 `external.desc`、`external.mk`、`Config.in`、`configs/`、`board/`、`package/` | 与上游/Buildroot 版本解耦，升级只 merge Buildroot；项目资产集中 | 命令要带 `BR2_EXTERNAL=`（第一次后会被记住） | **新项目首选** |
| B. 树内（Rockchip 风格） | 直接在 `buildroot/board/`、`configs/`、`package/` 里加文件 | 路径短，和 SDK 现有板级配置一致；可直接用 `#include` 片段 | 与 SDK 升级冲突；改动散落 | 维护 SDK fork、必须跟随厂商配置 |

**建议**：如果是“基于 RK3568 SDK 做自己的产品”，用 **A** 放自研包、overlay、post 脚本、defconfig；只在必要时用 B 增加芯片级公共片段。两者可以混用。

### 4.1 路线 A：创建 br2-external 工程

#### 4.1.1 目录结构

```text
myproject/
├── external.desc
├── external.mk
├── Config.in
├── configs/
│   └── rk3568_myboard_defconfig
├── board/
│   └── rk3568_myboard/
│       ├── rootfs-overlay/
│       │   └── etc/
│       │       └── init.d/
│       │           └── S99myapp
│       ├── post-build.sh
│       └── post-image.sh
└── package/
    ├── Config.in
    └── myapp/
        ├── Config.in
        ├── myapp.mk
        └── myapp.hash
```

#### 4.1.2 三个必需文件

```text
# external.desc
name: MYPROJ
desc: My RK3568 product
```

```make
# external.mk
include $(sort $(wildcard $(BR2_EXTERNAL_MYPROJ_PATH)/package/*/*.mk))
```

```kconfig
# Config.in
source "$BR2_EXTERNAL_MYPROJ_PATH/package/Config.in"
```

```kconfig
# package/Config.in
source "$BR2_EXTERNAL_MYPROJ_PATH/package/myapp/Config.in"
```

`name:` 会自动生成变量：

- Kconfig / Makefile / post 脚本中可用 `BR2_EXTERNAL_MYPROJ_PATH`；
- 描述信息在 `make list-defconfigs` 和 menuconfig 中显示。

#### 4.1.3 使用命令

```bash
cd /path/to/buildroot

# 第一次：指定外部树并加载 defconfig
make BR2_EXTERNAL=/path/to/myproject rk3568_myboard_defconfig

# 之后 BR2_EXTERNAL 会记录在 output/<board>/.br2-external.mk，可省略
make menuconfig
make

# 需要切换/追加外部树时
make BR2_EXTERNAL=/path/to/other menuconfig
make BR2_EXTERNAL=            # 清空
```

多个外部树用冒号分隔：`BR2_EXTERNAL=/path/a:/path/b`。

`configs/` 下的 defconfig 会自动出现在 `make list-defconfigs` 的 “External configs” 区域，并支持 `make <name>_defconfig`。

### 4.2 路线 B：在 Rockchip 风格树内添加板级配置

```text
buildroot/
├── board/mycompany/rk3568_myboard/
│   ├── rootfs-overlay/
│   ├── post-build.sh
│   └── busybox.config          # 可选
├── configs/
│   ├── rockchip_rk3568_myboard_defconfig
│   └── rockchip/
│       ├── chips/rk3566_rk3568_aarch64.config   # 复用现有片段
│       └── fs/e2fs.config
└── package/mycompany/
    ├── mycompany.mk
    └── myapp/
        ├── Config.in
        └── myapp.mk
```

defconfig 可以直接复用 Rockchip 的片段：

```kconfig
#include "chips/rk3566_rk3568_aarch64.config"
#include "fs/e2fs.config"

# 板级差异
BR2_TARGET_GENERIC_HOSTNAME="rk3568-myboard"
BR2_PACKAGE_MYAPP=y
BR2_ROOTFS_OVERLAY="board/mycompany/rk3568_myboard/rootfs-overlay"
BR2_ROOTFS_POST_BUILD_SCRIPT="board/mycompany/rk3568_myboard/post-build.sh"
```

构建：

```bash
# 树内 Rockchip 风格的板级配置以 rockchip_ 开头，
# 这样 build/envsetup.sh 和 SDK 的 RK_BUILDROOT_CFG 才能识别到它。
make rockchip_rk3568_myboard_defconfig   # 会经过 parse_defconfig.sh 展开 #include
make menuconfig
make update-defconfig                    # 把改动写回 defconfig（Rockchip 定制）
make                                     # 或 utils/brmake
```

也可以用 SDK 的入口：

```bash
# 在 buildroot/ 下（envsetup 会在 configs/ 中匹配 rockchip_*）
source build/envsetup.sh rk3568_myboard
bmake

# 在 SDK 根目录
./build.sh buildroot-config        # 打开 menuconfig 并自动 update-defconfig
```

### 4.3 从零移植的完整步骤

下面以“RK3568 自定义板 + 自有应用”为例，给出可执行的移植顺序。

#### Step 1：确定架构与 CPU

```kconfig
BR2_aarch64=y
BR2_cortex_a55=y
```

对应 `arch/Config.in`。RK3568 的 CPU 是 4×Cortex-A55，AArch64。

#### Step 2：选择工具链

```kconfig
BR2_TOOLCHAIN_BUILDROOT=y
BR2_TOOLCHAIN_BUILDROOT_GLIBC=y
BR2_TOOLCHAIN_BUILDROOT_CXX=y      # 有 C++ 软件（Qt、v4l-utils 等）时必须
BR2_GCC_VERSION_10_X=y
BR2_KERNEL_HEADERS_5_10=y          # 与目标内核 5.10.160 对齐
```

若使用厂商预编译工具链，则改为 `BR2_TOOLCHAIN_EXTERNAL=y` 并填写路径与前缀。

#### Step 3：选择 init 系统

```kconfig
BR2_INIT_BUSYBOX=y
BR2_SYSTEM_BIN_SH_BUSYBOX=y
```

需要 systemd 的完整服务管理时选 `BR2_INIT_SYSTEMD=y`，但要注意体积和启动时间。

#### Step 4：`/dev` 管理

```kconfig
BR2_ROOTFS_DEVICE_CREATION_DYNAMIC_DEVTMPFS=y
```

要求内核开启 `CONFIG_DEVTMPFS` 和 `CONFIG_DEVTMPFS_MOUNT`（Rockchip 内核通常已开）。另一种是 `STATIC`（静态设备表）或 `DYNAMIC_MDEV`（mdev）。

#### Step 5：内核头文件

见 3.5。原则：**头文件版本 ≤ 目标内核版本**，且尽量与内核源码一致。

本 SDK 的写法可以复用：

```kconfig
BR2_KERNEL_HEADERS_AS_KERNEL=y
BR2_LINUX_KERNEL_CUSTOM_LOCAL=y
BR2_LINUX_KERNEL_CUSTOM_LOCAL_LOCATION="$(TOPDIR)/../kernel"
```

即使 `BR2_LINUX_KERNEL` 不打开，`linux-headers` 也会从该本地内核树生成头文件。

#### Step 6：系统基础配置

```kconfig
BR2_ROOTFS_SKELETON_DEFAULT=y
BR2_ROOTFS_MERGED_USR=y
BR2_TARGET_GENERIC_HOSTNAME="rk3568-myboard"
BR2_TARGET_GENERIC_ISSUE="Welcome to RK3568 MyBoard"
BR2_TARGET_GENERIC_GETTY=y
BR2_TARGET_GENERIC_GETTY_PORT="console"
BR2_TARGET_GENERIC_GETTY_TERM="vt100"
BR2_TARGET_ENABLE_ROOT_LOGIN=y
BR2_TARGET_GENERIC_ROOT_PASSWD="root"
BR2_SYSTEM_DEFAULT_PATH="/bin:/sbin:/usr/bin:/usr/sbin"
```

注意：

- `BR2_TARGET_GENERIC_ROOT_PASSWD` 是明文写进 defconfig 的，量产时建议改用首次启动脚本或只允许串口登录；
- `MERGED_USR=y` 时 `/bin`、`/sbin`、`/lib` 都是指向 `/usr` 的软链接，overlay 里的目录结构必须遵守（Buildroot 会跑 `check-merged-usr.sh` 检查）。

#### Step 7：选择软件包

```kconfig
BR2_PACKAGE_BUSYBOX=y
BR2_PACKAGE_BUSYBOX_CONFIG="board/.../busybox.config"
BR2_PACKAGE_DROPBEAR=y           # 或 openssh
BR2_PACKAGE_LIBV4L=y
BR2_PACKAGE_LIBV4L_UTILS=y         # v4l2-ctl / media-ctl
BR2_PACKAGE_MYAPP=y
```

原则：**只选需要的**。每个包都会带来依赖、体积和攻击面；用 `make graph-depends` 和 `make graph-size` 检查。

#### Step 8：rootfs 类型与大小

```kconfig
BR2_TARGET_ROOTFS_EXT2=y
BR2_TARGET_ROOTFS_EXT2_4=y
BR2_TARGET_ROOTFS_EXT2_SIZE="auto"   # Rockchip 树支持 auto
BR2_TARGET_ROOTFS_TAR=y
```

量产建议：

- RK3568 SDK 常用 ext4；
- 需要只读/压缩时选 squashfs；
- 需要 initramfs 时选 cpio；
- `auto` 省心，但某些打包脚本需要固定大小，按需改为 `512M` 之类。

#### Step 9：rootfs overlay

在 `board/<board>/rootfs-overlay/` 下放文件，目录结构与目标板一致：

```text
rootfs-overlay/
├── etc/
│   ├── init.d/S99myapp
│   └── myapp.conf
└── usr/share/myapp/
    └── resource.bin
```

```kconfig
BR2_ROOTFS_OVERLAY="board/mycompany/rk3568_myboard/rootfs-overlay"
```

overlay 在 `target-finalize` 阶段用 `rsync` 覆盖到 target，**会覆盖同名文件**，适合放配置和启动脚本；不适合放“需要包管理器式增量更新”的内容。

#### Step 10：post-build / post-image 脚本

`post-build.sh`（rootfs 生成前，参数 `$TARGET_DIR`）：

```bash
#!/bin/sh
set -e
TARGET_DIR="$1"

# 示例：确保启动脚本可执行
chmod +x "$TARGET_DIR/etc/init.d/S99myapp"

# 示例：根据板型写入序列号/配置
echo "BOARD=rk3568-myboard" > "$TARGET_DIR/etc/board.conf"
```

```kconfig
BR2_ROOTFS_POST_BUILD_SCRIPT="board/mycompany/rk3568_myboard/post-build.sh"
```

`post-image.sh`（镜像生成后，参数 `$BINARIES_DIR`）：

```bash
#!/bin/sh
set -e
BINARIES_DIR="$1"

# 示例：给 rootfs.ext2 加 Rockchip 头部（具体格式按 SDK 打包脚本）
# ...
```

```kconfig
BR2_ROOTFS_POST_IMAGE_SCRIPT="board/mycompany/rk3568_myboard/post-image.sh"
```

两个脚本都能通过环境变量拿到 `BR2_EXTERNAL_*`、`TARGET_DIR`、`BINARIES_DIR` 等，适合做签名、加 header、生成 `.img`。

#### Step 11：固化配置

```bash
# 通用 Buildroot（树内 Rockchip 风格的配置名以 rockchip_ 开头）
make savedefconfig BR2_DEFCONFIG=configs/rockchip_rk3568_myboard_defconfig

# 若使用 br2-external，则 defconfig 放在外部树，名字不带 rockchip_ 前缀：
#   make savedefconfig BR2_DEFCONFIG=$(BR2_EXTERNAL_MYPROJ_PATH)/configs/rk3568_myboard_defconfig

# Rockchip 树（支持 #include 片段差分）
make update-defconfig

# SDK 方式
./build.sh buildroot-config
```

`savedefconfig` 只保留非默认项，所以生成的文件很短，适合进 Git。**不要提交 `.config`**，它包含主机相关路径和自动生成的选项。

#### Step 12：构建、检查、烧录

```bash
make -j$(nproc)
# 或
utils/brmake -j$(nproc)
```

检查：

```bash
# 镜像类型
file output/<board>/images/rootfs.ext2

# 内容清单
tar tf output/<board>/images/rootfs.tar | head

# 包体积
make graph-size

# 依赖图
make graph-depends

# 许可证
make legal-info
```

在 SDK 中：

```bash
./build.sh buildroot          # 构建 rootfs
./build.sh rootfs             # 构建默认 rootfs（按 RK_ROOTFS_SYSTEM）
ls output/buildroot/          # 指向 buildroot/output/<board>/images
```

最终 `rootfs.ext2` 会被 SDK 打包为 `rootfs.img`，与 `boot.img` 一起烧录。

### 4.4 编写自己的软件包

#### 4.4.1 目录与文件

```text
package/myapp/
├── Config.in
├── myapp.mk
├── myapp.hash          # 若从网络下载源码则必需
└── src/                # 若用本地源码（SITE_METHOD=local）
```

#### 4.4.2 Config.in

```kconfig
config BR2_PACKAGE_MYAPP
	bool "myapp"
	depends on BR2_TOOLCHAIN_HAS_THREADS
	depends on BR2_USE_MMU
	select BR2_PACKAGE_LIBGPIOD
	help
	  My RK3568 application.

	  https://example.com/myapp

comment "myapp needs a toolchain w/ threads"
	depends on !BR2_TOOLCHAIN_HAS_THREADS
```

要点：

- `bool` 表示可选包；`default y` 要慎用；
- `depends on` 表达“不满足就不可见”的硬依赖；
- `select` 用于“我选择了它，就必须打开某个依赖”；
- 给不满足依赖的用户加 `comment`，否则 menuconfig 里会“凭空消失”，很难排查；
- 包名必须与 `.mk` 文件名、目录名一致（`BR2_PACKAGE_MYAPP` ↔ `myapp.mk`）。

#### 4.4.3 方式一：源码在本地（开发阶段最常用）

```make
################################################################################
#
# myapp
#
################################################################################

MYAPP_VERSION = 1.0.0
# 外部树写法；若放在 buildroot/package/ 树内，则改为 $(TOPDIR)/package/myapp/src
MYAPP_SITE = $(BR2_EXTERNAL_MYPROJ_PATH)/package/myapp/src
MYAPP_SITE_METHOD = local
MYAPP_LICENSE = Proprietary
MYAPP_LICENSE_FILES = LICENSE
MYAPP_DEPENDENCIES = libgpiod

define MYAPP_BUILD_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) \
		CC="$(TARGET_CC)" CXX="$(TARGET_CXX)" \
		CFLAGS="$(TARGET_CFLAGS)" LDFLAGS="$(TARGET_LDFLAGS)"
endef

define MYAPP_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/myapp $(TARGET_DIR)/usr/bin/myapp
	$(INSTALL) -D -m 0644 $(@D)/myapp.conf $(TARGET_DIR)/etc/myapp.conf
endef

$(eval $(generic-package))
```

要点：

- `$(@D)` 是该包在 `output/<board>/build/` 下的源码目录；
- `$(TARGET_MAKE_ENV)` 提供交叉编译环境变量；
- `$(TARGET_CC)`、`$(TARGET_CFLAGS)`、`$(TARGET_LDFLAGS)` 由 Buildroot 注入；
- `$(INSTALL)` 是 Buildroot 提供的安全安装命令（自动创建目录、设置权限）；
- 用 `SITE_METHOD=local` 时，Buildroot 会把 `SRC` 目录 **rsync 到** `$(@D)`，原目录不会被修改。

#### 4.4.4 方式二：CMake 工程

```make
MYAPP_VERSION = 1.0.0
# 外部树写法；若放在 buildroot/package/ 树内，则改为 $(TOPDIR)/package/myapp/src
MYAPP_SITE = $(BR2_EXTERNAL_MYPROJ_PATH)/package/myapp/src
MYAPP_SITE_METHOD = local
MYAPP_LICENSE = Proprietary
MYAPP_LICENSE_FILES = LICENSE
MYAPP_DEPENDENCIES = libgpiod
MYAPP_CONF_OPTS = -DBUILD_TESTING=OFF -DMYAPP_WITH_GPIO=ON

$(eval $(cmake-package))
```

`cmake-package` 会自动生成 configure/build/install，并把 `CMAKE_TOOLCHAIN_FILE` 指向 Buildroot 生成的工具链文件。

#### 4.4.5 方式三：从网络下载 tarball

```make
MYAPP_VERSION = 1.2.3
MYAPP_SOURCE = myapp-$(MYAPP_VERSION).tar.gz
MYAPP_SITE = https://example.com/releases
MYAPP_LICENSE = MIT
MYAPP_LICENSE_FILES = COPYING
MYAPP_DEPENDENCIES = host-pkgconf libgpiod

$(eval $(autotools-package))
```

配套 `myapp.hash`：

```text
sha256  0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  myapp-1.2.3.tar.gz
sha256  fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210  COPYING
```

哈希文件格式：`<算法> <哈希> <文件名>`，可选第三列 `none` 表示不校验。`make legal-info` 也会读取它。

#### 4.4.6 需要安装到 staging 的库

如果 myapp 是一个库，别的包编译时要链接它：

```make
MYAPP_INSTALL_STAGING = YES

define MYAPP_INSTALL_STAGING_CMDS
	$(INSTALL) -D -m 0644 $(@D)/libmyapp.so $(STAGING_DIR)/usr/lib/libmyapp.so
	$(INSTALL) -D -m 0644 $(@D)/myapp.h $(STAGING_DIR)/usr/include/myapp.h
endef
```

同时通常还要 `INSTALL_TARGET_CMDS` 把运行时 `.so` 装到 target。

#### 4.4.7 创建用户 / 设备节点 / 权限

```make
MYAPP_USERS = myapp:myapp:1000:1000::/home/myapp:/bin/sh
MYAPP_PERMISSIONS = /usr/bin/myapp f 4755 0 0 - - - - -
MYAPP_DEVICES = /dev/mydev c 660 0 0 240 0 - - -
```

三者分别使用 Buildroot 的 users 表、makedev 权限表/设备表语法：

```text
# makedev 语法（权限表与设备表相同）
<name> <type> <mode> <uid> <gid> <major> <minor> <start> <inc> <count>
# 例：/usr/bin/myapp  f  4755  0  0  -  -  -  -  -
# 例：/dev/mydev      c   660  0  0  240  0  -  -  -
```

最终由 `system/system.mk` 在 target-finalize 阶段通过 `makedevs` 应用。

#### 4.4.8 钩子（hooks）

每个阶段都有 `PRE_*` / `POST_*` 钩子：

```make
# 1. 先定义一个普通变量（名字随意，避免与包自带变量冲突）
define MYAPP_CREATE_CLI_LINK
	ln -sf /usr/bin/myapp $(TARGET_DIR)/usr/bin/myapp-cli
endef

# 2. 再把它追加到对应阶段的 HOOKS 变量
MYAPP_POST_INSTALL_TARGET_HOOKS += MYAPP_CREATE_CLI_LINK
```

常用钩子（`<PKG>` 为包名大写，如 `MYAPP`）：

```text
<PKG>_PRE_DOWNLOAD_HOOKS          <PKG>_POST_DOWNLOAD_HOOKS
<PKG>_PRE_EXTRACT_HOOKS           <PKG>_POST_EXTRACT_HOOKS
<PKG>_PRE_PATCH_HOOKS             <PKG>_POST_PATCH_HOOKS
<PKG>_PRE_CONFIGURE_HOOKS         <PKG>_POST_CONFIGURE_HOOKS
<PKG>_PRE_BUILD_HOOKS             <PKG>_POST_BUILD_HOOKS
<PKG>_PRE_INSTALL_STAGING_HOOKS   <PKG>_POST_INSTALL_STAGING_HOOKS
<PKG>_PRE_INSTALL_TARGET_HOOKS    <PKG>_POST_INSTALL_TARGET_HOOKS
<PKG>_PRE_INSTALL_IMAGES_HOOKS    <PKG>_POST_INSTALL_IMAGES_HOOKS
```

#### 4.4.9 注册包

树内方式：

```kconfig
# package/Config.in 的对应菜单里
source "package/myapp/Config.in"
```

外部树方式：

```kconfig
# myproject/package/Config.in
source "$BR2_EXTERNAL_MYPROJ_PATH/package/myapp/Config.in"
```

`.mk` 文件会被 `external.mk` 或 `package/*/*.mk` 自动包含，不需要手动注册。

#### 4.4.10 构建与验证单个包

```bash
make myapp                 # 构建并安装 myapp 及其依赖
make myapp-rebuild         # 改源码后只重编（保留 configure）
make myapp-reconfigure     # 改了 configure 选项
make myapp-dirclean        # 彻底清理后重来
make myapp-show-depends    # 查看依赖
make myapp-graph-depends   # 依赖图
```

在 SDK 中：

```bash
./build.sh bmake myapp
./build.sh bmake myapp-rebuild
source build/envsetup.sh ...   # 然后 bdeploy myapp / breconfig myapp
```

### 4.5 包基础设施选择速查

| 你的工程 | 选择 |
|---|---|
| `configure` + `Makefile` | `autotools-package` |
| `CMakeLists.txt` | `cmake-package` |
| `meson.build` | `meson-package` |
| 普通 Makefile / 自研构建脚本 | `generic-package` |
| Python `setup.py` / `pyproject.toml` | `python-package` |
| Go `go.mod` | `golang-package` |
| Qt `.pro` | `qmake-package` |
| 内核模块 | `kernel-module` + 包本身 |
| 纯数据/脚本安装 | `generic-package` + `INSTALL_TARGET_CMDS` |
| 需要提供 API 的可替换实现 | `virtual-package` |

### 4.6 常用变量速查

| 变量 | 含义 |
|---|---|
| `<PKG>_VERSION` | 版本（tag、commit、版本号） |
| `<PKG>_SITE` | 下载地址或本地路径 |
| `<PKG>_SITE_METHOD` | `wget`（默认）、`git`、`svn`、`hg`、`local`、`file` 等 |
| `<PKG>_SOURCE` | 源码包文件名（默认 `<pkg>-<version>.tar.gz`） |
| `<PKG>_PATCH` | 额外补丁列表 |
| `<PKG>_DEPENDENCIES` | 依赖包列表（`host-` 前缀表示主机工具） |
| `<PKG>_CONF_OPTS` | 传给 configure/cmake/meson 的选项 |
| `<PKG>_CONF_ENV` | configure 阶段的环境变量 |
| `<PKG>_MAKE_ENV` | build 阶段的环境变量 |
| `<PKG>_INSTALL_STAGING` | 是否安装到 staging（库包设为 `YES`） |
| `<PKG>_INSTALL_TARGET` | 是否安装到 target（默认 `YES`） |
| `<PKG>_INSTALL_IMAGES` | 是否安装到 `images/` |
| `<PKG>_INSTALL_STAGING_CMDS` | 自定义 staging 安装命令 |
| `<PKG>_INSTALL_TARGET_CMDS` | 自定义 target 安装命令 |
| `<PKG>_INSTALL_IMAGES_CMDS` | 自定义 images 安装命令 |
| `<PKG>_LICENSE` | SPDX 许可证表达式（如 `GPL-3.0+`、`MIT`） |
| `<PKG>_LICENSE_FILES` | 许可证文件列表 |
| `<PKG>_REDISTRIBUTE` | 是否允许再分发源码（`YES`/`NO`） |
| `<PKG>_USERS` | 创建用户 |
| `<PKG>_PERMISSIONS` | 文件权限修改 |
| `<PKG>_DEVICES` | 设备节点 |
| `<PKG>_OVERRIDE_SRCDIR` | 用本地源码目录覆盖下载源码 |
| `<PKG>_HELP_CMDS` | `make <pkg>-help` 的自定义帮助 |

### 4.7 修改第三方软件：补丁与本地覆盖

#### 4.7.1 包内补丁

把补丁放进包目录，命名规范：

```text
package/foo/
├── 0001-fix-cross-compile.patch
├── 0002-add-my-board-support.patch
└── ...
```

Buildroot 会按文件名排序自动应用。补丁必须能用 `patch -p1` 应用。

#### 4.7.2 全局补丁目录

不修改包目录，也能给任意包打补丁：

```kconfig
BR2_GLOBAL_PATCH_DIR="board/mycompany/patches"
```

目录结构：

```text
board/mycompany/patches/
├── foo/
│   ├── 0001-common.patch
│   └── 1.2.3/
│       └── 0001-version-specific.patch
└── bar/
    └── 0001-fix.patch
```

应用顺序（见 `Config.in` 第 637 行注释）：

1. 包目录自带的补丁；
2. 全局目录中 `<pkg>/<version>/` 的补丁（若存在）；
3. 否则 `<pkg>/` 的补丁。

#### 4.7.3 开发阶段直接编译工作区源码

创建 `output/<board>/local.mk`（路径由 `BR2_PACKAGE_OVERRIDE_FILE` 决定）：

```make
MYAPP_OVERRIDE_SRCDIR = /home/me/work/myapp
FOO_OVERRIDE_SRCDIR = /home/me/work/foo
```

之后 `make myapp-rebuild` 会先把本地目录 rsync 到 build 目录再编译，省去“改一点、打个补丁、重来”的循环。

注意：

- 只适合开发，不要把 `local.mk` 提交到产品配置；
- rsync 会排除 VCS 目录，但不会自动处理构建产物；
- 源码目录如果有未提交改动，Buildroot 会提示 `WARN: ... is dirty!`。

### 4.8 调试与迭代常用命令

| 命令 | 作用 |
|---|---|
| `make menuconfig` | 配置界面 |
| `make <board>_defconfig` | 加载板级配置 |
| `make savedefconfig` | 导出精简 defconfig |
| `make update-defconfig` | Rockchip：带片段差分写回 |
| `make` / `make world` | 全量构建 |
| `make -j$(nproc)` | 并行构建（未启用 per-package dirs 时顶层并行受限） |
| `make V=1` | 显示完整命令 |
| `make <pkg>` | 构建单包及依赖 |
| `make <pkg>-rebuild` | 从 build 步骤重来 |
| `make <pkg>-reconfigure` | 从 configure 步骤重来 |
| `make <pkg>-reinstall` | 只重装 |
| `make <pkg>-dirclean` | 删除该包 build 目录 |
| `make <pkg>-extract` / `-patch` | 只解压 / 只打补丁 |
| `make <pkg>-show-depends` | 查看依赖 |
| `make <pkg>-graph-depends` | 依赖图 |
| `make graph-depends` | 全局依赖图 |
| `make graph-size` | 包体积统计 |
| `make legal-info` | 许可证清单 |
| `make source` | 预下载全部源码（离线构建） |
| `make sdk` | 生成可重定位 SDK |
| `make list-defconfigs` | 列出所有 defconfig |
| `make clean` / `distclean` | 清理输出 / 连 `.config` 一起清 |
| `make O=/path` | 指定输出目录 |
| `make printvars VARS="FOO_VERSION"` | 打印内部变量 |
| `make show-info` | 输出 JSON 包信息 |

Rockchip 额外入口：

| 命令 | 作用 |
|---|---|
| `source build/envsetup.sh <board>` | 选板、设置输出目录与别名 |
| `bmake` | 在 `output/<board>` 下执行 make |
| `bconfig <pkg>` / `bbuild <pkg>` / `binstall <pkg>` | 分阶段构建 |
| `bdeploy <pkg>` | 通过 adb 部署到设备（README.rockchip） |
| `breconfig <pkg>` / `brebuild <pkg>` | 原地重配 / 重编并部署 |
| `./build.sh buildroot-config` | menuconfig + 自动更新 defconfig |
| `./build.sh bmake <target>` | 通过 SDK 调 buildroot make |
| `./build.sh buildroot` | 构建 rootfs |

### 4.9 RK3568 项目落地示例

假设要基于 `rockchip_atk_dlrk3568_mini` 做一个自己的板子 `rk3568_myboard`，并加入自研程序 `myapp`。

#### 4.9.1 复制并修改 defconfig

```bash
cd buildroot
cp configs/rockchip_atk_dlrk3568_mini_defconfig configs/rockchip_rk3568_myboard_defconfig
```

修改内容（只列差异）：

```kconfig
BR2_TARGET_GENERIC_HOSTNAME="rk3568-myboard"
BR2_TARGET_GENERIC_ISSUE="Welcome to RK3568 MyBoard"

# 增加自己的包
BR2_PACKAGE_MYAPP=y

# 自己的 overlay 与后处理
BR2_ROOTFS_OVERLAY="board/mycompany/rk3568_myboard/rootfs-overlay"
BR2_ROOTFS_POST_BUILD_SCRIPT="board/mycompany/rk3568_myboard/post-build.sh"
```

#### 4.9.2 放置板级文件

```text
board/mycompany/rk3568_myboard/
├── rootfs-overlay/etc/init.d/S99myapp
├── post-build.sh
└── busybox.config        # 可选，若需要改 BusyBox 配置
```

`S99myapp` 示例：

```sh
#!/bin/sh
case "$1" in
  start)
    echo "Starting myapp..."
    /usr/bin/myapp -c /etc/myapp.conf &
    ;;
  stop)
    killall myapp 2>/dev/null
    ;;
  restart|reload)
    "$0" stop; sleep 1; "$0" start
    ;;
  *)
    echo "Usage: $0 {start|stop|restart}"
    exit 1
    ;;
esac
```

#### 4.9.3 添加包（Rockchip 风格的厂商包）

```text
package/mycompany/
├── mycompany.mk
└── myapp/
    ├── Config.in
    ├── myapp.mk
    └── src/
```

```make
# package/mycompany/mycompany.mk
include $(sort $(wildcard package/mycompany/*/*.mk))
```

```kconfig
# package/mycompany/Config.in
menuconfig BR2_PACKAGE_MYCOMPANY
	bool "mycompany software"
	default n

if BR2_PACKAGE_MYCOMPANY
source "package/mycompany/myapp/Config.in"
endif
```

然后在 `package/Config.in` 的 `Hardware Platforms` 菜单里加：

```kconfig
source "package/mycompany/Config.in"
```

`myapp.mk` 参考 4.4.3。

#### 4.9.4 通过 SDK 构建

```bash
# 在 SDK 根目录
source build/envsetup.sh rk3568_myboard

# 方式一：直接用 Rockchip 环境
bmake

# 方式二：用 SDK 的构建入口
./build.sh buildroot

# 修改配置
./build.sh buildroot-config
```

产物：

```text
buildroot/output/rockchip_rk3568_myboard/images/rootfs.ext2
output/buildroot -> buildroot/output/rockchip_rk3568_myboard/images
output/rootfs/rootfs.ext2（由 mk-rootfs.sh 生成）
```

最终 `rootfs.img` 由 `mk-image.sh` 等脚本打包，与 `boot.img` 一起烧录。

#### 4.9.5 把配置纳入版本管理

```text
myproject/
├── buildroot/                          # 作为 git submodule 或固定 tag
└── br2-external/                       # 或：
    ├── external.desc
    ├── external.mk
    ├── Config.in
    ├── configs/rk3568_myboard_defconfig
    ├── board/rk3568_myboard/...
    └── package/myapp/...
```

> 外部树中的 defconfig 不需要 `rockchip_` 前缀（该前缀只是为了适配 SDK 的 `envsetup.sh` / `RK_BUILDROOT_CFG` 查找逻辑）；如果要在 SDK 里直接 `./build.sh buildroot`，就把外部树的 defconfig 命名为 `rockchip_<board>_defconfig` 并让它出现在可被扫描的位置。

推荐把**外部树 + defconfig + overlay + 包 recipe** 放进项目 Git；Buildroot 本身固定到某个版本/tag，升级时只处理 diff。

### 4.10 移植检查清单

构建前：

- [ ] 架构、CPU、ABI、浮点配置与芯片一致（RK3568：aarch64 / cortex-a55）
- [ ] libc 选择与所有预编译库一致（glibc vs musl）
- [ ] 需要 C++ 的包已打开 `BR2_TOOLCHAIN_BUILDROOT_CXX`
- [ ] 内核头文件版本 ≤ 目标内核版本
- [ ] init 系统与启动脚本匹配（BusyBox init 用 `/etc/init.d/S*`）
- [ ] `/dev` 管理与内核配置匹配（devtmpfs 需要内核支持）
- [ ] rootfs 类型/大小符合分区表和打包脚本要求
- [ ] overlay 与 `MERGED_USR` 兼容
- [ ] post-build / post-image 脚本有可执行权限
- [ ] 所有自研包已在 `Config.in` 中注册
- [ ] 网络下载包的 `.hash` 已填写
- [ ] 许可证字段完整（`LICENSE`、`LICENSE_FILES`）

构建后：

- [ ] `images/rootfs.*` 生成成功
- [ ] `tar tf rootfs.tar` 能看到自研程序和启动脚本
- [ ] `file` 确认二进制是 AArch64
- [ ] 串口能进 getty，登录正常
- [ ] 自研服务能随系统启动
- [ ] 网络、存储、外设节点正常
- [ ] `make legal-info` 无缺失警告
- [ ] 二次全量构建产物一致（可选，`BR2_REPRODUCIBLE`）

### 4.11 常见坑与排查

| 现象 | 原因 | 处理 |
|---|---|---|
| 改了 `menuconfig` 但重新构建没变化 | 没有保存/没重新 build | 确认 `savedefconfig`；`make <pkg>-rebuild` |
| 包在 menuconfig 中“消失” | `depends on` 不满足 | 看包目录 `Config.in` 的依赖，或看 `comment` 提示 |
| 编译报错找不到头文件 | 依赖没装到 staging | 检查 `<PKG>_DEPENDENCIES` 和 `_INSTALL_STAGING` |
| 链接到主机库 / RPATH 指向主机路径 | 交叉编译污染 | 清包重建；确认用了 `TARGET_*` 变量；依赖 `fix-rpath` |
| 运行时报 `GLIBC_2.xx not found` | 工具链 libc 比目标 rootfs 新 | 统一工具链与 rootfs 的 libc 版本 |
| `rootfs.ext2` 太小 | 固定 size 小于内容 | 用 `auto` 或调大 `BR2_TARGET_ROOTFS_EXT2_SIZE` |
| 启动后没有 shell | getty 端口/波特率不对 | 检查 `BR2_TARGET_GENERIC_GETTY_PORT`、内核 cmdline `console=` |
| overlay 文件没生效 | 路径写错 / 被包覆盖 | 检查 `BR2_ROOTFS_OVERLAY`，overlay 在 finalize 阶段才拷贝 |
| 改 BusyBox 配置无效 | 没指定 config/fragment | 检查 `BR2_PACKAGE_BUSYBOX_CONFIG` 与 `_FRAGMENT_FILES` |
| 本地源码改了不生效 | `SITE_METHOD=local` 会 rsync，且 stamp 未失效 | `make <pkg>-dirclean <pkg>` 或 `-rebuild` |
| 顶层 `-j` 并行不稳定 | 未启用 per-package dirs | 打开 `BR2_PER_PACKAGE_DIRECTORIES` 或降低并行度 |
| 旧配置残留导致奇怪错误 | 输出目录复用 | `make clean` 或删除 `output/<board>` |
| SDK 提示 “Buildroot config changed” | defconfig 与现有 `.config` 不一致 | 按提示 `rm -rf output/<board>` 后重建 |
| 配置里出现主机路径 | 提交了 `.config` | 只提交 defconfig；`.config` 加 `.gitignore` |

---

## 5. 参考资料与源码索引

### 5.1 本树中的关键源码

| 主题 | 文件 |
|---|---|
| 版本与总入口 | `buildroot/Makefile`（`BR2_VERSION := 2021.11`，输出目录逻辑，主目标） |
| 顶层 Kconfig | `buildroot/Config.in` |
| 包基础设施 | `buildroot/package/pkg-generic.mk`、`pkg-autotools.mk`、`pkg-cmake.mk`、`pkg-meson.mk` 等 |
| 包步骤与 stamp | `buildroot/package/pkg-generic.mk` 第 202 行起 |
| 文件系统生成 | `buildroot/fs/common.mk`、`buildroot/fs/ext2/ext2.mk` |
| 工具链 | `buildroot/toolchain/toolchain-buildroot/`、`buildroot/toolchain/toolchain-external/` |
| 系统骨架 | `buildroot/system/Config.in`、`system/skeleton/`、`system/system.mk` |
| Rockchip defconfig 片段 | `buildroot/configs/rockchip/chips/`、`configs/rockchip/fs/` |
| Rockchip 脚本 | `buildroot/build/envsetup.sh`、`parse_defconfig.sh`、`update_defconfig.sh`、`merge_config.sh` |
| SDK 集成 | `device/rockchip/common/scripts/mk-buildroot.sh`、`mk-rootfs.sh` |
| Rockchip 说明 | `buildroot/README.rockchip` |

### 5.2 官方手册（树内）

```text
docs/manual/adding-packages.txt            添加软件包总览
docs/manual/adding-packages-generic.txt    通用包变量与示例
docs/manual/adding-packages-autotools.txt  autotools 包
docs/manual/adding-packages-cmake.txt      cmake 包
docs/manual/adding-packages-meson.txt      meson 包
docs/manual/adding-packages-python.txt     Python 包
docs/manual/adding-packages-hooks.txt      钩子
docs/manual/adding-board-support.txt       添加板级支持
docs/manual/customize-outside-br.txt       br2-external 外部树
docs/manual/customize-rootfs.txt           overlay / post-build
docs/manual/configure.txt                  配置系统
docs/manual/make-tips.txt                  常用 make 目标
docs/manual/legal-notice.txt               许可证合规
docs/manual/rebuilding-packages.txt        单包重建
docs/manual/customize-patches.txt          补丁与全局补丁目录
docs/manual/customize-users-tables.txt     用户表与权限
docs/manual/customize-device-permission-tables.txt  设备节点与权限表
```

### 5.3 建议的阅读顺序

1. 先看 `README.rockchip`，了解 SDK 里怎么选板、构建、部署；
2. 再看 `configs/rockchip_atk_dlrk3568_mini_defconfig`，理解一份实际可用的最小配置；
3. 然后读 `package/nano/nano.mk` + `package/nano/Config.in`，理解 recipe 的最小结构；
4. 接着读 `package/pkg-generic.mk` 的 202–480 行，理解 stamp 状态机；
5. 最后读 `docs/manual/adding-packages-generic.txt` 和 `customize-outside-br.txt`，照着写自己的包和外部树。

---

## 附：一句话总结

**Buildroot = Kconfig 选择 + 包 recipe 描述 + make 状态机执行 + 目录隔离 + overlay/hook 定制**。在本 SDK 中它只负责 rootfs；要把项目移植过来，最小路径是：**复制一份 defconfig → 改板级选项 → 写 overlay/post 脚本 → 按 generic-package 写自己的包 → `savedefconfig` 固化 → `./build.sh buildroot` 构建**；需要长期维护时，把这些资产放进 `br2-external` 外部树。
