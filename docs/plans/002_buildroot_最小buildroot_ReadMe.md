
# 1 总体设计

## 1.1 技术选型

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


## 1.2 构建流水线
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

## 1.3 目录结构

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


# 2 buildroot

1. **顶层目录一览**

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


# 3 实战

## 3.1 最小buildroot构建
1. **buildroot根目录下的Config.in**: 先处理toolchain
```
source "toolchain/Config.in"
source "system/Config.in"
source "linux/Config.in"
source "package/Config.in"
source "fs/Config.in"
source "boot/Config.in"
source "package/Config.in.host"
source "Config.in.legacy"
# br2-external menus definitions
source "$BR2_BASE_DIR/.br2-external.in.menus"
```
2. **执行./build.sh menuconfig**
    - 处理顺序
        - toolchain/Config.in: 交叉编译链
        - system/Config.in: 根文件目录构造
        - linux/Config.in: linux头文件, 工具
        - package/Config.in: 其他工具

### 3.1.1 make menuconfig原理
1. **Makefile中集成了`menuconfig`目标**
2. **support/kconfig中集成了menuconfig源码**
3. **编译support/kconfig生成mconf工具**
4. **mconf工具读取根目录的kconfig构建菜单**
    - 执行kconfig中的source包含子目录的kconfig, 构建kconfig树
    - 通过交互与保存: .config
    - 生成头文件: include/generated/autoconf.h

### 3.1.2 交叉工具链构建: 三大核心组件 = binutils + gcc + C库
1. **package/musl**: 是一个C标准库. 对比glibc, uclibc, 但是更小, 更轻量
2. **package/uclibc**: 
3. **package/glibc**:
4. **package/binutils**: 处理二进制目标的工具集合
5. **package/gcc**
6. **package/gdb**

### 3.1.3 linux构建: 头文件 + 工具
1. **package/linux-tools**
    - cpupower: 查看和调整CPU的电源管理相关参数
    - gpio: 用户态获取和操作GPIO引脚的信息
    - hv: Microsoft Hyper-V 虚拟化环境的工具和守护进程
    - iio: 工业 I/O (Industrial I/O) 子系统工具，用于与各类传感器、ADC/DAC 等设备交互
    - pci: PCI 相关工具，例如用于测试 PCI Endpoint 功能的 pcitest
    - perf: 强大的性能分析工具，用于监测 CPU 性能计数器、跟踪内核和用户态事件等
    - selftests: 内核自带的自测套件，包含大量针对内核各子系统的测试用例，用于验证内核功能的正确性
    - tmon: 热监控工具，用于观察系统的温度、风扇和冷却设备状态
    - usbtools: USB 相关的用户空间工具集
    - mm: 用于测试、监控和跟踪虚拟内存、页和 slab 对象相关信息的工具集，例如 page_owner_sort

### 3.1.4 工具包
1. **Compressors and decompressors**: 压缩和解压工具
```
package/brotli: Google 开发的通用压缩工具/库，常用于 Web 资源压缩，提供高压缩比和较快解压速度  
package/bzip2: 基于 Burrows-Wheeler 变换的块压缩工具，压缩比通常高于 gzip，但速度较慢  
package/gzip: 经典的 DEFLATE 压缩工具，用于创建/解压 .gz 文件，Unix/Linux 中最常用的基础压缩工具之一  
package/lrzip: 面向大文件的长距离冗余压缩工具，适合压缩具有大量重复内容的大文件  
package/lzip: 基于 LZMA 的压缩工具，提供较高压缩比，常用于替代 gzip 的场景  
package/lzop: 基于 LZO 算法的快速压缩工具，压缩/解压速度快，适合对速度敏感的场景  
package/p7zip: 7-Zip 的命令行移植版本，支持 7z、ZIP、GZIP、BZIP2、XZ 等多种格式的压缩与解压  
package/pigz: gzip 的并行实现，利用多核加速压缩和解压，输出兼容 gzip 格式  
package/pixz: xz 的并行实现，支持多线程压缩/解压，并可生成带索引的 .xz 文件以便随机访问  
package/unrar: RAR 压缩包解压工具，用于解压 .rar 文件（通常不用于创建 RAR 包）  
package/unzip: ZIP 压缩包解压工具，用于列出和提取 .zip 文件内容  
package/xz: 基于 LZMA2 的高压缩比压缩工具，生成/解压 .xz 文件，常用于软件包和固件镜像  
package/zip: ZIP 压缩工具，用于创建、更新和压缩 .zip 文件  
package/zstd: Facebook 开发的现代快速压缩工具，压缩比与速度平衡好，广泛用于内核、固件和通用数据压缩
```
2. **Debugging, profiling and benchmark**: 调试工具
```
package/babeltrace2, lttng-tools, lttng-modules, lttng-babeltrace: 一套完整的 LTTng 追踪生态。lttng-modules 和 lttng-tools 负责内核与用户态追踪的采集与控制，babeltrace2 用于解析/转换 CTF 格式追踪数据，lttng-babeltrace 是 Babeltrace 1.x 的追踪数据查看/转换工具  
package/blktrace: 专门用于跟踪和分析块设备（如 eMMC、SSD、硬盘）的 I/O 请求，帮助理解存储子系统的行为  
package/bonnie: 文件系统性能基准测试工具，用于评估文件读写、创建、删除等操作的性能  
package/cache-calibrator: 测量 CPU Cache 和 TLB 的访问延迟与性能特征  
package/clinfo: 枚举并显示系统中所有 OpenCL 平台和设备的详细属性信息  
package/clpeak: 对 OpenCL 设备进行峰值计算性能测试与剖析  
package/coremark, coremark-pro: 业界常用的 CPU 核心性能基准测试套件，coremark-pro 提供更丰富的测试负载  
package/dacapo: 基于 Java 的基准测试套件，用于评估 JVM 和 Java 应用性能  
package/delve: Go 语言的调试器，支持断点、变量查看和远程调试  
package/dhrystone, whetstone: 经典的合成 CPU 基准测试，分别侧重整数运算和浮点运算性能  
package/dieharder: 随机数生成器的统计测试套件，用于评估随机数质量  
package/dmalloc, duma: 动态内存调试库，通过替换 malloc/free 等函数检测内存泄漏、越界和重复释放等错误  
package/dropwatch: 监控内核网络丢包事件，帮助定位丢包位置和原因  
package/dstat: 系统资源统计监控工具，可同时展示 CPU、磁盘、网络、内存等多维度信息  
package/dt: 设备树（Device Tree）查看/操作工具，用于从用户态访问和检查设备树信息  
package/fio: 灵活强大的 I/O 基准测试与压力测试工具，支持多种 I/O 引擎和访问模式  
package/fwts: 固件测试套件，用于验证 UEFI/BIOS/ACPI 等固件的兼容性与正确性  
package/gdb: GNU 调试器，用于源码级调试、崩溃分析和程序逻辑排查  
package/google-breakpad: Google 的崩溃报告系统库，用于捕获程序崩溃时的调用栈并生成 minidump 文件  
package/iozone: 文件系统 I/O 基准测试工具，测试读写、重读写等多种模式下的性能  
package/kexec, kexec-lite: 允许从当前运行的内核直接引导到新内核的快速重启工具，kexec-lite 为精简版本  
package/ktap: 基于 kprobes 的内核动态追踪工具/脚本语言，用于内核运行时行为分析  
package/kvm-unit-tests: 用于在 KVM 虚拟机中测试底层硬件功能（如 CPU 指令、中断）的单元测试套件  
package/kyua: 测试框架和运行器，用于组织、执行和报告测试结果  
package/latencytop: 专门用于定位导致系统延迟（尤其是进程被阻塞）的源头  
package/libbpf: BPF 用户态库，用于加载、操作和管理 eBPF 程序及映射  
package/lmbench: 一套广泛的系统性能基准测试工具，涵盖内存延迟/带宽、上下文切换、进程创建等  
package/unixbench: 经典的 Unix 系统综合性能基准测试套件  
package/lsof: 列出当前系统打开的所有文件（包括网络连接、设备等），用于排查文件占用问题  
package/ltp-testsuite: Linux 测试项目套件，用于验证 Linux 内核可靠性和稳定性的庞大测试集  
package/ltrace: 动态追踪程序对库函数的调用，用于分析程序行为  
package/mcelog: 用于处理和记录 x86 机器检查异常（Machine Check Exceptions），诊断硬件错误  
package/memstat: 通过遍历 /proc 观测系统中各进程的内存使用情况，快速定位内存消耗大户  
package/netperf: 网络性能基准测试工具，用于测量 TCP/UDP 吞吐量、延迟等指标  
package/netsniff-ng: 高性能网络嗅探与分析工具集，包含抓包、流量生成和网络测试等工具  
package/nmon: 综合系统监控工具，以交互方式展示 CPU、内存、磁盘、网络等资源使用情况  
package/oprofile: 基于硬件性能计数器的系统级性能分析工具，用于找出代码热点  
package/pax-utils: 提供 scanelf 等工具，用于检查 ELF 文件的安全属性（如 PAX 标记）  
package/pcm-tools: Intel Performance Counter Monitor 工具，用于监控 CPU 性能计数器、功耗和内存带宽等（主要面向 x86）  
package/piglit: 主要用于 OpenGL/OpenCL 驱动程序的自动化测试套件  
package/ply: 基于 BPF 的轻量级动态追踪工具，可用简洁脚本对内核事件进行插桩  
package/poke: GNU poke，结构化二进制数据编辑器，可用于查看和修改 ELF 等二进制文件  
package/ptm2human: 将 ARM CoreSight 的 PTM/ETMv4 硬件追踪数据转换为可读格式，便于分析程序流  
package/pv: Pipe Viewer，用于监控管道中数据的传输速率、进度和耗时  
package/racehound: 用于检测内核中数据竞争（Data Race）的工具  
package/ramsmp, ramspeed: 内存带宽基准测试工具，ramsmp 面向多处理器环境，ramspeed 面向单处理器环境  
package/rt-tests: 实时性测试工具集，包含 cyclictest 等，用于测量系统实时延迟  
package/rwmem: 读写设备寄存器/内存的小工具，支持 mmap 和 i2c 设备，常用于硬件调试  
package/sentry-native: Sentry 崩溃报告 SDK 的 C/C++ 原生实现，用于应用崩溃与错误上报  
package/spidev_test: 用于测试 Linux 系统下 SPI 设备通信功能的命令行工具  
package/strace: 动态追踪程序发起的系统调用和收到的信号，是排查程序行为异常的标准工具  
package/stress, stress-ng: 通用系统压力测试工具，stress-ng 功能更丰富，可对 CPU、内存、I/O、文件系统等子系统施压  
package/stressapptest: Google 开发的内存和系统压力测试工具，常用于硬件稳定性和服务器验证  
package/sysdig: 系统级深度观测工具，可捕获和过滤系统调用及事件，用于故障排查和安全分析  
package/sysprof: 系统范围的性能剖析器，用于采集和分析系统及应用程序的性能数据  
package/tcf-agent: Target Communication Framework 代理，是 Eclipse 等 IDE 进行远程交叉调试和通信的桥梁  
package/tinymembench: 轻量级内存基准测试工具，适合嵌入式环境评估内存性能  
package/trace-cmd: ftrace 的命令行前端，用于控制内核追踪、采集和解析追踪数据  
package/trinity: 系统调用模糊测试器（Fuzzer），随机生成参数调用系统调用以发现内核崩溃  
package/uclibc-ng-test: 专门用于测试 uClibc-ng C 库自身功能正确性的测试套件  
package/uftrace: 用户态程序函数调用追踪与分析工具，用于性能剖析和调用关系分析  
package/valgrind: 功能强大的动态分析框架，其 memcheck 工具是检测内存错误的黄金标准，也可用于性能剖析等  
package/vmtouch: 用于控制文件在虚拟内存页缓存中的驻留，可预热文件或将其逐出缓存  
package/whetstone: 经典的浮点运算性能基准测试工具
```
3. **Development tools**: 开发工具、构建工具、文本处理、版本控制和测试框架
```
package/bats-core: Bash 自动化测试框架，用于编写和运行 Bash 脚本测试  
package/binutils: GNU 二进制工具集，包含汇编器 as、链接器 ld、objdump、readelf、strip 等，用于处理目标文件和可执行文件  
package/bitwise: 命令行位运算计算器，支持进制转换和按位运算  
package/bsdiff: 二进制差分/补丁工具，用于生成和应用二进制补丁，常用于固件或 OTA 差分升级  
package/bustle: D-Bus 消息总线调用跟踪与分析工具，用于调试 D-Bus 通信  
package/check: C 语言单元测试框架，基于 xUnit 风格  
package/cmake: 跨平台构建系统生成器，用于管理编译流程和依赖  
package/cppunit: C++ 单元测试框架  
package/cukinia: 轻量级嵌入式 Linux 测试框架，通常以 shell 脚本组织测试用例  
package/cunit: C 语言单元测试框架  
package/cvs: 并发版本系统（CVS）客户端，老式版本控制工具  
package/cxxtest: C++ 单元测试框架，通过生成测试代码运行测试  
package/diffutils: 文本比较工具集，提供 diff、cmp、diff3、sdiff 等  
package/dos2unix: 换行符转换工具，在 DOS/Windows 与 Unix 换行格式之间转换  
package/findutils: 文件查找工具集，提供 find、xargs 等  
package/flex: 词法分析器生成器，常与 bison 配合用于解析器开发  
package/gawk: GNU awk 实现，用于文本处理和模式扫描  
package/gcc: GNU 编译器集合，支持 C/C++ 等语言的编译  
package/gettext: 国际化与本地化工具集，用于提取、翻译和生成多语言消息  
package/gettext-gnu: GNU gettext 的完整实现  
package/gettext-tiny: 精简版 gettext 实现，适合资源受限环境  
package/git: 分布式版本控制系统客户端  
package/git-crypt: Git 仓库透明加密工具，用于加密指定文件内容  
package/gperf: 完美哈希函数生成器，根据关键字集合生成高效查找函数  
package/grep: 文本搜索工具，支持正则表达式匹配  
package/jo: 轻量级命令行 JSON 生成器  
package/jq: 命令行 JSON 处理器，用于解析、过滤和转换 JSON 数据  
package/libtool: 通用库支持脚本，简化静态库和共享库的构建与移植  
package/make: 构建自动化工具，根据 Makefile 执行编译和安装流程  
package/mawk: 轻量级 awk 实现，用于文本处理  
package/patch: 补丁应用工具，将 diff 生成的补丁应用到源码树  
package/pkgconf: pkg-config 的替代实现，用于查询库的编译和链接参数  
package/ripgrep: 高性能递归文本搜索工具（rg），支持正则和忽略规则  
package/sed: 流编辑器，用于对文本进行非交互式替换、删除、插入等处理  
package/subversion: Apache Subversion（SVN）版本控制客户端  
package/tree: 以树形结构显示目录内容的工具  
package/yasm: 汇编器，兼容 NASM 语法，常用于汇编语言开发  
```
4. **Filesystem and flash utilities**: 文件系统工具、镜像制作/烧录工具、分区与存储管理、启动/固件处理工具
```
package/abootimg: 操作 Android boot image（boot.img）的工具，可解包、重打包、修改内核/ramdisk/命令行等  
package/aufs, aufs-util: AUFS 联合文件系统支持及用户态工具，用于分层/叠加文件系统  
package/autofs: 自动挂载服务，按需自动挂载/卸载文件系统（如 NFS、USB 等）  
package/bmap-tools: 提供 bmaptool，利用块映射文件加速镜像写入，并支持校验镜像  
package/btrfs-progs: Btrfs 文件系统用户态工具集，用于创建、检查、修复、调整 Btrfs 文件系统  
package/cifs-utils: SMB/CIFS 网络文件系统挂载与认证工具，用于挂载 Windows/Samba 共享  
package/cpio: 创建和解包 cpio 归档，常用于 initramfs 和根文件系统镜像  
package/cramfs: CramFS 只读压缩文件系统工具，用于制作/检查 CramFS 镜像  
package/curlftpfs: 基于 FUSE 的 FTP 文件系统挂载工具，可将 FTP 服务器挂载为本地目录  
package/davfs2: WebDAV 文件系统挂载工具，将 WebDAV 服务挂载为本地文件系统  
package/dosfstools: FAT12/16/32 文件系统工具集，提供 mkfs.fat、fsck.fat 等  
package/e2fsprogs: ext2/ext3/ext4 文件系统核心工具集，提供 mke2fs、e2fsck、resize2fs、tune2fs 等  
package/e2tools: 无需挂载即可读写 ext2 文件系统内容的工具集  
package/ecryptfs-utils: eCryptfs 加密文件系统工具，用于创建和管理加密目录  
package/erofs-utils: EROFS 只读压缩文件系统工具，用于制作/检查 EROFS 镜像  
package/exfat: 基于 FUSE 的 exFAT 文件系统实现，用于挂载/访问 exFAT 分区  
package/exfat-utils: exFAT 文件系统用户态工具集，用于检查、修复、标签等操作  
package/exfatprogs: 面向内核 exFAT 驱动的用户态工具集，提供 mkfs.exfat、fsck.exfat 等  
package/f2fs-tools: F2FS 文件系统工具集，提供 mkfs.f2fs、fsck.f2fs、dump.f2fs 等  
package/fatresize: 调整 FAT 文件系统大小的工具  
package/firmware-utils: 嵌入式固件镜像处理工具集，常用于生成、拆分、校验厂商固件格式  
package/flashbench: 测量闪存设备（如 eMMC、SD、NAND）读写/擦除性能的基准工具  
package/fscryptctl: 管理 Linux fscrypt 文件系统加密策略的工具  
package/fuse-overlayfs: 基于 FUSE 的 overlay 文件系统实现，常用于无 root 权限的容器分层挂载  
package/fwup: 可配置的嵌入式固件更新工具，用于生成和写入固件镜像  
package/genext2fs: 从目录树生成 ext2 文件系统镜像的工具，常用于制作 rootfs 镜像  
package/genpart: 生成/操作分区表的小工具，用于制作或修改磁盘分区布局  
package/genromfs: 生成 RomFS 只读文件系统镜像的工具  
package/imx-usb-loader: 通过 USB 向 NXP i.MX 芯片加载/烧录引导镜像的工具  
package/mmc-utils: eMMC/SD 卡用户态工具集，用于查看和配置 MMC 设备属性  
package/mtd: MTD（Memory Technology Device）工具集，提供 flash_erase、nandwrite、nanddump、ubiattach 等，用于 NAND/NOR/SPI Flash 操作  
package/mtools: 无需挂载即可操作 FAT 文件系统的工具集，提供 mcopy、mdir、mformat 等  
package/nfs-utils: NFS 客户端和服务器工具集，用于挂载/提供 NFS 网络文件系统  
package/nilfs-utils: NILFS2 日志结构文件系统工具集，用于创建、检查、调整 NILFS2  
package/ntfs-3g: 基于 FUSE 的 NTFS 读写驱动及工具，用于挂载和操作 NTFS 分区  
package/sp-oops-extract: 用于提取/解析 SP OOPS 崩溃转储信息的小工具，便于分析异常日志  
package/squashfs: SquashFS 只读压缩文件系统工具集，提供 mksquashfs、unsquashfs 等  
package/sshfs: 基于 FUSE 的 SSH 文件系统挂载工具，通过 SSH 将远程目录挂载到本地  
package/sunxi-tools: 全志（Allwinner）芯片工具集，包含 FEL 模式烧录、镜像处理等工具  
package/udftools: UDF 文件系统工具集，用于创建、检查和管理 UDF 光盘/镜像  
package/unionfs: UnionFS 联合文件系统工具，用于将多个目录/文件系统叠加为一个视图  
package/xfsprogs: XFS 文件系统用户态工具集，提供 mkfs.xfs、xfs_repair、xfs_growfs 等  
package/zfs: OpenZFS 用户态工具和内核模块，提供 zpool、zfs 等命令，用于管理 ZFS 存储池和数据集
```
5. **Fonts, cursors, icons, sounds and themes**: 图形桌面资源类包
```
package/comix-cursors: X11 鼠标光标主题，提供 Comix 风格光标  
package/obsidian-cursors: X11 鼠标光标主题，提供 Obsidian 风格光标  
package/xcursor-themes: 标准 X11 光标主题集合，提供多种通用光标主题  
package/xcursor-transparent-theme: 透明风格的 X11 光标主题  

package/bitstream-vera: Bitstream Vera 字体家族，提供无衬线、衬线和等宽字体  
package/cantarell: GNOME 默认无衬线字体，常用于桌面界面  
package/dejavu: DejaVu 字体家族，Unicode 覆盖广，常用于终端和桌面  
package/font-awesome: Font Awesome 图标字体，用字体方式提供大量图标  
package/ghostscript-fonts: Ghostscript 使用的 PostScript 字体集合，常用于 PDF/PostScript 处理  
package/inconsolata: Inconsolata 等宽字体，适合编程和终端显示  
package/liberation: Liberation 字体家族，与 Arial、Times New Roman、Courier New 度量兼容  
package/noto: Google Noto 字体家族，覆盖大量语言和字符集  
package/source-han-sans: 思源黑体，开源中文字体，适合中文界面显示  
package/wqy-zenhei: 文泉驿正黑，开源中文字体，常用于嵌入式中文显示  

package/adwaita-icon-theme: GNOME 默认图标主题 Adwaita  
package/google-material-design-icons: Google Material Design 图标集  
package/hicolor-icon-theme: freedesktop.org 标准 hicolor 图标主题，是许多图标主题的基础  

package/sound-theme-borealis: Borealis 桌面声音主题，提供事件提示音  
package/sound-theme-freedesktop: freedesktop.org 标准桌面声音主题，提供常见事件音效  

package/gtk2-engines: GTK2 主题引擎集合，用于绘制旧版 GTK2 应用程序的主题样式 
```
6. **Graphic libraries and applications**: 图形应用、图形/多媒体库
```
package/cage: 面向单应用/kiosk 场景的 Wayland 合成器
package/cog: 基于 WPE WebKit 的轻量级 Wayland 浏览器/应用容器
package/frecon: framebuffer/KMS 下的终端控制台程序
package/fswebcam: 摄像头抓图工具
package/ghostscript: PostScript/PDF 解释器，用于渲染和转换 PDF/PS
package/glmark2: OpenGL ES/OpenGL 性能基准测试工具
package/glslsandbox-player: GLSL 着色器演示/播放工具
package/gnuplot: 命令行数据绘图工具
package/jhead: JPEG EXIF 信息查看与修改工具
package/kmscube: KMS/DRM + OpenGL ES 的立方体演示程序
package/libva-utils: VA-API 工具集，如 vainfo，用于查看硬件视频加速能力
package/mesa3d-demos: Mesa 示例与信息工具集，如 glxinfo、eglinfo 等
package/netsurf: 轻量级网页浏览器
package/pngquant: PNG 有损量化压缩工具，用于减小 PNG 体积
package/qt5cinex: Qt5 图形演示程序（Qt5 Cinematic Experience）
package/rrdtool: 轮询数据库与绘图工具，常用于监控数据采集和图表
package/stellarium: 天文星空模拟/planetarium 软件
package/tesseract-ocr: OCR 光学字符识别引擎和工具
package/vkmark: Vulkan 性能基准测试工具

package/aml: 轻量级图形/UI 库组件
package/cegui: Crazy Eddie’s GUI，C++ GUI 库
package/directfb: framebuffer 上的图形/窗口系统库
package/directfb-examples: DirectFB 示例程序
package/efl: Enlightenment Foundation Libraries，图形/UI 基础库集合
package/fb-test-app: framebuffer 测试程序
package/fbdump: 将 framebuffer 内容导出为文件
package/fbgrab: framebuffer 截屏工具
package/fbset: framebuffer 参数查看/设置工具
package/fbterm: framebuffer 终端模拟器
package/fbv: framebuffer 图片查看器
package/freerdp: RDP 远程桌面客户端库和工具
package/graphicsmagick: 图像处理工具集/库
package/imagemagick: 图像处理工具集/库
package/linux-fusion: DirectFB 多应用支持相关库/组件
package/lite: 轻量级 GUI/图形库
package/mesa3d: OpenGL/EGL/GLES 实现
package/mesa3d-headers: Mesa 开发头文件
package/neatvnc: VNC 服务器库
package/ocrad: OCR 光学字符识别工具
package/ogre: 3D 渲染引擎
package/psplash: 启动画面显示工具
package/sdl: SDL 1.2 多媒体/图形库
package/sdl_gfx: SDL 1.2 图形绘制扩展
package/sdl_image: SDL 1.2 图片加载扩展
package/sdl_mixer: SDL 1.2 音频混合扩展
package/sdl_net: SDL 1.2 网络扩展
package/sdl_sound: SDL 1.2 声音解码扩展
package/sdl_ttf: SDL 1.2 TrueType 字体渲染扩展
package/sdl2: SDL2 多媒体/图形库
package/sdl2_gfx: SDL2 图形绘制扩展
package/sdl2_image: SDL2 图片加载扩展
package/sdl2_mixer: SDL2 音频混合扩展
package/sdl2_net: SDL2 网络扩展
package/sdl2_ttf: SDL2 TrueType 字体渲染扩展
package/spirv-headers: SPIR-V 头文件
package/spirv-tools: SPIR-V 汇编/反汇编/校验工具
package/tk: Tk GUI 工具包
package/vulkan-headers: Vulkan 头文件
package/vulkan-loader: Vulkan 加载器
package/vulkan-tools: Vulkan 工具集，如 vulkaninfo

package/qt5: Qt5 图形/应用框架
package/cutelyst: 基于 Qt/C++ 的 Web 框架（依赖 Qt5）
package/grantlee: Qt 模板引擎（依赖 Qt5）
package/kf5: KDE Frameworks 5（依赖 Qt5）
package/qextserialport: Qt 串口通信库（依赖 Qt5）
package/qjson: Qt JSON 解析库（依赖 Qt5）
package/quazip: Qt ZIP 压缩库（依赖 Qt5）
package/qwt: Qt 技术图表/控件库（依赖 Qt5）
package/qt6: Qt6 图形/应用框架
package/tekui: 轻量级 GUI 工具包
package/weston: Wayland 参考合成器
package/x11r7: X.Org X11 服务器、库和工具栈
```
7. **Hardware handling**: 固件、硬件驱动/工具、总线与外设调试、存储/电源/传感器/串口/USB、DVB、GPU 和平台专用组件
```
package/am33x-cm3: TI AM33x Cortex-M3 协处理器固件
package/armbian-firmware: Armbian 固件集合，提供多种板载无线/蓝牙等固件
package/b43-firmware: Broadcom B43 无线网卡固件
package/linux-firmware: Linux 官方固件大集合，包含大量 WiFi、蓝牙、GPU、网卡等固件
package/murata-cyw-fw: Murata CYW 系列 WiFi/蓝牙模块固件
package/odroidc2-firmware: ODROID-C2 板级固件
package/qcom-db410c-firmware: Qualcomm DragonBoard 410c 板级固件
package/rcw-smarc-sal28: NXP SMARC-SAL28 的 RCW（复位配置字）固件
package/rpi-bt-firmware: Raspberry Pi 蓝牙固件
package/rpi-firmware: Raspberry Pi 启动固件和 VideoCore 固件
package/rpi-wifi-firmware: Raspberry Pi WiFi 固件
package/sunxi-boards: Allwinner 平台板级配置/固件相关工具
package/ts4900-fpga: TS-4900 板 FPGA 固件
package/ux500-firmware: ST-Ericsson Ux500 平台固件
package/wilc1000-firmware: Microchip WILC1000 WiFi 固件
package/wilink-bt-firmware: TI WiLink 蓝牙固件
package/zd1211-firmware: ZD1211 无线网卡固件


package/18xx-ti-utils: TI WiLink 18xx 系列无线校准/配置工具
package/a10disp: Allwinner A10 显示配置工具
package/acpica: ACPI 工具集，用于反汇编/编译/检查 ACPI 表
package/acpid: ACPI 事件守护进程，处理电源按钮、休眠等事件
package/acpitool: 查看和操作 ACPI 信息的小工具
package/aer-inject: PCIe AER 错误注入工具，用于测试 PCIe 错误处理
package/altera-stapl: Altera FPGA STAPL 编程支持工具/驱动
package/am335x-pru-package: TI AM335x PRU 协处理器工具和示例
package/apcupsd: APC UPS 电源管理与监控守护进程
package/avrdude: AVR 单片机烧录工具
package/bcache-tools: bcache 块缓存管理工具
package/biosdevname: 根据 BIOS/PCI 信息生成稳定网卡设备名的工具
package/brickd: LEGO Mindstorms EV3 的 Brick 守护进程
package/brltty: 盲文显示设备支持守护进程
package/cbootimage: NVIDIA Tegra 启动镜像生成/处理工具
package/cc-tool: TI CC2531 等 Zigbee USB 设备烧录工具
package/cdrkit: CD/DVD 镜像制作、刻录和转换工具集
package/cpuburn-arm: ARM CPU 压力/稳定性测试工具
package/cryptsetup: LUKS 磁盘加密管理工具
package/cwiid: Nintendo Wii 遥控器（Wiimote）用户态工具/库
package/dahdi-linux: DAHDI 电话硬件驱动
package/dahdi-tools: DAHDI 电话硬件用户态工具
package/dbus, dbus-cpp, dbus-glib, dbus-python: D-Bus 消息总线及 C++/GLib/Python 绑定
package/dbus-triggerd: 根据 D-Bus 事件触发命令的守护进程
package/dfu-util: USB DFU 设备固件下载工具
package/dmidecode: 解析 DMI/SMBIOS 表，读取主板/BIOS/硬件信息
package/dmraid: 伪 RAID（BIOS RAID）检测和管理工具
package/dt-utils: 设备树操作工具，如读取/设置设备树信息
package/dtbocfg: 通过 configfs 动态加载/管理设备树 overlay 的工具
package/dtv-scan-tables: 数字电视（DVB）频道扫描表
package/dump1090: ADS-B 航空器信号接收/解码工具
package/dvb-apps: DVB 数字电视测试和工具集
package/dvbsnoop: DVB 流分析/嗅探工具
package/edid-decode: 解析和显示 EDID 显示信息
package/edk2-platforms: UEFI/EDK2 平台固件相关组件
package/eudev: 用户态设备管理器，负责 /dev 设备节点和热插拔事件
package/ev3dev-linux-drivers: ev3dev LEGO 平台 Linux 驱动
package/evemu: 输入设备事件录制和回放工具
package/evtest: 输入设备事件测试工具，查看按键/触摸/鼠标事件
package/fan-ctrl: 风扇控制工具
package/fbtft: 小型 TFT LCD 的 framebuffer 驱动/支持
package/fconfig: RedBoot 配置工具
package/flashrom: SPI/NOR/BIOS 等 Flash 芯片读写/烧录工具
package/fmtools: FM 收音机调谐工具
package/freescale-imx: NXP i.MX 平台固件/工具集合
package/fxload: Cypress FX2 USB 芯片固件加载工具
package/gcnano-binaries: Vivante GC 系列 GPU 用户态二进制驱动/库
package/gpm: 控制台鼠标支持守护进程
package/gpsd: GPS 设备守护进程和客户端工具
package/gptfdisk: GPT 分区表管理工具（gdisk/sgdisk）
package/gvfs: GNOME 虚拟文件系统层，为挂载/浏览设备提供抽象
package/hdparm: 硬盘参数查看/设置和性能测试工具
package/hwdata: 硬件数据库（PCI/USB/显示器等 ID 数据）
package/hwloc: 硬件拓扑发现工具/库，展示 CPU/缓存/NUMA 结构
package/i2c-tools: I2C 总线检测和读写工具（i2cdetect/i2cget/i2cset 等）
package/i7z: Intel Core CPU 频率/功耗/温度监控工具
package/input-event-daemon: 根据输入设备事件执行动作的守护进程
package/intel-microcode: Intel CPU 微码更新
package/ipmitool: IPMI 服务器管理工具
package/ipmiutil: IPMI 管理工具集
package/irda-utils: 红外（IrDA）设备工具
package/iucode-tool: Intel CPU 微码更新工具
package/kbd: 控制台键盘、虚拟终端和字体工具
package/lcdproc: LCD/VFD 显示模块驱动和监控工具
package/libiec61850: IEC 61850 电力自动化协议库
package/libubootenv: U-Boot 环境变量读写库/工具
package/libuio: UIO 用户态 I/O 访问库
package/linux-backports: 无线/网络驱动 backports，将较新内核驱动回移到旧内核
package/linux-serial-test: 串口吞吐/稳定性测试工具
package/linuxconsoletools: 游戏手柄、操纵杆等控制台输入工具
package/lirc-tools: 红外遥控接收/发送工具
package/lm-sensors: 温度、电压、风扇转速等硬件传感器监控工具
package/lshw: 硬件信息列表工具
package/lsscsi: 列出 SCSI/SATA 设备信息
package/lsuio: 列出 UIO 设备信息
package/luksmeta: 查看/管理 LUKS 元数据
package/lvm2: LVM 逻辑卷管理工具
package/mali-t76x: ARM Mali-T76x GPU 用户态二进制驱动/库
package/mbpfan: MacBook Pro 风扇控制守护进程
package/mdadm: Linux 软件 RAID 管理工具
package/mdevd: 轻量级设备管理守护进程，mdev 的替代
package/memtest86: x86 内存测试工具
package/memtester: 用户态内存读写/稳定性测试工具
package/memtool: 内存/寄存器读写调试工具
package/minicom: 串口终端通信工具
package/msr-tools: x86 MSR（模型特定寄存器）读写工具
package/nanocom: 轻量级串口终端工具
package/neard: NFC 近场通信守护进程
package/nvidia-driver: NVIDIA GPU 驱动
package/nvidia-modprobe: NVIDIA 内核模块加载辅助工具
package/nvme: NVMe 设备管理工具（nvme-cli）
package/ofono: 移动通信调制解调器管理守护进程
package/on2-8170-modules: ON2 8170 摄像头驱动模块
package/open2300: Open2300 气象站数据采集工具
package/openfpgaloader: 通用 FPGA 烧录/加载工具
package/openipmi: IPMI 管理工具集
package/openocd: JTAG/SWD 调试和芯片烧录工具
package/openpowerlink: POWERLINK 工业实时以太网协议栈
package/owl-linux: OWL 平台相关驱动/工具
package/parted: 磁盘分区管理工具
package/pciutils: PCI 设备查看/配置工具（lspci/setpci）
package/pdbg: PowerPC 平台硬件调试工具
package/picocom: 轻量级串口终端工具
package/pifmrds: Raspberry Pi FM/RDS 发射工具
package/pigpio: Raspberry Pi GPIO 控制库/守护进程
package/pm-utils: 电源管理脚本工具
package/powertop: 功耗分析和电源优化工具
package/pps-tools: PPS（脉冲每秒）时间同步工具
package/pru-software-support: TI PRU 协处理器软件支持包
package/pulseview: 逻辑分析仪图形界面（sigrok）
package/raspi-gpio: Raspberry Pi GPIO 命令行工具
package/read-edid: 读取显示 EDID 信息的工具
package/rng-tools: 硬件随机数生成器管理和测试工具
package/rpi-userland: Raspberry Pi VideoCore 用户态库/工具
package/rs485conf: RS-485 串口参数配置工具
package/rtc-tools: RTC 实时时钟读写/调试工具
package/rtl8188eu: Realtek RTL8188EU WiFi 驱动
package/rtl8189fs: Realtek RTL8189FS WiFi 驱动
package/rtl8723bs: Realtek RTL8723BS WiFi/蓝牙驱动
package/rtl8723bu: Realtek RTL8723BU WiFi/蓝牙驱动
package/rtl8812au-aircrack-ng: Realtek RTL8812AU WiFi 驱动（aircrack-ng 版）
package/rtl8821au: Realtek RTL8821AU WiFi 驱动
package/sane-backends: 扫描仪支持后端和工具
package/sdparm: SCSI/SATA 设备参数查看/设置工具
package/sedutil: 自加密硬盘（SED）管理工具
package/setserial: 串口参数查看/设置工具
package/sg3_utils: SCSI 通用设备工具集
package/sigrok-cli: 逻辑分析仪/示波器命令行采集工具
package/sispmctl: 控制部分 USB 电源插排的工具
package/smartmontools: 硬盘 S.M.A.R.T. 健康监测工具
package/smstools3: 通过 GSM 调制解调器收发短信的守护进程
package/spi-tools: SPI 总线读写/调试工具
package/sredird: 串口重定向到网络的守护进程
package/statserial: 串口状态查看工具
package/stm32flash: STM32 单片机串口烧录工具
package/sunxi-cedarx: Allwinner CedarX 视频硬件解码支持
package/sunxi-mali-mainline: Allwinner 平台 Mali GPU 用户态驱动（mainline）
package/sunxi-mali-mainline-driver: Allwinner 平台 Mali GPU 内核驱动（mainline）
package/sysstat: 系统性能统计工具（sar/iostat/mpstat 等）
package/targetcli-fb: iSCSI/存储目标配置工具
package/ti-gfx: TI GPU 图形驱动/库
package/ti-sgx-demos: TI SGX GPU 演示程序
package/ti-sgx-km: TI SGX GPU 内核模块
package/ti-sgx-um: TI SGX GPU 用户态驱动/库
package/ti-uim: TI 蓝牙/UART 共享传输工具
package/ti-utils: TI WiLink 无线校准/配置工具
package/tio: 简单串口终端工具
package/triggerhappy: 根据输入设备热键触发动作的守护进程
package/uboot-tools: U-Boot 工具集，如 mkimage、fw_printenv/fw_setenv
package/ubus: OpenWrt 的进程间消息总线
package/uccp420wlan: UCCP420 WLAN 驱动/工具
package/udev: 设备管理器（通常与 eudev/systemd-udev 相关）
package/udev-gentoo-scripts: Gentoo 风格的 udev 辅助脚本
package/udisks: 磁盘/存储设备管理守护进程和工具
package/uhubctl: 控制 USB 集线器端口供电的工具
package/umtprd: MTP 响应器守护进程，让设备以 MTP 方式访问存储
package/upower: 电源/电池状态管理守护进程
package/usb_modeswitch: USB 设备模式切换工具（如将 3G 网卡切到 modem 模式）
package/usb_modeswitch_data: usb_modeswitch 的设备规则数据
package/usbguard: USB 设备访问控制/白名单守护进程
package/usbmount: 自动挂载 USB 存储设备的工具
package/usbutils: USB 设备查看工具（lsusb 等）
package/w_scan: DVB 数字电视频道扫描工具
package/wf111: WF111 WiFi 模块驱动/工具
package/wipe: 安全擦除文件/磁盘数据的工具
package/xorriso: ISO 9660 镜像制作、编辑和刻录工具
package/xr819-xradio: XR819 WiFi 驱动
```

8. **perl库**
```
package/perl-apache-logformat-compiler: 生成 Apache 风格访问日志格式
package/perl-appconfig: 解析和管理应用程序配置文件
package/perl-astro-suntime: 计算日出、日落等太阳时间
package/perl-class-inspector: 检查 Perl 类、方法和继承关系
package/perl-class-load: 运行时加载类/模块
package/perl-class-method-modifiers: 为方法添加 before/after/around 修饰符
package/perl-class-std: 提供标准面向对象类框架
package/perl-class-std-fast: Class::Std 的快速实现版本
package/perl-convert-asn1: ASN.1 数据编解码
package/perl-cookie-baker: HTTP Cookie 解析与生成
package/perl-crypt-blowfish: Blowfish 加密算法实现
package/perl-crypt-cbc: CBC 分组加密模式实现
package/perl-crypt-openssl-aes: 基于 OpenSSL 的 AES 加密
package/perl-crypt-openssl-random: 基于 OpenSSL 的随机数生成
package/perl-crypt-openssl-rsa: 基于 OpenSSL 的 RSA 加密/签名
package/perl-data-dump: 打印 Perl 数据结构，便于调试
package/perl-data-optlist: 解析和验证命名参数列表
package/perl-data-uuid: 生成 UUID 唯一标识符
package/perl-date-manip: 日期解析、格式化和日期运算
package/perl-datetime-tiny: 轻量级日期时间处理
package/perl-dbd-mysql: DBI 的 MySQL 数据库驱动
package/perl-dbi: Perl 数据库访问统一接口
package/perl-devel-cycle: 检测数据结构中的循环引用
package/perl-devel-globaldestruction: 控制全局析构行为，用于调试
package/perl-devel-size: 统计 Perl 数据结构占用的内存大小
package/perl-devel-stacktrace: 生成和表示调用堆栈跟踪
package/perl-devel-stacktrace-ashtml: 将堆栈跟踪输出为 HTML
package/perl-device-serialport: 串口设备读写访问
package/perl-digest-hmac: HMAC 消息认证码计算
package/perl-digest-sha1: SHA-1 摘要算法
package/perl-dist-checkconflicts: 检查已安装模块版本冲突
package/perl-encode-detect: 检测文本字符编码
package/perl-encode-locale: 根据 locale 进行字符编码处理
package/perl-exporter-tiny: 轻量级符号导出模块
package/perl-file-listing: 生成目录文件列表
package/perl-file-sharedir: 管理发行版共享数据目录
package/perl-file-slurp: 一次性读取/写入整个文件
package/perl-file-util: 文件操作工具集
package/perl-filesys-notify-simple: 简单文件系统变更通知
package/perl-gd: GD 图形库绑定，用于生成图像
package/perl-gdgraph: 基于 GD 生成图表
package/perl-gdtextutil: GD 文本绘制工具
package/perl-hash-multivalue: 支持一个键对应多个值的哈希
package/perl-html-parser: HTML 文档解析
package/perl-html-tagset: HTML 标签和属性数据集
package/perl-http-cookies: HTTP Cookie 管理
package/perl-http-daemon: 简单 HTTP 守护进程/服务器
package/perl-http-date: HTTP 日期格式解析与生成
package/perl-http-entity-parser: 解析 HTTP 请求实体
package/perl-http-headers-fast: 快速处理 HTTP 头
package/perl-http-message: HTTP 请求/响应消息对象
package/perl-http-multipartparser: 解析 HTTP multipart 数据
package/perl-http-negotiate: HTTP 内容协商
package/perl-i18n: 国际化/本地化支持
package/perl-io-html: 处理 HTML 字符编码的 I/O 层
package/perl-io-interface: 获取和配置网络接口信息
package/perl-io-socket-multicast: 多播套接字支持
package/perl-io-socket-ssl: SSL/TLS 套接字
package/perl-json-maybexs: JSON 编解码，可能使用 XS 加速
package/perl-json-tiny: 轻量级 JSON 编解码
package/perl-libwww-perl: LWP，Perl 的 HTTP/Web 客户端库
package/perl-locale-maketext-lexicon: 本地化消息词库管理
package/perl-lwp-mediatypes: 根据文件/内容判断 MIME 类型
package/perl-lwp-protocol-https: 为 LWP 提供 HTTPS 支持
package/perl-mail-dkim: DKIM 邮件签名与验证
package/perl-mailtools: 邮件消息构造、解析和发送工具
package/perl-math-int64: 64 位整数运算支持
package/perl-math-prime-util: 素数生成与判定工具
package/perl-mime-base64-urlsafe: URL 安全 Base64 编解码
package/perl-mime-tools: MIME 消息解析与生成
package/perl-module-implementation: 加载模块的具体实现
package/perl-module-runtime: 运行时模块加载与调用
package/perl-mojolicious: 现代 Perl Web 开发框架
package/perl-mojolicious-plugin-authentication: Mojolicious 认证插件
package/perl-mojolicious-plugin-authorization: Mojolicious 授权插件
package/perl-mojolicious-plugin-cspheader: Mojolicious CSP 响应头插件
package/perl-mojolicious-plugin-i18n: Mojolicious 国际化插件
package/perl-mojolicious-plugin-securityheader: Mojolicious 安全响应头插件
package/perl-moo: 轻量级 Perl 面向对象框架
package/perl-mozilla-ca: Mozilla CA 证书集合
package/perl-net-dns: DNS 查询与解析
package/perl-net-http: 轻量级 HTTP 客户端
package/perl-net-snmp: SNMP 协议客户端/工具
package/perl-net-ssh2: libssh2 绑定，用于 SSH 连接
package/perl-net-ssleay: OpenSSL 绑定，提供 SSL/TLS 能力
package/perl-net-telnet: Telnet 客户端
package/perl-netaddr-ip: IPv4/IPv6 地址处理
package/perl-number-bytes-human: 将字节数转换为人类可读格式
package/perl-package-stash: 访问包的符号表
package/perl-params-util: 参数类型检查和验证工具
package/perl-parse-yapp: 基于 yacc 的解析器生成器
package/perl-path-tiny: 跨平台路径操作
package/perl-plack: PSGI/Plack Web 服务器接口与中间件
package/perl-posix-strftime-compiler: 编译 strftime 格式
package/perl-role-tiny: 轻量级角色/组合机制
package/perl-stream-buffered: 带缓冲的流式 I/O
package/perl-sub-exporter-progressive: 按需渐进导出子程序
package/perl-sub-install: 将子程序安装到指定包
package/perl-sub-quote: 创建子程序引用和闭包
package/perl-sys-cpu: 获取 CPU 信息
package/perl-sys-meminfo: 获取系统内存信息
package/perl-sys-mmap: 内存映射文件访问
package/perl-time-parsedate: 解析多种日期时间字符串
package/perl-timedate: 时间日期处理工具
package/perl-try-tiny: 轻量级 try/catch/finally 异常处理
package/perl-type-tiny: 类型约束和参数验证
package/perl-uri: URI/URL 解析与构造
package/perl-www-form-urlencoded: application/x-www-form-urlencoded 编解码
package/perl-www-robotrules: 解析和遵守 robots.txt 规则
package/perl-x10: X10 家庭自动化协议支持
package/perl-xml-libxml: 基于 libxml2 的 XML 解析
package/perl-xml-namespacesupport: XML 命名空间支持
package/perl-xml-sax: SAX 风格 XML 解析接口
package/perl-xml-sax-base: SAX 解析器基类
```
9. **Audio/Sound**: 音频/视频编解码、音频 I/O、音乐格式解析、音频处理与插件库
```
package/alsa-lib: ALSA 用户态音频库，提供 PCM、混音器、MIDI 等接口
package/alsa-plugins: ALSA 插件集合，如 PulseAudio/JACK/采样率转换等插件
package/alsa-ucm-conf: ALSA Use Case Manager 配置，用于管理复杂音频路由和场景
package/alure: OpenAL 实用库，简化 OpenAL 音频加载与播放
package/aubio: 音频特征提取库/工具，支持节拍检测、音高检测、 onset 检测等
package/bcg729: G.729 语音编解码库
package/caps: C* Audio Plugin Suite，LADSPA 音频效果插件集合
package/fdk-aac: Fraunhofer AAC 编解码库，支持 AAC 编码/解码
package/libao: 跨平台音频输出库，供播放器输出 PCM 音频
package/libasplib: 音频信号处理库（ASPLib）
package/libbroadvoice: BroadVoice 语音编解码库
package/libcdaudio: CD 音频播放控制库
package/libcddb: CDDB/FreeDB 光盘信息查询库
package/libcdio: CD-ROM 访问和 ISO 镜像处理库
package/libcdio-paranoia: CD 音频精确抓轨库，用于高质量 rip
package/libcodec2: Codec2 低码率语音编解码库
package/libcue: CUE 曲目表文件解析库
package/libcuefile: CUE 文件解析库
package/libebur128: EBU R128 / ITU-R BS.1770 响度测量库
package/libg7221: G.722.1 宽带音频编解码库
package/libgsm: GSM 06.10 语音编解码库
package/libid3tag: ID3 标签解析库，用于读取 MP3 元数据
package/libilbc: iLBC 语音编解码库
package/liblo: OSC（Open Sound Control）协议库
package/libmad: MPEG 音频（MP3）解码库
package/libmodplug: MOD 等跟踪器音乐格式解码库
package/libmpd: MPD（Music Player Daemon）客户端库（旧版）
package/libmpdclient: MPD 客户端库，用于控制 Music Player Daemon
package/libreplaygain: ReplayGain 响度分析与增益计算库
package/libsamplerate: 音频采样率转换库
package/libsidplay2: SID 芯片音乐播放库
package/libsilk: Skype SILK 语音编解码库
package/libsndfile: 音频文件读写库，支持 WAV、AIFF、FLAC 等多种格式
package/libsoundtouch: 音频变速、变调处理库
package/libsoxr: SoX 重采样库，高质量采样率转换
package/libvorbis: Ogg Vorbis 音频编解码库
package/mp4v2: MP4 容器格式读写库
package/openal: OpenAL 3D 音频 API 实现
package/opencore-amr: AMR-NB/AMR-WB 语音编解码库
package/opus: Opus 音频编解码库
package/opusfile: Opus 音频文件解析/读取库
package/portaudio: 跨平台音频 I/O 库
package/sbc: 蓝牙 SBC 音频编解码库
package/spandsp: 电话信号处理库，支持 DTMF、传真、调制解调等
package/speex: Speex 语音编解码库
package/speexdsp: SpeexDSP 音频处理库，含回声消除、降噪、AGC 等
package/taglib: 音频元数据标签读写库，支持 MP3、Ogg、FLAC、MP4 等
package/tinyalsa: 轻量级 ALSA 用户态库和工具，适合嵌入式音频调试
package/tremor: Ogg Vorbis 定点解码器，适合无浮点或低资源平台
package/vo-aacenc: VisualOn AAC 编码库
package/webrtc-audio-processing: WebRTC 音频处理库，含 AEC 回声消除、NS 降噪、AGC 自动增益等
```

10. **Compression and decompression**: 通用归档与压缩算法库. 为上层应用、固件打包、文件系统、游戏资源和数据传输提供压缩/解压能力
```
package/libarchive: 多格式归档/压缩库，支持 tar、cpio、zip、7z、ISO 及 gzip/bzip2/xz/zstd 等格式的读写
package/libmspack: 微软压缩格式解析库，支持 CAB、CHM、LIT 等格式的解压
package/libsquish: DXT/S3TC 纹理压缩与解压库，常用于游戏和图形资源
package/libzip: ZIP 归档读写库，支持创建、修改和解压 ZIP 文件
package/lz4: 极快的 LZ4 压缩算法库，侧重压缩/解压速度，常用于内核、内存和实时数据
package/lzo: LZO 压缩算法库，解压速度快、内存占用低，适合嵌入式场景
package/minizip: 轻量级 ZIP 读写库，提供 minizip/unzip 接口，常与 zlib 配合
package/snappy: Google 的 Snappy 快速压缩库，压缩/解压速度快，常用于数据库和日志场景
package/szip: 科学数据压缩库，常用于 HDF5 等科学计算数据
package/zlib: DEFLATE 压缩库，提供 gzip/zlib 格式的压缩与解压，是许多软件的基础依赖
package/zziplib: 从 ZIP 归档中读取文件的库，支持透明解压，常用于游戏资源和文档读取
```

11. **Crypto**: 加密, 签名
```
package/bearssl: 轻量级可移植 TLS/加密库，适合嵌入式环境，支持 TLS、X.509、哈希和公钥算法
package/beecrypt: C/C++ 加密库和工具集，提供哈希、分组密码、公钥算法等
package/botan: C++ 密码学库，提供 TLS、证书、哈希、分组/公钥加密等完整功能
package/ca-certificates: 系统根 CA 证书集合，供 TLS 客户端验证服务器证书
package/cryptodev: Linux 内核加密设备接口模块及用户态工具，用于访问硬件/软件加密加速
package/gcr: GNOME 加密证书和密钥存储/查看库，常与 GNOME Keyring 配合
package/gnutls: GNU TLS 库，提供 TLS/SSL、X.509、证书验证和加密算法支持
package/libargon2: Argon2 密码哈希库，用于安全存储口令
package/libassuan: GnuPG 组件间 IPC 通信库，供 GnuPG 相关程序使用
package/libb2: BLAKE2 哈希算法库，提供高速加密哈希
package/libgcrypt: GnuPG 使用的通用密码学库，提供哈希、对称/公钥加密等
package/libgpg-error: GnuPG 错误码和错误处理库，被 libgcrypt/libgpgme 等依赖
package/libgpgme: GnuPG Made Easy，提供操作 GnuPG 的高层 API
package/libkcapi: Linux 内核 Crypto API 的用户态访问库，用于调用内核加密算法
package/libksba: 处理 X.509 证书、CMS 和 S/MIME 的库，常用于 GnuPG 生态
package/libmhash: 哈希算法库，支持 MD5、SHA、RIPEMD 等多种摘要算法
package/libnss: Mozilla NSS 网络安全库，提供 TLS/SSL、证书和密码学支持
package/libolm: Olm/Megolm 端到端加密消息库，常用于 Matrix 等安全通信
package/libp11: PKCS#11 与 OpenSSL 的封装/桥接库，便于使用硬件令牌
package/libscrypt: scrypt 密码哈希库，用于抗暴力破解的口令存储
package/libsecret: Secret Service API 库，用于安全存储密码和密钥（GNOME Keyring 等）
package/libsha1: SHA-1 哈希算法库
package/libsodium: Sodium 现代密码学库，提供 NaCl 风格加密、签名、哈希和密钥交换
package/libssh: SSH 客户端/服务器库，支持 SSH 协议、认证和加密通道
package/libssh2: SSH2 协议客户端库，常用于实现 SFTP/SCP 和远程命令
package/libtomcrypt: 模块化密码学库，提供分组/流密码、哈希、公钥算法等
package/libuecc: 轻量级椭圆曲线密码（ECC）库
package/libxcrypt: 密码哈希 crypt(3) 实现库，提供多种口令哈希算法，替代传统 libcrypt
package/mbedtls: 轻量级嵌入式 TLS/SSL 和密码学库，支持 TLS、X.509、DTLS 等
package/nettle: 底层密码学库，提供哈希、对称/公钥算法，常被 GnuTLS 使用
package/openssl: 通用 TLS/SSL 和密码学工具库，提供证书、加密、摘要和命令行工具
package/pkcs11-helper: PKCS#11 辅助库，简化硬件令牌/智能卡与 OpenSSL 等集成
package/rhash: 哈希计算与校验库/工具，支持多种摘要和校验文件
package/tinydtls: 面向 CoAP/IoT 的轻量级 DTLS 库
package/tpm2-pkcs11: 将 TPM 2.0 作为 PKCS#11 令牌使用的桥接库
package/tpm2-tss: TPM 2.0 软件栈（TSS），提供访问 TPM 2.0 的库和工具
package/trousers: TPM 1.2 软件栈和守护进程，提供 TPM 访问接口
package/ustream-ssl: OpenWrt 风格的 TLS 抽象层，可在 OpenSSL/mbedTLS/wolfSSL 等后端间切换
package/wolfssl: 轻量级嵌入式 TLS/SSL 和密码学库，支持 TLS、DTLS、X.509 等
```
12. **Database**: 数据库
```
package/berkeleydb: 嵌入式键值数据库库，提供 Berkeley DB 的 API
package/cppdb: C++ 数据库访问抽象库，支持多种数据库后端
package/gdbm: GNU dbm，嵌入式键值数据库库，适合简单键值存储
package/hiredis: Redis 的 C 客户端库，用于连接和操作 Redis
package/kompexsqlite: C++ 的 SQLite 封装库，简化 SQLite 数据库操作
package/leveldb: Google 的嵌入式键值存储库，基于 LSM 树，适合高性能写场景
package/libdbi: 数据库抽象层库，为不同数据库提供统一访问接口
package/libdbi-drivers: libdbi 的数据库驱动集合，支持 MySQL、PostgreSQL、SQLite 等后端
package/libgit2: Git 核心库，可在程序中嵌入 Git 仓库操作能力
package/libmdbx: 高性能嵌入式键值数据库库，LMDB 的衍生实现
package/libodb: ODB C++ ORM 的运行时库，用于对象关系映射
package/libodb-boost: ODB 对 Boost 类型的支持库
package/libodb-mysql: ODB 的 MySQL 数据库支持
package/libodb-pgsql: ODB 的 PostgreSQL 数据库支持
package/libpqxx: PostgreSQL 的 C++ 客户端库
package/mongodb: MongoDB 文档数据库服务器及客户端工具
package/mysql: MySQL/MariaDB 数据库服务器和客户端工具
package/postgresql: PostgreSQL 关系数据库服务器和客户端工具
package/osm2pgsql: 将 OpenStreetMap 数据导入 PostgreSQL/PostGIS 的工具（依赖 PostgreSQL）
package/postgis: PostgreSQL 的空间数据库扩展，提供地理空间数据类型和函数（依赖 PostgreSQL）
package/redis: Redis 内存键值数据库服务器
package/rocksdb: Facebook 的嵌入式键值存储库，基于 LSM 树，适合高吞吐存储
package/sqlcipher: SQLite 的加密分支/扩展，提供加密数据库存储
package/sqlite: SQLite 嵌入式关系数据库库和命令行工具
package/timescaledb: PostgreSQL 的时间序列数据库扩展
package/unixodbc: ODBC 驱动管理器和工具，为应用程序提供统一的数据库访问接口
```
13. **Filesystem**: 文件监控、配置文件解析、用户态文件系统、锁文件/设备锁、NFS 客户端、sysfs 访问和游戏资源抽象
```
package/gamin: 文件变更监控库/守护进程，FAM（File Alteration Monitor）的开源替代实现，用于监视文件和目录变化
package/libconfig: C/C++ 配置文件解析库，支持结构化配置文件的读写
package/libconfuse: C 配置文件解析库，支持多种语法风格的配置文件读取与校验
package/libfuse: FUSE 2.x 用户态文件系统库，允许在用户空间实现文件系统
package/libfuse3: FUSE 3.x 用户态文件系统库，API 更新、功能更完善的用户态文件系统框架
package/liblockfile: 锁文件管理库，用于创建和管理锁文件以防止并发访问冲突
package/libnfs: NFS 客户端库，允许程序直接访问 NFS 共享，无需内核挂载
package/libsysfs: sysfs 访问库，用于从用户态读取 sysfs 中的设备与内核信息
package/lockdev: 设备锁管理库，用于串口等设备的独占访问和锁管理
package/physfs: 物理文件系统抽象库，常用于游戏，支持从 ZIP 等归档文件中透明读取资源
```
14. **Graphics**: 2D/3D 图形与 GUI 工具包、图像格式编解码与处理、字体/文本排版、OpenGL/OpenCL/DRM/VA-API 图形栈、Wayland/WPE/WebKit 显示与浏览器引擎、条码/二维码、PDF/元数据和 PipeWire 多媒体框架
```
package/assimp: 多格式 3D 模型导入/导出库，支持 FBX、OBJ、glTF 等
package/at-spi2-core: AT-SPI 无障碍辅助技术核心库和总线服务
package/atkmm: ATK 无障碍接口的 C++ 绑定
package/bayer2rgb-neon: 使用 ARM NEON 加速的 Bayer 图像到 RGB 转换库
package/bullet: 3D 物理碰撞检测与刚体/柔体仿真库
package/cairo: 2D 矢量图形绘制库，支持多种输出后端
package/cairomm: Cairo 的 C++ 绑定
package/chipmunk: 2D 物理引擎库
package/exempi: 读写 XMP 元数据的库
package/exiv2: 图像 EXIF/IPTC/XMP 元数据读写库和工具
package/fltk: 跨平台轻量级 C++ GUI 工具包
package/fontconfig: 字体配置和匹配库，管理系统字体
package/freetype: TrueType/OpenType 字体渲染库
package/gd: 动态生成 PNG/JPEG/GIF 等图像的图形库
package/gdk-pixbuf: 图像加载和缩放库，GTK 生态常用
package/giblib: 图像处理辅助库，常与 Imlib2 配合用于截图/显示
package/giflib: GIF 图像编解码库和工具
package/granite: elementary OS 的 GTK 扩展/UI 组件库
package/graphite2: 复杂文字排版和字体渲染引擎
package/gtkmm3: GTK3 的 C++ 绑定
package/gtksourceview: 带语法高亮的文本/源码编辑控件库
package/harfbuzz: 文本整形（shaping）引擎，处理复杂文字布局
package/ijs: Inkjet Server 打印机控制协议库
package/imlib2: 图像加载、渲染和处理库
package/intel-gmmlib: Intel 图形内存管理库，供媒体驱动使用
package/intel-mediadriver: Intel 媒体硬件编解码驱动
package/intel-mediasdk: Intel 媒体 SDK，提供硬件加速视频编解码接口
package/irrlicht: 实时 3D 引擎和图形库
package/jasper: JPEG-2000 图像编解码库和工具
package/jbig2dec: JBIG2 黑白图像解码库
package/jpeg: JPEG 图像编解码库和工具
package/kmsxx: KMS/DRM 的 C++ 封装库，用于显示和模式设置
package/lcms2: Little CMS 色彩管理库
package/lensfun: 镜头畸变/暗角等光学校正数据库和库
package/leptonica: 图像处理和 OCR 前处理库
package/lesstif: Motif API 的开源实现
package/libart: 2D 矢量图形渲染库（Libart_lgpl）
package/libdmtx: Data Matrix 二维条码编解码库
package/libdri2: Direct Rendering Infrastructure 2 相关库
package/libdrm: DRM（Direct Rendering Manager）用户态库
package/libdrm-cursor: DRM 光标相关支持库
package/libepoxy: OpenGL 函数加载与分发库，简化 GL/GLES 调用
package/libexif: EXIF 图像元数据解析库
package/libfm: PCManFM 文件管理器核心库
package/libfm-extra: libfm 的额外组件/扩展库
package/libfreeglut: OpenGL GLUT 工具包的开源替代实现
package/libfreeimage: 多格式图像加载/保存/处理库
package/libgdiplus: GDI+ 兼容库，常用于 Mono/.NET 图形
package/libgeotiff: GeoTIFF 地理空间图像格式库
package/libglade: 加载 Glade XML 界面描述文件的库
package/libglew: OpenGL 扩展加载库
package/libglfw: 创建窗口、OpenGL 上下文和处理输入的库
package/libglu: OpenGL Utility 库
package/libgta: GTA 图像格式读写库
package/libgtk2: GTK2 图形界面工具包
package/libgtk3: GTK3 图形界面工具包
package/libmediaart: 媒体封面/艺术图提取和管理库
package/libmng: MNG 动画图像格式库
package/libpng: PNG 图像编解码库
package/libqrencode: QR 码生成库
package/libraw: 数码相机 RAW 图像解码库
package/librsvg: SVG 图像渲染库
package/libsvg: SVG 解析库
package/libsvg-cairo: 基于 Cairo 的 SVG 渲染库
package/libsvgtiny: 轻量级 SVG 解析/渲染库
package/libva: VA-API 硬件视频加速接口库
package/libva-intel-driver: VA-API 的 Intel 硬件驱动
package/libvdpau: VDPAU 硬件视频解码接口库
package/libvips: 高性能图像处理库
package/libwpe: WPE WebKit 的通用后端库
package/menu-cache: 桌面应用菜单缓存库
package/opencl-clhpp: OpenCL C++ 头文件绑定
package/opencv3: OpenCV 3 计算机视觉库
package/opencv4: OpenCV 4 计算机视觉库
package/opengl: OpenGL 图形 API 相关虚拟包/头文件和库
package/openjpeg: JPEG-2000 图像编解码库
package/pango: 文本布局和渲染库
package/pangomm: Pango 的 C++ 绑定
package/pipewire: 多媒体流/音频/视频处理框架
package/pipewire-media-session: PipeWire 的媒体会话管理器
package/pixman: 像素操作和 2D 图像合成库
package/poppler: PDF 渲染和解析库
package/powervr: PowerVR GPU 驱动/用户态图形库
package/tiff: TIFF 图像格式库和工具
package/unclutter-xfixes: 自动隐藏 X11 鼠标指针的工具
package/waffle: OpenGL/GLES 上下文选择和配置库
package/wayland: Wayland 显示服务器协议库
package/wayland-protocols: Wayland 扩展协议定义
package/wayland-utils: Wayland 信息查看和调试工具
package/waylandpp: Wayland 协议的 C++ 绑定
package/webkitgtk: GTK 版 WebKit 浏览器引擎
package/webp: WebP 图像编解码库
package/wireplumber: PipeWire 的会话和策略管理器
package/wlroots: 构建 Wayland 合成器的基础库
package/woff2: WOFF2 字体压缩/转换库
package/wpebackend-fdo: WPE WebKit 的 FDO 后端
package/wpewebkit: WPE 版 WebKit 浏览器引擎
package/zbar: 一维/二维条码扫描库和工具
package/zxing-cpp: 条码/二维码识别 C++ 库
```


15. **Hardware handling**: 硬件外设访问与协议库
```
package/acsccid: ACS 智能卡读卡器的 CCID/PC-SC 驱动，供 pcsc-lite 识别和访问 ACS USB 智能卡读卡器
package/bcm2835: Broadcom BCM2835 的 GPIO/I2C/SPI 用户态访问库，常用于 Raspberry Pi 等平台
package/c-periphery: 嵌入式 Linux 外设 I/O 库，提供 GPIO、I2C、SPI、串口、PWM 等统一接口
package/ccid: 通用 USB CCID 智能卡读卡器驱动/IFD Handler，配合 pcsc-lite 使用
package/dtc: Device Tree Compiler，设备树源文件（.dts）与二进制设备树（.dtb）的编译/反编译工具
package/gnu-efi: 开发 EFI/UEFI 应用程序和驱动的库与头文件
package/hackrf: HackRF 软件定义无线电（SDR）的库和工具
package/hidapi: 跨平台 HID 设备访问库，用于与 USB HID 设备通信
package/jitterentropy-library: 基于 CPU 执行抖动采集熵的随机数/熵源库
package/lcdapi: LCDproc 客户端 API 库，用于与 LCDd 守护进程通信并在 LCD 上显示信息
package/let-me-create: 面向 Intel Galileo/Edison 的外设访问库，基于 MRAA 简化 GPIO/I2C/SPI 及 Click 板操作
package/libaio: Linux 原生异步 I/O（AIO）库
package/libatasmart: 读取 ATA/SATA 硬盘 S.M.A.R.T. 健康信息的库
package/libblockdev: 块设备管理库，支持分区、文件系统、LVM、加密等操作
package/libcec: HDMI-CEC 控制库，用于通过 HDMI 控制电视/音响等设备
package/libfreefare: Mifare 系列 NFC 卡操作库
package/libftdi: FTDI USB 转串口芯片的旧版用户态库（libftdi 0.x）
package/libftdi1: FTDI USB 转串口/MPSSE 芯片的现代用户态库（libftdi1）
package/libgphoto2: 数码相机访问与控制库，支持下载照片、远程拍摄等
package/libgpiod: Linux GPIO 字符设备接口库和工具，用于现代 GPIO 访问
package/libgudev: libudev 的 GObject 绑定库
package/libhid: HID 设备访问库（较旧实现）
package/libiio: Linux IIO（Industrial I/O）子系统用户态访问库，用于传感器、ADC/DAC 等
package/libinput: 输入设备处理库，Wayland/X11 常用，负责触摸、鼠标、键盘事件处理
package/libiqrf: IQRF 无线通信模块访问库
package/libllcp: NFC LLCP（Logical Link Control Protocol）协议库
package/libmbim: MBIM 移动宽带调制解调器协议库
package/libnfc: NFC 近场通信库，支持读卡器、卡片和协议操作
package/libpciaccess: PCI 设备用户态访问库
package/libphidget: Phidgets USB 传感器和控制设备访问库
package/libpri: PRI ISDN 电话协议库，常用于 Asterisk 等电话系统
package/libqmi: QMI 移动宽带调制解调器协议库
package/libqrtr-glib: Qualcomm QRTR IPC 机制的 GLib 封装库
package/libraw1394: IEEE 1394（FireWire）用户态访问库
package/librtas: PowerPC RTAS（Run-Time Abstraction Services）访问库
package/librtlsdr: RTL-SDR 软件定义无线电接收库
package/libserial: C++ 串口通信库
package/libserialport: 跨平台串口访问库
package/libsigrok: sigrok 逻辑分析仪/测试测量仪器核心库
package/libsigrokdecode: sigrok 协议解码库，用于解析逻辑分析仪采集的数据
package/libsoc: 嵌入式 Linux 外设访问库，提供 GPIO、SPI、I2C 等接口
package/libss7: SS7 电话信令协议库
package/libusb: 跨平台 USB 设备访问库
package/libusb-compat: libusb 0.1 API 兼容层，用于旧程序
package/libusbgx: USB Gadget 配置库，用于在设备端配置 USB 功能
package/libv4l: Video4Linux 用户态库和工具，提供视频采集与格式转换支持
package/libxkbcommon: XKB 键盘布局处理库，Wayland/X11 常用
package/mraa: Intel 低层 I/O 通信库，提供 GPIO、I2C、SPI、PWM 等统一接口
package/mtdev: 多点触控（MT）设备事件转换库
package/ne10: 面向 ARM NEON 的优化数学/信号处理库，提供 FFT、矩阵、图像处理等函数
package/neardal: NFC neard D-Bus API 的 GLib 封装库
package/owfs: 1-Wire 总线文件系统、库和工具，用于访问 1-Wire 设备
package/pcsc-lite: PC/SC 智能卡访问中间件，为应用程序提供统一智能卡接口
package/tslib: 触摸屏输入库，常用于嵌入式触摸屏校准和事件处理
package/uhd: USRP Hardware Driver，Ettus USRP 软件定义无线电硬件驱动和库
package/urg: 北阳（Hokuyo）URG 系列激光雷达的 SCIP 协议访问库
```

16. **JSON/XML**: JSON、XML、YAML、BSON、RDF、UCL 等结构化数据格式的解析
```
package/benejson: C 语言 JSON 解析与序列化库
package/cjson: 超轻量级 C JSON 解析库，适合资源受限环境
package/expat: 流式 XML 解析库，常用于解析 XML 文档
package/jansson: C 语言 JSON 编解码库
package/jose: JOSE（JSON Object Signing and Encryption）库，支持 JWT/JWS/JWE/JWK 等
package/jsmn: 极简 JSON 解析器，不分配内存，适合嵌入式
package/json-c: C 语言 JSON 解析与生成库，广泛用于 Linux 生态
package/json-for-modern-cpp: nlohmann/json，现代 C++ JSON 库，头文件即可用
package/json-glib: 基于 GLib/GObject 的 JSON 解析与生成库
package/jsoncpp: C++ JSON 解析与生成库
package/libbson: BSON 数据格式库，MongoDB 生态常用
package/libfastjson: 高性能 JSON 库，常用于 rsyslog 等
package/libjson: 较早的 C 语言 JSON 库
package/libroxml: 轻量级 XML 解析库，适合嵌入式
package/libucl: UCL（Universal Configuration Language）配置格式解析库
package/libxml2: 功能完整的 XML 解析与操作库，提供 XPath、DTD 等支持
package/libxmlpp: libxml2 的 C++ 绑定
package/libxmlrpc: XML-RPC 协议客户端/服务器库
package/libxslt: 基于 libxml2 的 XSLT 转换库
package/libyaml: YAML 解析与生成库
package/mxml: 小型 XML 解析/生成库，适合嵌入式
package/pugixml: 轻量高性能 C++ XML 解析库
package/rapidjson: 高性能 C++ JSON 解析/生成库
package/rapidxml: 高性能 C++ XML 解析库，头文件即可用
package/raptor: RDF/XML 等语义网数据格式的解析与序列化库
package/tinyxml: 小型 C++ XML 解析库
package/tinyxml2: TinyXML 的改进版，API 更简洁
package/valijson: 基于 JSON Schema 的 JSON 验证库
package/xerces: Apache Xerces-C++ XML 解析库，支持 DOM/SAX
package/xml-security-c: XML 签名与加密安全库
package/yajl: 流式 JSON 解析库，适合事件驱动解析
package/yaml-cpp: C++ YAML 解析与生成库
```

17. **Logging**: 日志框架和日志相关库
```
package/glog: Google 的 C++ 日志库，提供分级日志、条件日志、CHECK 宏和日志文件管理
package/liblog4c-localtime: log4c 的本地时间版本，C 语言 log4j 风格日志库，按本地时间处理日志时间戳
package/liblogging: 系统日志（syslog）相关库，提供 RFC 3195 等 syslog 协议支持和日志发送接口
package/log4cplus: C++ 日志库，log4j 风格，支持多种 Appender、Layout 和日志级别
package/log4cpp: C++ 日志库，log4j 风格，提供灵活的日志分类和输出配置
package/log4cxx: Apache log4cxx，C++ 版 log4j，功能完整的日志框架
package/log4qt: Qt 环境下的 log4j 风格日志库，便于 Qt 应用集成日志功能
package/opentracing-cpp: OpenTracing 的 C++ API 库，用于分布式追踪和链路埋点（严格说不是日志库，常与日志/监控配合）
package/spdlog: 高性能 header-only C++ 日志库，支持异步日志、多种 sink 和格式化输出
package/zlog: C 语言高性能日志库，支持日志分级、分类、轮转和多种输出目标
```

18. **Multimedia**: 多媒体
```
package/bitstream: 提供 H.264/H.265 等码流解析相关功能，用于从原始码流中提取 NAL 单元和参数集信息
package/dav1d: 高性能 AV1 视频解码库，专注于快速软件解码
package/kvazaar: 开源 HEVC/H.265 软件编码器库
package/libaacs: AACS 蓝光内容保护解密库，用于播放受 AACS 保护的蓝光光盘
package/libass: ASS/SSA 字幕渲染库，常用于视频播放器显示字幕
package/libbdplus: BD+ 蓝光内容保护解密库，配合 libaacs 播放蓝光
package/libbluray: 蓝光光盘（BDMV）读取与导航库
package/libcamera: Linux 摄像头栈的用户态库，提供对 V4L2/媒体控制器的统一访问和图像处理
package/libcamera-apps: 基于 libcamera 的示例/实用应用程序，如拍照、录像、预览
package/libdcadec: DTS 音频（DCA）解码库
package/libdvbcsa: DVB 通用加扰算法（CSA）实现库，用于数字电视条件接收解密
package/libdvbpsi: DVB PSI/SI 表解析与生成库，用于数字电视流分析
package/libdvbsi: DVB SI 表解析库，用于处理数字电视服务信息
package/libdvdcss: DVD CSS 内容解密库，用于播放加密 DVD
package/libdvdnav: DVD 导航库，处理 DVD 菜单、章节和播放控制
package/libdvdread: DVD 光盘读取库，访问 DVD 的 VOB/IFO 数据
package/libebml: EBML（Extensible Binary Meta Language）解析库，Matroska/WebM 容器的基础
package/libhdhomerun: HDHomeRun 网络电视调谐器访问库
package/libimxvpuapi: NXP i.MX VPU 硬件视频编解码 API 封装库
package/libmatroska: Matroska（MKV）容器格式读写库
package/libmms: MMS（Microsoft Media Server）流协议客户端库
package/libmpeg2: MPEG-1/MPEG-2 视频解码库
package/libogg: Ogg 容器格式库，用于封装 Vorbis、Opus、Theora 等
package/libopenh264: Cisco 开源的 H.264 软件编解码库
package/libopusenc: Opus 音频编码封装库，简化 Opus 编码流程
package/libtheora: Theora 视频编解码库
package/libudfread: UDF 文件系统读取库，常用于读取蓝光/DVD 镜像中的文件
package/libvpx: VP8/VP9 视频编解码库，WebM 生态核心
package/libyuv: 图像格式转换与缩放库，常用于摄像头/YUV 数据处理
package/live555: RTSP/RTP/RTCP 流媒体服务器和客户端库
package/mediastreamer: 媒体流处理库，常用于 VoIP/SIP 音频视频流（Linphone 生态）
package/x264: H.264/AVC 软件编码器库
package/x265: H.265/HEVC 软件编码器库
```

19. **Networking**: 网络
```
package/agentpp: SNMP++ / Agent++ 库，用于开发 SNMP 代理和管理应用
package/azmq: ZeroMQ 的 Boost.Asio 风格 C++ 绑定库
package/azure-iot-sdk-c: Azure IoT 设备端 C SDK，用于连接 Azure IoT Hub
package/batman-adv: B.A.T.M.A.N. Advanced 内核模块，提供链路层网状网络
package/belle-sip: SIP 协议栈库，用于 VoIP/SIP 应用
package/bluez5_utils-headers: BlueZ5 蓝牙协议栈开发头文件
package/c-ares: 异步 DNS 解析库，常用于非阻塞网络程序
package/cgic: C 语言 CGI 库，用于编写 Web CGI 程序
package/cppzmq: ZeroMQ 的 C++ 绑定库
package/curlpp: libcurl 的 C++ 封装库
package/czmq: ZeroMQ 的高层 C 绑定库，提供更易用的消息模式
package/daq, daq3: Snort/IDS 使用的数据采集抽象库
package/davici: CalDAV/CardDAV 客户端库，用于访问日历和联系人
package/enet: 可靠 UDP 网络通信库，常用于游戏
package/filemq: 基于 ZeroMQ 的文件消息队列/分发库
package/flickcurl: Flickr Web API 的 C 客户端库
package/fmlib: FM 收音机芯片驱动/控制库，常用于 Si47xx 等 FM 接收器
package/freeradius-client: RADIUS 客户端库，用于认证、授权和计费
package/gensio: 通用串行/网络 I/O 库，统一串口、TCP、TLS 等访问
package/geoip: 旧版 GeoIP 数据库查询库，根据 IP 获取地理位置
package/glib-networking: GLib 的网络扩展，提供 TLS、代理和 GIO 网络支持
package/grpc: 高性能 RPC 框架，支持 Protobuf 和多种语言绑定
package/gssdp: SSDP 协议库，用于 UPnP 设备发现
package/gupnp: UPnP 设备/控制点开发库
package/gupnp-av: UPnP AV 媒体浏览和播放控制库
package/gupnp-dlna: UPnP DLNA 媒体元数据/profile 支持库
package/ibrcommon: DTN（延迟容忍网络）公共基础库
package/ibrdtn: DTN 协议栈库，用于中断容忍网络通信
package/libcgi: C 语言 CGI 库
package/libcgicc: C++ CGI 库
package/libcoap: CoAP 协议库，用于受限 IoT 设备通信
package/libcpprestsdk: Microsoft C++ REST SDK，提供 HTTP/WebSocket 客户端与服务端
package/libcurl: 多协议客户端传输库，支持 HTTP/HTTPS/FTP/RTSP 等
package/libdnet: 网络数据包构造、发送和过滤库
package/libeXosip2: SIP 用户代理库，基于 libosip2
package/libfcgi: FastCGI 库，用于编写 FastCGI 应用
package/libgsasl: SASL 认证框架库，支持多种认证机制
package/libhtp: HTTP 协议解析库，常用于 IDS/IPS
package/libhttpparser: 轻量级 HTTP 请求/响应解析库
package/libhttpserver: C++ 嵌入式 HTTP 服务器库
package/libidn: 国际化域名（IDN）旧版库
package/libidn2: 国际化域名（IDN）现代库
package/libiscsi: iSCSI 客户端库，用于访问 iSCSI 存储
package/libkrb5: Kerberos 5 认证库
package/libldns: DNS 解析和操作库
package/libmaxminddb: MaxMind GeoIP2 数据库读取库
package/libmbus: M-Bus（仪表总线）协议库
package/libmemcached: Memcached 客户端库
package/libmicrohttpd: 嵌入式 HTTP 服务器库，常用于小型 Web 服务
package/libminiupnpc: UPnP IGD 客户端库，用于 NAT 端口映射
package/libmnl: Netlink 消息构造与解析库
package/libmodbus: Modbus 协议库，支持 RTU/TCP
package/libmodsecurity: ModSecurity Web 应用防火墙（WAF）库
package/libnatpmp: NAT-PMP 客户端库，用于端口映射
package/libndp: 邻居发现协议（NDP）库
package/libnet: 网络数据包构造与注入库
package/libnetconf2: NETCONF 协议客户端/服务器库
package/libnetfilter_acct: Netfilter 流量计费库
package/libnetfilter_conntrack: Netfilter 连接跟踪库
package/libnetfilter_cthelper: Netfilter 连接跟踪助手库
package/libnetfilter_cttimeout: Netfilter 连接跟踪超时库
package/libnetfilter_log: Netfilter 日志库
package/libnetfilter_queue: Netfilter 数据包队列库
package/libnfnetlink: Netfilter netlink 通信库
package/libnftnl: nftables netlink 库
package/libnice: ICE/NAT 穿透库，常用于 WebRTC
package/libnids: 网络入侵检测系统（NIDS）库
package/libnl: Netlink 协议库
package/libnpupnp: UPnP 库（npupnp）
package/liboauth: OAuth 1.0 客户端库
package/liboping: ICMP ping 库
package/libosip2: SIP 协议栈基础库
package/libpagekite: PageKite 隧道客户端库
package/libpcap: 网络抓包库，tcpdump/Wireshark 等使用
package/libpjsip: PJSIP SIP/VoIP 协议栈库
package/libpsl: 公共后缀列表（Public Suffix List）查询库
package/librelp: RELP 日志传输协议库
package/librsync: rsync 算法库，用于文件差分同步
package/libshairplay: AirPlay 音频服务器库
package/libshout: Icecast/Shoutcast 流媒体客户端库
package/libsocketcan: SocketCAN 库，用于 CAN 总线通信
package/libsoup: HTTP 客户端/服务器库，GNOME 生态常用
package/libsrt: SRT 安全可靠传输协议库
package/libsrtp: SRTP 安全 RTP 库
package/libstrophe: XMPP 客户端库
package/libteam: 网络链路聚合（team）控制库
package/libtelnet: Telnet 协议库
package/libtirpc: ONC RPC 库
package/libtorrent: BitTorrent 协议库（旧版）
package/libtorrent-rasterbar: BitTorrent 协议库（Rasterbar 版）
package/libuev: 轻量级事件循环库
package/libuhttpd: 轻量级 HTTP 服务器库
package/libupnp: UPnP 设备/控制点库
package/libupnpp: UPnP 的 C++ 封装库
package/liburiparser: URI 解析库
package/libuwsc: WebSocket 客户端库
package/libvncserver: VNC 服务器库
package/libwebsock: WebSocket 库
package/libwebsockets: 轻量级 WebSocket 库，也支持 HTTP/2
package/libyang: YANG 数据建模语言解析库
package/lksctp-tools: SCTP 协议工具和库
package/mbuffer: 网络流缓冲/速率控制工具
package/mongoose: 嵌入式 HTTP/WebSocket 服务器/客户端库
package/nanomsg: 可扩展消息队列/套接字库
package/neon: HTTP/WebDAV 客户端库
package/netopeer2: NETCONF 服务器，基于 libnetconf2 和 sysrepo
package/nghttp2: HTTP/2 协议库和工具
package/norm: NORM 可靠组播协议库
package/nss-mdns: mDNS/DNS-SD 的 NSS 模块，支持 .local 主机名解析
package/nss-myhostname: 本地主机名解析 NSS 模块
package/nss-pam-ldapd: LDAP 的 NSS/PAM 模块，用于集中账户认证
package/omniorb: CORBA ORB 实现库和工具
package/open62541: OPC UA 协议栈库
package/openldap: LDAP 目录服务库和工具
package/openmpi: MPI 并行计算库和工具
package/openpgm: PGM 可靠组播协议库
package/openzwave: Z-Wave 家庭自动化协议库
package/ortp: RTP/RTCP 协议库
package/paho-mqtt-c, paho-mqtt-cpp: Eclipse Paho MQTT C/C++ 客户端库
package/pistache: C++ REST/HTTP 框架
package/qdecoder: CGI 查询字符串解析库
package/qpid-proton: AMQP 消息协议库
package/rabbitmq-c: RabbitMQ/AMQP 客户端库
package/resiprocate: SIP 协议栈和 VoIP 组件
package/restclient-cpp: C++ REST/HTTP 客户端库
package/rtmpdump: RTMP 流媒体下载/播放工具和库
package/siproxd: SIP 代理/ALG 守护进程
package/slirp: 用户态网络协议栈，常用于 QEMU 等
package/snmppp: SNMP++ 库，用于 SNMP 管理应用开发
package/sofia-sip: SIP 协议栈库
package/sysrepo: YANG 配置数据存储和 NETCONF 后端
package/thrift: Apache Thrift RPC 框架
package/usbredir: USB 重定向协议库，常用于虚拟机/USB over IP
package/wampcc: WAMP（Web Application Messaging Protocol）库
package/websocketpp: C++ WebSocket 库
package/zeromq: 高性能异步消息队列/套接字库
package/zmqpp: ZeroMQ 的 C++ 封装库
package/zyre: 基于 ZeroMQ 的集群发现和通信库
```

20. **Other**: 通用基础库与开发支撑库
```
package/apr: Apache Portable Runtime，Apache 项目使用的跨平台基础库
package/apr-util: APR 的工具扩展库，提供数据库、XML、加密、LDAP 等辅助功能
package/argp-standalone: GNU argp 命令行参数解析库的独立实现
package/armadillo: C++ 线性代数与科学计算库
package/atf: Automated Testing Framework，自动化测试框架库
package/avro-c: Apache Avro 数据序列化格式的 C 实现
package/bctoolbox: Belledonne 通信基础工具库，常用于 VoIP/SIP 生态
package/bdwgc: Boehm-Demers-Weiser 垃圾回收器，为 C/C++ 提供 GC
package/belr: Belledonne 的 SIP/通信消息解析库
package/boost: 大型 C++ 通用库集合，覆盖容器、算法、网络、线程等
package/c-capnproto: Cap'n Proto 序列化/RPC 框架的 C 实现
package/capnproto: 高性能数据序列化与 RPC 框架
package/cctz: 时区与日期时间计算库
package/cereal: C++ 序列化库，支持 JSON/XML/二进制等归档
package/clang: LLVM 的 C/C++/Objective-C 编译器前端
package/cmocka: C 语言单元测试框架
package/cppcms: C++ Web 应用开发框架
package/cracklib: 密码强度检查库
package/dawgdic: 基于 DAWG 的词典与字符串检索库
package/ding-libs: SSSD 等项目使用的通用 C 工具库集合
package/double-conversion: 浮点数与字符串之间的快速转换库
package/eigen: C++ 线性代数模板库
package/elfutils: ELF 文件操作、调试信息解析和工具集
package/ell: Embedded Linux Library，嵌入式 Linux 基础库
package/fftw: 快速傅里叶变换（FFT）库
package/flann: 快速近似最近邻搜索库
package/flatbuffers: Google 高性能序列化库
package/flatcc: FlatBuffers 的 C 实现
package/gconf: GNOME 配置存储系统
package/gflags: Google 命令行参数解析库
package/gli: OpenGL 图像/纹理压缩相关库
package/glibmm: GLib 的 C++ 绑定
package/glm: OpenGL 数学库，提供向量、矩阵等类型
package/gmp: GNU 多精度算术库
package/gobject-introspection: 生成 GObject 语言绑定的 introspection 数据
package/gsl: GNU 科学计算库
package/gtest: Google C++ 单元测试框架
package/gumbo-parser: Google 的 HTML5 解析库
package/ifuse: 通过 FUSE 访问 iOS 设备文件系统的工具/库
package/jemalloc: 高性能内存分配器
package/lapack: 线性代数计算库
package/libabseil-cpp: Abseil C++ 通用基础库
package/libargtable2: C 语言命令行参数解析库
package/libarm-memhook: ARM 平台内存分配钩子/调试库
package/libasio: 异步 I/O 库（Asio）
package/libatomic_ops: 原子操作库
package/libavl: AVL 树数据结构库
package/libb64: Base64 编解码库
package/libbacktrace: 调用栈回溯库
package/libbsd: BSD 兼容函数库
package/libbytesize: 字节大小解析与格式化库
package/libcap: POSIX capabilities 操作库
package/libcap-ng: 简化 capabilities 操作的库
package/libcgroup: cgroup 控制库
package/libclc: OpenCL C 库
package/libcofi: C 语言通用工具/配置相关库（较少见）
package/libcorrect: 纠错码编解码库
package/libcrossguid: 跨平台 GUID/UUID 生成库
package/libcsv: CSV 文件解析库
package/libdaemon: 守护进程化（daemonize）库
package/libeastl: EASTL，Electronic Arts 的标准模板库实现
package/libee: 事件表达式库，常用于 rsyslog 生态
package/libev: 高性能事件循环库
package/libevdev: evdev 输入设备访问库
package/libevent: 事件通知与异步 I/O 库
package/libffi: 外部函数接口（FFI）库
package/libgee: GObject 集合与数据结构库
package/libgeos: 几何计算与空间操作库
package/libglib2: GLib 基础工具库
package/libglob: 通配符匹配库
package/libical: iCalendar 解析与生成库
package/libimobiledevice: iOS 设备通信库
package/libimobiledevice-glue: libimobiledevice 公共辅助库
package/libite: 小型通用 C 工具库
package/liblinear: 线性分类与机器学习库
package/libloki: Loki C++ 模板/设计模式库
package/libnpth: 可移植线程库，GnuPG 生态使用
package/libnspr: Netscape Portable Runtime，跨平台基础库
package/libosmium: OpenStreetMap 数据处理库
package/libpfm4: 性能监控计数器（PMU）访问库
package/libplatform: 平台抽象/基础支持库
package/libplist: Apple plist 文件解析库
package/libpthread-stubs: pthread 桩库，用于无 pthread 平台
package/libpthsem: 带信号量支持的 pthread 库
package/libpwquality: 密码质量检查库
package/libqb: 高性能 IPC、日志和事件库
package/libseccomp: seccomp 系统调用过滤库
package/libsigc: C++ 信号/槽库
package/libsigsegv: 段错误捕获与处理库
package/libspatialindex: 空间索引库
package/libtalloc: 层次化内存分配器
package/libtasn1: ASN.1 编解码库
package/libtommath: 大整数数学库
package/libtpl: 数据序列化库
package/libtsm: 终端状态机库
package/libubox: OpenWrt 通用工具库
package/libuci: OpenWrt 统一配置接口库
package/libunwind: 调用栈展开库
package/liburcu: 用户态 RCU（Read-Copy-Update）库
package/libuv: 异步 I/O 与事件循环库
package/libusbmuxd: iOS USB 多路复用守护进程库
package/lightning: GNU Lightning，JIT 汇编代码生成库
package/linux-pam: Linux 可插拔认证模块（PAM）
package/libpam-nfc: PAM 的 NFC 认证插件
package/libpam-radius-auth: PAM 的 RADIUS 认证插件
package/libpam-tacplus: PAM 的 TACACS+ 认证插件
package/liquid-dsp: 数字信号处理库
package/llvm: LLVM 编译器基础设施与工具链
package/lttng-libust: LTTng 用户态追踪库
package/matio: MATLAB MAT 文件读写库
package/mpc: 多精度复数运算库
package/mpdecimal: 十进制浮点运算库
package/mpfr: 多精度浮点运算库
package/mpir: 多精度整数运算库
package/msgpack: MessagePack 序列化库
package/mtp: MTP（媒体传输协议）库
package/musl-compat-headers: musl 兼容头文件
package/musl-fts: musl 的 fts 目录遍历实现
package/oem: OEM 相关库/工具（具体用途较少见）
package/openblas: 优化的 BLAS 线性代数库
package/orc: Oil Runtime Compiler，多媒体处理优化库
package/p11-kit: PKCS#11 模块管理与加载库
package/poco: C++ 网络、工具和框架类库
package/protobuf: Protocol Buffers 序列化库
package/protobuf-c: Protocol Buffers 的 C 实现
package/protozero: 轻量级 Protocol Buffers 解析库
package/qhull: 计算几何与凸包库
package/qlibc: C 通用数据结构与工具库
package/riemann-c-client: Riemann 监控系统客户端库
package/shapelib: ESRI Shapefile 读写库
package/skalibs: 小型 C 工具库集合
package/sphinxbase: 语音识别基础库（PocketSphinx 生态）
package/startup-notification: 启动通知协议库
package/tinycbor: 轻量级 CBOR 编解码库
package/tz: 时区工具
package/tzdata: 时区数据库
package/uvw: libuv 的 C++ 封装库
package/xapian: 全文搜索引擎库
```

21. **Security**: 安全
```
package/libapparmor: AppArmor 用户态库，提供与 AppArmor 安全模块交互的 API，用于加载/管理策略和查询访问控制状态
package/libselinux: SELinux 用户态核心库，提供安全上下文、策略查询、文件/进程标签等 API
package/libsemanage: SELinux 策略管理库，用于管理 SELinux 用户、角色、布尔值、文件上下文等策略数据库
package/libsepol: SELinux 策略编译与表示库，供 libselinux/libsemanage 等使用，处理二进制策略和策略模块
package/safeclib: Safe C Library，提供带边界检查的安全字符串/内存函数（如 memcpy_s、strcpy_s），减少缓冲区溢出风险
package/softhsm2: SoftHSM v2，软件实现的 PKCS#11 密码令牌，可用于测试和部署中替代硬件安全模块（HSM）
```

22. **Text and terminal handling**: 文本处理、字符串操作、正则匹配、字符编码/Unicode、终端行编辑与文本 UI、命令行解析和配置编辑
```
package/augeas: 配置文件和配置项编辑库，提供 API 以结构化方式读取和修改系统配置文件
package/enchant: 拼写检查库，支持多种后端拼写检查器
package/fmt: {fmt} 现代 C++ 格式化库，提供类似 Python str.format 的格式化能力
package/fstrcmp: 模糊字符串比较库，用于计算字符串相似度
package/icu: International Components for Unicode，提供 Unicode、国际化、本地化、排序、日期和文本处理支持
package/inih: 轻量级 INI 配置文件解析库
package/libcli: 用于在 C 程序中构建命令行界面（CLI）的库，支持 Cisco 风格命令语法
package/libedit: BSD 风格的行编辑库，提供历史记录、补全和编辑功能
package/libenca: 字符编码检测库，用于判断文本文件的编码
package/libestr: 基础字符串处理库，提供字符串操作和转义等工具，常用于 rsyslog 生态
package/libfribidi: Unicode 双向文本（Bidi）处理库，用于正确显示阿拉伯语、希伯来语等从右到左文字
package/libiconv: 字符集转换库，用于在不同字符编码之间转换文本
package/libunistring: Unicode 字符串处理库，提供规范化、大小写转换、宽度计算等功能
package/linenoise: 极简命令行行编辑库，提供历史记录和补全
package/ncurses: 终端屏幕控制和文本用户界面库，提供光标、窗口、颜色和键盘处理
package/newt: 基于 S-Lang 的文本模式窗口和对话框库，常用于安装程序和配置界面
package/oniguruma: 正则表达式库，支持多种语法和 Unicode
package/pcre: Perl Compatible Regular Expressions，PCRE 正则表达式库
package/pcre2: PCRE2，PCRE 的下一代实现，提供更完善的 API 和 Unicode 支持
package/popt: 命令行选项解析库，支持短选项、长选项和配置文件解析
package/re2: Google 的正则表达式库，强调线性时间匹配和安全性
package/readline: GNU 行编辑库，提供命令行编辑、历史记录和补全
package/slang: S-Lang 编程库，提供终端屏幕控制、键盘输入和文本处理
package/tclap: Templatized C++ Command Line Parser，C++ 命令行参数解析模板库
package/utf8proc: UTF-8 处理库，提供 Unicode 规范化、大小写映射、字符分类和字素处理
```

23. **Mail**: 邮件服务器、邮件传输代理、邮件拉取/发送工具和邮件客户端
```
ackage/dovecot: IMAP/POP3 邮件服务器，提供邮件存储、检索和投递服务，常用于自建邮件系统
package/exim: 功能完整的邮件传输代理（MTA），负责接收、路由和投递邮件，可替代 Sendmail
package/fetchmail: 邮件拉取工具，通过 POP3/IMAP 等协议从远程邮箱下载邮件并转发到本地邮件系统
package/heirloom-mailx: 传统命令行邮件客户端，用于在终端中发送、接收和阅读邮件
package/libesmtp: 轻量级 SMTP 客户端库，供应用程序实现邮件发送功能
package/msmtp: 轻量级 SMTP 客户端，常作为 sendmail 替代品，把本地邮件转发到外部 SMTP 服务器
package/mutt: 经典命令行邮件客户端，支持 MIME、附件、PGP/GPG、IMAP/POP3 等
package/sylpheed: 轻量级图形界面邮件客户端，支持 IMAP/POP3、SMTP 和邮件过滤
```

24. **Miscellaneous**: 加密与安全（aespipe、clamav、haveged）、系统监控与采集（collectd、collectl、netdata）、软件无线电（gnuradio、gqrx、gr-osmosdr、rtl_433）、家庭自动化/IoT（domoticz）、虚拟化（qemu）、文档处理（qpdf）、桌面/字体/MIME 数据（googlefontdirectory、gsettings-desktop-schemas、shared-mime-info、mobile-broadband-provider-info）、地图（proj）、计算工具（bc）、同步服务（taskd）、Windows 兼容层（wine）和加密货币（bitcoin、xmrig）
```
package/aespipe: 基于 AES 的加密/解密管道工具，可用于加密备份、磁盘镜像等数据流
package/bc: 任意精度计算器语言/命令行工具，常用于脚本中的数学计算
package/bitcoin: Bitcoin Core 节点与钱包软件
package/clamav: 开源杀毒引擎和命令行扫描工具，用于检测恶意软件
package/collectd: 系统统计信息采集守护进程，支持 CPU、内存、磁盘、网络等指标并通过插件输出
package/collectl: 系统性能数据采集工具，可收集 CPU、磁盘、网络、内存等多维度指标
package/domoticz: 家庭自动化/物联网控制平台，支持多种传感器和设备协议
package/empty: 用于在伪终端中运行程序并等待其完成的轻量工具，常用于脚本和测试场景
package/gnuradio: 软件定义无线电（SDR）开发框架，提供信号处理模块和流图运行环境
package/googlefontdirectory: Google Fonts 字体目录/字体集合
package/gqrx: 基于 GNU Radio 和 Qt 的软件定义无线电接收器图形界面
package/gr-osmosdr: GNU Radio 的 OsmoSDR 源/宿模块，支持 RTL-SDR、HackRF、USRP 等多种 SDR 硬件
package/gsettings-desktop-schemas: GNOME 桌面 GSettings 配置模式集合
package/haveged: 基于 CPU 执行抖动采集熵的守护进程，为系统提供随机数熵源
package/linux-syscall-support: Breakpad/Crashpad 使用的 Linux 系统调用支持库
package/mobile-broadband-provider-info: 移动宽带运营商配置信息数据库，供 ModemManager 等使用
package/netdata: 实时系统与应用程序监控工具，提供 Web 仪表盘和多种告警后端
package/proj: 地图投影与坐标转换库/工具
package/qemu: 通用机器模拟器和虚拟化工具，可模拟多种 CPU 架构并运行虚拟机
package/qpdf: PDF 转换、加密、解密、拆分合并和检查工具/库
package/rtl_433: 使用 RTL-SDR 接收并解码 433/315/868/915 MHz 等频段无线设备信号的工具
package/shared-mime-info: freedesktop.org 共享 MIME 类型数据库和更新工具
package/sunwait: 根据经纬度计算并等待日出/日落等太阳事件的工具
package/taskd: Taskwarrior 的同步服务器，用于多设备间同步任务数据
package/wine: Windows API 兼容层，用于在 Linux 上运行 Windows 应用程序
package/xmrig: 高性能 Monero（XMR）等加密货币挖矿程序
package/xutil_util-macros: X.Org 构建系统使用的 autoconf 宏集合
```

25. **Networking applications**: 网络服务与网络工具
```
package/aircrack-ng: WiFi 安全审计与破解工具套件，支持抓包、握手分析和密码测试
package/aoetools: ATA over Ethernet（AoE）存储访问工具
package/apache: Apache HTTP Server，通用 Web 服务器
package/argus: 网络流量审计与监控系统，采集并分析流数据
package/arp-scan: ARP 扫描工具，用于发现局域网内设备和 IP-MAC 映射
package/arptables: ARP 包过滤和防火墙工具
package/asterisk: 开源 PBX/VoIP 电话系统，支持 SIP、IAX 等
package/atftp: TFTP 客户端和服务器实现
package/autossh: 自动维持 SSH 隧道连接的工具，断线后自动重连
package/avahi: mDNS/DNS-SD 服务发现实现，支持 .local 主机名和零配置网络
package/axel: 多线程 HTTP/FTP 下载加速器
package/babeld: Babel 无线网状网络路由协议守护进程
package/bandwidthd: 网络带宽使用监控和统计工具，可按 IP 生成报表
package/batctl: B.A.T.M.A.N. 网状网络的配置和诊断工具
package/bcusdk: KNX/EIB 楼宇自动化协议栈和工具
package/bind: ISC BIND DNS 服务器和客户端工具
package/bird: BGP/OSPF/RIP 等路由协议守护进程
package/bluez-tools: BlueZ 蓝牙命令行工具集，如 bt-adapter、bt-device
package/bluez5_utils: BlueZ5 蓝牙协议栈、守护进程和工具
package/bmon: 实时网络带宽监控工具
package/boinc: Berkeley Open Infrastructure for Network Computing 分布式计算客户端
package/brcm-patchram-plus: Broadcom 蓝牙 UART 固件加载和配置工具
package/bridge-utils: Linux 网桥管理工具（brctl）
package/bwm-ng: 实时网络带宽监控工具，支持多接口汇总
package/c-icap: ICAP 服务器，用于 Web 内容适配、过滤和防病毒集成
package/c-icap-modules: c-icap 的模块集合，如病毒扫描、内容过滤
package/can-utils: CAN 总线工具集，如 candump、cansend、canconfig
package/cannelloni: CAN over IP 隧道工具，用于远程 CAN 总线互联
package/casync: 内容寻址的数据同步和镜像工具
package/chrony: NTP 时间同步客户端/服务器，适合不稳定的网络环境
package/chromium-wayland: Wayland 环境下的 Chromium 浏览器
package/civetweb: 嵌入式 HTTP 服务器库和工具
package/connman: 嵌入式网络连接管理器，管理有线、WiFi、蜂窝等连接
package/connman-gtk: ConnMan 的 GTK 图形前端
package/conntrack-tools: Netfilter 连接跟踪管理工具（conntrackd、conntrack）
package/corkscrew: 通过 HTTP 代理建立 SSH 隧道的工具
package/crda: 无线管制域数据库和加载工具，配合 WiFi 驱动使用
package/ctorrent: 命令行 BitTorrent 客户端
package/cups: CUPS 打印系统服务器和工具
package/cups-filters: CUPS 的打印过滤器和后端驱动集合
package/dante: SOCKS 代理服务器和客户端
package/darkhttpd: 轻量级单进程 HTTP 服务器
package/dehydrated: Let's Encrypt/ACME 证书申请和续期客户端脚本
package/dhcp: ISC DHCP 服务器、客户端和中继
package/dhcpcd: DHCP 客户端守护进程
package/dhcpdump: DHCP 报文抓包和分析工具
package/dnsmasq: 轻量级 DNS/DHCP/TFTP 服务器，常用于嵌入式网关
package/drbd-utils: DRBD 分布式复制块设备管理工具
package/dropbear: 轻量级 SSH 服务器和客户端
package/easyframes: 网络帧捕获和查看工具（EasyFrames）
package/ebtables: 以太网桥帧过滤和防火墙工具
package/ejabberd: XMPP/Jabber 即时消息服务器
package/ethtool: 网卡参数查看和设置工具，如速率、双工、唤醒等
package/faifa: HomePlug 电力线网络设备发现和配置工具
package/fail2ban: 根据日志自动封禁异常 IP 的安全工具
package/fastd: 快速 VPN/隧道守护进程，常用于网状 VPN
package/fcgiwrap: FastCGI 包装器，将 CGI 程序以 FastCGI 方式运行
package/flannel: 容器网络 overlay 方案，为 Kubernetes 等提供网络
package/fmc: FMC（FPGA Mezzanine Card）相关工具/支持
package/fping: 批量 ICMP ping 工具，适合快速探测大量主机
package/freeswitch: 开源软交换/VoIP 平台，支持 SIP、WebRTC 等
package/freeswitch-mod-bcg729: FreeSWITCH 的 G.729 编解码模块
package/frr: FRRouting 路由协议套件，支持 BGP、OSPF、IS-IS 等
package/gerbera: UPnP/DLNA 媒体服务器
package/gesftpserver: 基于 GnuTLS 的 SFTP 服务器
package/gloox: C++ XMPP 客户端库
package/glorytun: 轻量级 VPN/隧道工具
package/gupnp-tools: UPnP 设备测试和调试工具集
package/gutenprint: 打印机驱动集合，支持多种喷墨/激光打印机
package/hans: IP over ICMP 隧道工具
package/haproxy: 高性能 TCP/HTTP 负载均衡器和反向代理
package/hiawatha: 轻量级 Web 服务器，注重安全和简单
package/hostapd: WiFi 接入点（AP）和 WPA/WPA2/WPA3 认证服务器
package/hplip: HP 打印机驱动和工具
package/htpdate: 通过 HTTP 响应头获取时间并设置系统时间
package/httping: 测量 HTTP 请求延迟和连通性的工具
package/i2pd: I2P 匿名网络客户端
package/ibrdtn-tools: DTN（延迟容忍网络）工具集
package/ibrdtnd: DTN 协议守护进程
package/ifenslave: 网卡绑定（bonding）配置工具
package/ifmetric: 修改网络接口路由度量值
package/ifplugd: 网线插拔检测守护进程，自动配置接口
package/iftop: 实时网络流量监控工具，按连接显示带宽
package/ifupdown: 网络接口配置工具，读取 /etc/network/interfaces
package/ifupdown-scripts: ifupdown 的辅助脚本
package/igd2-for-linux: UPnP IGD（Internet Gateway Device）实现
package/igh-ethercat: EtherCAT 主站协议栈和工具
package/igmpproxy: IGMP 代理，用于组播路由
package/inadyn: 动态 DNS 客户端，自动更新域名解析
package/iodine: 基于 DNS 隧道的 IP over DNS 工具
package/ipcalc: IP 地址和子网计算工具
package/iperf: 网络性能测试工具，测量 TCP/UDP 带宽
package/iperf3: iperf 第三代网络性能测试工具
package/iproute2: 现代网络配置工具集，提供 ip、ss、tc 等
package/ipset: 内核 IP 集合管理工具，配合 iptables/nftables 使用
package/iptables: 传统 Linux 防火墙和 NAT 工具
package/iptraf-ng: 交互式网络流量监控工具
package/iputils: 网络工具集，提供 ping、arping、tracepath、clockdiff 等
package/irssi: 终端 IRC 客户端
package/iw: 无线设备配置工具，替代 iwconfig
package/iwd: iNet Wireless Daemon，现代无线连接管理器
package/janus-gateway: WebRTC 网关，支持信令和媒体中继
package/keepalived: 高可用 VRRP 和负载均衡工具
package/kismet: 无线网络检测、嗅探和入侵检测工具
package/knock: 端口敲门客户端和服务端
package/leafnode2: 小型 NNTP 新闻服务器
package/lft: 网络路径和路由跟踪工具（Layer Four Traceroute）
package/lftp: 功能丰富的命令行 FTP/HTTP/SFTP 客户端
package/lighttpd: 轻量级 Web 服务器
package/linknx: KNX 楼宇自动化规则引擎和网关
package/links: 文本/图形网页浏览器
package/linphone: SIP/VoIP 软电话
package/linux-zigbee: IEEE 802.15.4/ZigBee 支持工具
package/linuxptp: PTP 精确时间同步协议实现
package/lldpd: LLDP 链路层发现协议守护进程
package/lrzsz: ZMODEM/XMODEM/YMODEM 文件传输工具
package/lynx: 文本网页浏览器
package/macchanger: 查看和修改网卡 MAC 地址
package/memcached: 内存键值缓存服务器
package/mii-diag: 网卡 MII 状态诊断工具
package/mini-snmpd: 轻量级 SNMP 守护进程
package/minidlna: 轻量级 DLNA/UPnP 媒体服务器
package/minissdpd: SSDP 发现守护进程，配合 minidlna 使用
package/mjpg-streamer: 摄像头 MJPEG 流媒体服务器
package/modem-manager: 移动宽带 Modem 管理守护进程
package/mongrel2: 应用服务器/Web 服务器
package/mosh: 移动 shell，支持断线重连和漫游的远程终端
package/mosquitto: MQTT 消息代理
package/mrouted: 组播路由守护进程
package/mrp: 媒体冗余协议（MRP）相关工具
package/mstpd: 生成树协议（STP/RSTP/MSTP）守护进程
package/mtr: 网络诊断工具，结合 ping 和 traceroute
package/nbd: 网络块设备客户端和服务器
package/ncftp: FTP 客户端
package/ndisc6: IPv6 邻居发现和诊断工具集
package/net-tools: 传统网络工具，提供 ifconfig、route、netstat 等
package/netatalk: AppleTalk/AFP 文件共享服务器
package/netcalc: 网络地址和子网计算工具
package/netcat: 网络瑞士军刀（nc），支持 TCP/UDP 连接和监听
package/netcat-openbsd: OpenBSD 版 netcat
package/netplug: 网络接口热插拔管理守护进程
package/netsnmp: SNMP 工具和库，提供 snmpget、snmpwalk 等
package/netstat-nat: 查看 Netfilter NAT 连接表的工具
package/network-manager: NetworkManager 网络连接管理守护进程
package/network-manager-openvpn: NetworkManager 的 OpenVPN 插件
package/nfacct: Netfilter 流量计费工具
package/nftables: 新一代 Linux 防火墙和包过滤工具
package/nginx: 高性能 HTTP/反向代理/负载均衡服务器
package/nginx-dav-ext: nginx 的 WebDAV 扩展模块
package/nginx-modsecurity: nginx 的 ModSecurity WAF 模块
package/nginx-naxsi: nginx 的 NAXSI WAF 模块
package/nginx-upload: nginx 上传进度和上传处理模块
package/nginx-rtmp: nginx 的 RTMP 流媒体模块
package/nginx-http-flv-live: nginx 的 HTTP-FLV 直播模块

package/ngircd: 轻量级 IRC 服务器
package/ngrep: 网络数据包内容搜索工具，类似 grep 但作用于网络流量
package/nload: 实时网络流量监控工具，按接口显示带宽
package/nmap: 网络扫描与主机/端口/服务发现工具
package/noip: 动态 DNS 客户端，自动更新 No-IP 等域名解析
package/ntp: 传统 NTP 时间同步客户端/服务器
package/nuttcp: 网络吞吐量/带宽测试工具
package/odhcp6c: DHCPv6 客户端
package/odhcploc: DHCPv6 位置/前缀相关工具（OpenWrt 生态）
package/olsr: OLSR 无线网状网络路由协议守护进程
package/open-lldp: LLDP 链路层发现协议实现和工具
package/open-plc-utils: 电力线通信（PLC/HomePlug）设备配置和诊断工具
package/openntpd: OpenNTPD 时间同步客户端/服务器
package/openobex: OBEX 对象交换协议库和工具
package/openresolv: DNS 解析器配置管理工具
package/openssh: OpenSSH 服务器和客户端
package/openswan: IPsec VPN 实现
package/openvpn: OpenVPN VPN 客户端和服务器
package/p910nd: 小型网络打印服务器，将打印数据转发到本地打印机
package/parprouted: 代理 ARP 路由工具，用于跨接口转发
package/phidgetwebservice: Phidgets 设备的 Web 服务接口
package/phytool: 以太网 PHY 寄存器读写和诊断工具
package/pimd: PIM 组播路由守护进程
package/pixiewps: 针对 WPS Pixie Dust 漏洞的离线 PIN 恢复工具
package/pound: 反向代理和负载均衡器
package/pppd: PPP 拨号守护进程，用于 PPPoE/串口等连接
package/pptp-linux: PPTP VPN 客户端
package/privoxy: 带过滤功能的 HTTP 代理服务器
package/proftpd: FTP 服务器
package/prosody: XMPP/Jabber 即时消息服务器
package/proxychains-ng: 强制程序通过代理连接的工具
package/ptpd, ptpd2: PTP 精确时间同步协议守护进程
package/pure-ftpd: FTP 服务器
package/putty: SSH/Telnet/串口客户端工具集
package/quagga: 路由协议套件，支持 BGP/OSPF/RIP 等
package/rabbitmq-server: RabbitMQ AMQP 消息代理服务器
package/radvd: IPv6 路由器通告（RA）守护进程
package/reaver: WPS PIN 暴力破解/审计工具
package/redir: TCP 连接重定向工具
package/rp-pppoe: PPPoE 客户端和服务器工具
package/rpcbind: ONC RPC 端口映射服务
package/rsh-redone: rsh/rexec 客户端工具
package/rsync: 文件同步和远程复制工具
package/rtorrent: 命令行 BitTorrent 客户端
package/rtptools: RTP 流录制和回放工具
package/rygel: UPnP/DLNA 媒体服务器
package/s6-dns: s6 生态的 DNS 客户端工具
package/s6-networking: s6 生态的网络工具集
package/samba4: SMB/CIFS 文件共享和域服务
package/sconeserver: Web 服务器和应用框架
package/ser2net: 串口转网络（TCP）桥接工具
package/shadowsocks-libev: Shadowsocks 代理客户端/服务器
package/shairport-sync: AirPlay 音频接收器
package/shellinabox: 通过 Web 浏览器访问终端
package/smcroute: 静态组播路由管理工具
package/sngrep: SIP 呼叫流查看和分析工具
package/snmpclitools: SNMP 命令行工具集
package/snort, snort3: 网络入侵检测/防御系统（IDS/IPS）
package/socat: 多功能网络/串口数据转发工具
package/socketcand: CAN 总线 over TCP 的 socket 接口工具
package/softether: SoftEther VPN 客户端/服务器
package/spawn-fcgi: 启动 FastCGI 进程的工具
package/spice: SPICE 远程桌面协议客户端/服务器组件
package/spice-protocol: SPICE 协议头文件
package/squid: HTTP 缓存代理服务器
package/ssdp-responder: SSDP 发现响应器
package/sshguard: 根据日志自动封禁恶意 SSH 等连接
package/sshpass: 非交互式 SSH 密码输入工具
package/sslh: 在同一端口复用 SSH/HTTPS 等协议的代理
package/strongswan: IPsec/IKEv2 VPN 实现
package/stunnel: TLS/SSL 隧道包装工具
package/suricata: 高性能网络 IDS/IPS 和安全监控引擎
package/system-config-printer: 打印机配置工具
package/tcpdump: 命令行网络抓包和分析工具
package/tcping: 通过 TCP 连接测试端口连通性和延迟
package/tcpreplay: 重放 pcap 抓包文件到网络
package/tftpd: TFTP 服务器
package/thttpd: 轻量级 HTTP 服务器
package/tinc: 网状 VPN 守护进程
package/tinyproxy: 轻量级 HTTP 代理服务器
package/tinyssh: 小型 SSH 服务器
package/tor: Tor 匿名网络客户端
package/traceroute: 网络路径跟踪工具
package/transmission: BitTorrent 客户端和守护进程
package/tunctl: 创建和管理 TUN/TAP 接口的工具
package/tvheadend: 数字电视流媒体服务器和录制工具
package/uacme: ACME/Let's Encrypt 证书客户端
package/udpcast: UDP 组播/单播文件传输工具
package/uftp: 基于 UDP 的可靠文件传输工具
package/uhttpd: 轻量级嵌入式 HTTP 服务器
package/ulogd: Netfilter 日志守护进程
package/unbound: 递归/缓存 DNS 服务器
package/uqmi: QMI 移动宽带 Modem 控制工具
package/uredir: USB 重定向工具
package/ushare: UPnP/DLNA 媒体服务器
package/ussp-push: USSP 推送相关工具（较少见）
package/vde2: 虚拟分布式以太网，用于虚拟网络实验
package/vdr: 数字电视录制和播放服务器
package/vdr-plugin-vnsiserver: VDR 的 VNSI 流媒体服务器插件
package/vnstat: 网络流量统计工具
package/vpnc: Cisco VPN 客户端
package/vsftpd: FTP 服务器
package/vtun: 简单 VPN 隧道工具
package/wavemon: 无线网络监控工具，显示信号强度和速率
package/wget: 命令行 HTTP/FTP 下载工具
package/whois: 域名/IP Whois 查询工具
package/wireguard-linux-compat: WireGuard VPN 的内核兼容模块
package/wireguard-tools: WireGuard VPN 配置工具
package/wireless-regdb: 无线管制域数据库
package/wireless_tools: 传统无线配置工具（iwconfig/iwlist 等）
package/wireshark: 网络协议分析和抓包工具
package/wpa_supplicant: WiFi 客户端认证和连接守护进程
package/wpan-tools: IEEE 802.15.4 WPAN 配置工具
package/xinetd: 超级服务器，按需启动网络服务
package/xl2tp: L2TP VPN 客户端/服务器工具
package/xtables-addons: iptables 扩展模块集合
package/znc: IRC bouncer，保持 IRC 连接并记录消息
```
26. **Package managers**: 包管理
```
package/opkg: OpenWrt 风格的轻量级包管理器，用于在目标系统上安装、升级和卸载 .ipk 软件包
package/opkg-utils: opkg 的辅助工具集，用于创建、检查和处理 .ipk 包及索引
package/rpm: RPM Package Manager，用于查询、安装、升级、卸载 .rpm 软件包，也可用于构建 RPM 包
```
27. **Real-Time**: 实时性扩展
```
package/rtai: RTAI的核心是为Linux内核打上一个实时补丁（通常基于Adeos/Ipipe），并配合一套用户空间库来使用
package/xenomai: 现代、架构更抽象的硬实时开发框架，同样基于双内核设计
```
28. **Security**: 安全加固与可信执行相关工具
```
package/apparmor: AppArmor 用户态工具集，用于加载、管理和调试 AppArmor 安全策略
package/checkpolicy: SELinux 策略编译器，将策略源文件（.te/.if/.fc 等）编译为二进制策略
package/ima-evm-utils: IMA/EVM 完整性度量与扩展验证工具，用于文件完整性度量、签名和验证
package/optee-benchmark: OP-TEE 性能基准测试工具，用于测量 TEE 调用和加密操作性能
package/optee-client: OP-TEE 客户端库和守护进程（tee-supplicant），用于普通世界与 OP-TEE 安全世界通信
package/optee-examples: OP-TEE 示例程序，演示可信应用（TA）和客户端应用（CA）的开发与调用
package/optee-test: OP-TEE 测试套件，用于验证 OP-TEE OS、驱动和客户端功能
package/paxtest: PAX 安全加固测试工具，用于检测内核地址空间布局随机化、不可执行栈等防护是否生效
package/policycoreutils: SELinux 核心策略管理工具集，提供 load_policy、setsebool、restorecon、run_init 等
package/refpolicy: SELinux 参考策略（Reference Policy）源码，作为构建 SELinux 策略的基础
package/restorecond: 监控文件创建并自动恢复 SELinux 安全上下文的守护进程
package/selinux-python: SELinux 的 Python 绑定和工具，用于策略分析、管理和脚本化操作
package/semodule-utils: SELinux 策略模块打包/解包工具，如 semodule_package、semodule_unpackage
package/setools: SELinux 策略分析工具集，提供 seinfo、sesearch、apol 等策略查询和可视化工具
package/urandom-scripts: 系统启动时初始化 /dev/urandom 随机数种子的脚本，用于尽早积累熵
```

29. **Shell and utilities**
```
package/bash: GNU Bourne-Again Shell，功能完整的默认 Linux shell
package/dash: 轻量级 POSIX shell，启动快、体积小，常用作 /bin/sh
package/mksh: MirBSD Korn Shell，兼容 ksh 的轻量 shell
package/zsh: Z Shell，交互功能强大的 shell，支持丰富补全和插件

package/apg: 随机密码生成工具
package/at: 定时任务工具，在指定时间执行一次任务（类似 cron 的一次性版本）
package/bash-completion: Bash 命令和参数自动补全脚本集合
package/ccrypt: 文件加密/解密工具，基于 AES 的 ccrypt/ccat 等
package/crudini: 命令行 INI 配置文件编辑工具
package/dialog: 在终端中绘制对话框、菜单、输入框等 TUI 组件
package/dtach: 创建持久化终端会话的工具，类似轻量版 screen
package/easy-rsa: 管理 PKI/CA、生成和签发证书的脚本工具集（常用于 OpenVPN）
package/file: 根据内容识别文件类型
package/gnupg: GnuPG 1.x，OpenPGP 加密、签名和密钥管理工具
package/gnupg2: GnuPG 2.x，现代 OpenPGP 实现，支持智能卡、S/MIME 等
package/inotify-tools: 基于 inotify 的文件/目录变更监控工具（inotifywait/inotifywatch）
package/lockfile-progs: 创建、检查和删除锁文件的工具
package/logrotate: 日志轮转工具，按大小/时间切割、压缩和清理日志
package/logsurfer: 实时监控日志并匹配正则触发动作的工具
package/neofetch: 在终端显示系统信息和发行版 ASCII 图标的工具
package/pdmenu: 简单的文本菜单工具，常用于 shell 脚本交互
package/pinentry: GnuPG 的密码/passphrase 输入代理，支持终端、GUI 等前端
package/qprint: 打印 QP 编码或 MIME 编码文本的工具
package/ranger: 终端文件管理器，支持预览和 Vim 风格操作
package/rtty: 远程终端访问工具，可通过 Web 或客户端连接设备终端
package/screen: 终端复用器，支持会话保持、多窗口和断线恢复
package/screenfetch: 在终端显示系统信息的脚本工具（类似 neofetch）
package/sudo: 以其他用户（通常 root）权限执行命令的工具
package/terminology: Enlightenment 生态的终端模拟器
package/time: 测量命令执行时间和资源消耗的工具
package/tini: 容器中作为 PID 1 的极简 init，负责信号转发和回收子进程
package/tmux: 终端复用器，支持会话、窗口、面板和断线恢复
package/ttyd: 通过 Web 浏览器访问终端的工具，基于 WebSocket
package/which: 查找命令在 PATH 中的可执行文件位置
package/xmlstarlet: 命令行 XML 处理工具，支持 XPath、XSLT、格式化等
package/xxhash: 极快非加密哈希算法库和工具（xxh32/xxh64/xxhsum）
package/ytree: 终端文件管理器，双面板、支持树形浏览
```

30. **System tools**
```
package/acl: POSIX ACL 访问控制列表工具，用于查看和设置文件和目录的扩展权限
package/android-tools: Android 平台工具集，提供 adb、fastboot 等工具
package/atop: 系统与进程资源监控工具，记录 CPU、内存、磁盘、网络等历史数据
package/attr: 扩展文件属性（xattr）查看和设置工具
package/audit: Linux 审计框架的用户态工具，用于记录和查询安全相关事件
package/balena-engine: 与 Docker 兼容的容器引擎，面向嵌入式/IoT 设备
package/bubblewrap: 非特权沙箱工具，用于在受限环境中运行程序，常用于 Flatpak
package/cgroupfs-mount: 挂载和管理 cgroup 文件系统的脚本/工具
package/circus: Python 进程和套接字管理/监控工具
package/containerd: 容器运行时，负责镜像管理、容器生命周期和底层执行
package/coreutils: GNU 核心工具集，提供 ls、cp、mv、cat、date 等基础命令
package/cpuload: CPU 负载生成和监控工具
package/daemon: 将普通程序转为守护进程运行的小工具
package/dc3dd: 带哈希校验和进度显示的 dd 增强工具，常用于取证和镜像制作
package/dcron: 轻量级 cron 守护进程
package/ddrescue: 数据恢复工具，可在磁盘错误时尽可能抢救数据
package/debianutils: Debian 风格的基础工具集，如 which、tempfile、savelog 等
package/docker-cli: Docker 命令行客户端
package/docker-compose: Docker Compose，用 YAML 定义和运行多容器应用
package/docker-engine: Docker 守护进程和引擎，管理容器、镜像和网络
package/docker-proxy: Docker 的端口代理组件，处理容器端口映射
package/earlyoom: 在内存耗尽前提前杀死占用内存最多的进程，避免系统卡死
package/efibootmgr: 管理 UEFI 启动项的工具
package/efivar: UEFI 变量读写库和工具
package/emlog: 嵌入式日志工具，用于内核日志记录和读取
package/ftop: 实时监控文件 I/O 活动并按文件/进程排序的工具
package/getent: 从 NSS 数据库（passwd、group、hosts 等）查询条目的工具
package/gkrellm: 图形化系统监控工具，显示 CPU、内存、磁盘、网络等状态
package/htop: 交互式进程查看器，比 top 更直观，支持颜色、树形和鼠标
package/ibm-sw-tpm2: TPM 2.0 的软件实现，用于无硬件 TPM 的测试和开发
package/initscripts: 系统启动、关机和服务初始化脚本集合
package/iotop: 按进程/线程监控磁盘 I/O 使用情况的工具
package/iprutils: IBM Power RAID 存储配置和诊断工具
package/irqbalance: 中断负载均衡守护进程，将 IRQ 分摊到多个 CPU
package/jailhouse: 基于 Linux 的分区管理程序（hypervisor），用于静态分区和实时隔离
package/keyutils: 内核密钥管理工具，用于管理 keyring 中的密钥
package/kmod: 内核模块管理工具，提供 modprobe、insmod、rmmod、lsmod 等
package/kvmtool: 轻量级 KVM 虚拟机管理工具
package/libostree: OSTree 内容寻址、版本化的文件系统/操作系统部署库和工具
package/libvirt: 虚拟化管理库和工具集，支持 KVM、QEMU、LXC 等
package/lxc: Linux 容器管理工具和库
package/makedumpfile: 压缩和过滤内核崩溃转储（vmcore）的工具
package/mender: 嵌入式设备 OTA 更新框架，支持 A/B 分区和回滚
package/mender-grubenv: Mender 的 GRUB 环境变量管理工具
package/mfoc: Mifare Classic 卡离线密钥恢复/破解工具
package/monit: 进程、文件、网络和服务监控守护进程，支持自动重启和告警
package/multipath-tools: 存储多路径管理工具，提供 multipathd 和 multipath 命令
package/ncdu: 基于 ncurses 的磁盘使用量查看器，支持交互式浏览
package/netifrc: Gentoo 风格的网络接口配置框架
package/numactl: NUMA 策略设置和查询工具，控制 CPU/内存亲和性
package/nut: 不间断电源（UPS）监控和管理工具集
package/openrc: Gentoo 风格的 init 系统和服务管理器
package/openvmtools: VMware 虚拟机客户机工具，支持时间同步、剪贴板等
package/pamtester: PAM 认证测试工具，用于验证 PAM 配置
package/polkit: 系统级权限和授权框架，供非特权程序请求特权操作
package/powerpc-utils: PowerPC 平台硬件管理和诊断工具
package/procps-ng: 进程和系统信息工具集，提供 ps、top、free、vmstat、pgrep 等
package/procrank_linux: 按内存占用对进程排序的工具，常用于 Android
package/psmisc: 进程管理小工具集，提供 killall、pstree、fuser、peekfd 等
package/pwgen: 随机密码生成工具
package/quota: 磁盘配额管理工具，提供 quota、setquota、repquota 等
package/quotatool: 编辑和调整文件系统配额的命令行工具
package/rauc: 健壮的嵌入式 OTA 更新框架，支持 A/B 分区、签名和回滚
package/rsyslog: 高性能系统日志守护进程，支持多种输入/输出和过滤
package/runc: OCI 容器运行时，负责创建和运行容器
package/s390-tools: IBM Z（s390x）平台管理和诊断工具集
package/s6: 进程监督套件，提供服务管理、日志和初始化工具
package/s6-linux-init: 基于 s6 的 Linux init 实现
package/s6-linux-utils: s6 生态的 Linux 专用工具集
package/s6-portable-utils: s6 生态的可移植工具集，如 s6-echo、s6-cat 等
package/s6-rc: s6 的服务依赖管理和启动系统
package/scrub: 向磁盘写入模式数据并校验的工具，用于安全擦除和数据完整性验证
package/scrypt: 基于 scrypt 算法的密钥派生和文件加密工具
package/sdbusplus: C++ 的 D-Bus 绑定库，支持异步和服务端/客户端开发
package/seatd: 管理 seat（会话设备访问）的守护进程，Wayland 生态常用
package/shadow: 密码和账户管理工具集，提供 useradd、usermod、passwd、chage 等
package/smack: SMACK 安全模块的用户态工具和策略加载器
package/start-stop-daemon: 启动和停止系统守护进程的脚本工具
package/supervisor: 进程控制/监督系统，用配置文件管理多个进程的启动、重启和日志
package/swupdate: 嵌入式软件更新框架，支持多种镜像格式和更新策略
package/sysklogd: 传统 syslog 守护进程，提供 klogd 和 syslogd
package/syslog-ng: 下一代 syslog 守护进程，支持结构化日志、过滤和多种目标
package/systemd: systemd init 系统、服务管理器和基础工具集
package/systemd-bootchart: 生成启动过程性能图表的工具
package/sysvinit: 传统 SysV init 实现，提供 init、halt、reboot、shutdown 等
package/tar: 创建和解包 tar 归档的工具
package/thermald: Intel 平台温度管理守护进程，根据温度调整性能
package/tpm-tools: TPM 1.2 管理工具，用于密钥、证书和度量操作
package/tpm2-abrmd: TPM 2.0 访问代理守护进程，管理 TPM 资源
package/tpm2-tools: TPM 2.0 命令行工具集，用于密钥、加密和度量操作
package/tpm2-totp: 基于 TPM 2.0 的 TOTP 一次性密码工具
package/unscd: 轻量级 DNS 缓存守护进程，作为 nscd 的替代
package/util-linux: Linux 基础工具集，提供 mount、fdisk、blkid、lsblk、dmesg 等
package/watchdog: 看门狗守护进程，定期喂狗并在系统异常时触发复位
package/watchdogd: 增强型看门狗守护进程，支持更复杂的监控和恢复策略
package/xdg-dbus-proxy: D-Bus 代理和过滤工具，用于沙箱环境中限制 D-Bus 访问
package/xen: Xen hypervisor 管理工具和库，用于运行虚拟机
package/xvisor: Xvisor 嵌入式 hypervisor 的管理工具和组件
```

31. **Text editors and viewers**: 终端文本编辑器和分页查看器
```
package/ed: 经典行编辑器，逐行编辑文本，常用于脚本和交互式编辑
package/joe: 终端文本编辑器，操作风格类似 WordStar，支持多种编辑模式
package/less: 文本文件分页查看器，支持前后翻页和搜索，是 more 的增强版
package/mc: Midnight Commander，双面板终端文件管理器，内置文本编辑器、查看器和 FTP 客户端
package/mg: 微型 Emacs 风格文本编辑器，体积小但保留基本 Emacs 键绑定
package/most: 终端分页查看器，支持多窗口和颜色，可查看文本和二进制文件
package/nano: 简单易用的终端文本编辑器，带屏幕底部快捷键提示，适合新手
package/uemacs: MicroEMACS，轻量级 Emacs 风格编辑器
package/vim: 功能强大的终端文本编辑器，支持语法高亮、多窗口、插件和脚本扩展
```

### 3.1.5 构建报错: ./build.sh rootfs
1. **缺少: host-ccache**
2. **缺少: host-autoconf**
3. **缺少: host-libtool**: host-autoconf
4. **缺少: host-m4**: host-libtool
5. **缺少: host-automake**: util-linux
6. **缺少: host-zlib缺少依赖host-**
    - package/Config.in中未source "package/zlib/Config.in"
7. **缺少: host-fakeroot**: rootfs-common
8. **缺少: host-acl**: host-fakeroot
9. **缺少: host-attr**: host-acl
10. **缺少: host-makedevs**: rootfs-common
11. **缺少: host-bison**: glibc
12. **缺少: host-gawk**: glibc
13. **缺少: host-gcc**: gcc
14. **缺少: host-mpc**: gcc
15. **缺少: host-mpfr**: mpc


这里我感觉是先构建宿主机需要使用的构建工具: ccache, autoconf, libtool, m4, automake

util-linux 的 UTIL_LINUX_AUTORECONF = YES 

package/autoconf, automake, libtool, m4: util-linux
package/binutils: 内部工具链host-binutils
package/gmp, mpfr, mpc, isl: 内部gcc
package/bison, gawk: glibc
package/flex, tar, xz, lzip, zlib, libzlib: 视具体包和宿主机工具而定


#### 3.1.5.1 Buildroot的核心设计理念之一: 不信任主机环境的"纯净度"
1. **buildroot自己构建一套版本可控的工具, 以保证构建过程的可重复性和稳定性**
2. **三类工具**
    - **生成根文件系统**
        - `host-fakeroot`: 假装自己是root用户
            - 创建根文件系统镜像时(比如设置/dev下的设备节点, 文件属主为root), 很多操作需要超级用户权限
            - 但是使用者通常以普通用户身份运行Buildroot
            - `host-fakeroot`通过拦截相关的系统调用, 让构建过程以为自己拥有UID/GID 0的权限
            - 实现在不真正需要`sudo`的情况下, 完成镜像中文件的权限和设备节点设置
        - `host-makedevs`
            - 专门用来在**根文件系统中创建设备节点**
            - buildroot会生成一个设备表, `host-makedevs`在`TARGET_DIR`下创建对应的`/dev/xxx`节点
            - **没有它，你得到的 rootfs 里可能没有任何设备文件**，系统启动后会找不到控制台、存储设备等基本节点
        - `host-acl`, `host-attr`
            - host-fakeroot的增强依赖
            - 确保复制文件时**不会丢失文件的所有权和权限信息**
        - `host-zlib`
            - 作为其他主机工具的底层依赖出现
            - 比如某些负责压缩的构建工具等
    - **构建软件包**
        - 很多开源软件使用GNU Autotools构建系统, 需要一套完整的Autotools工具链来生成configure脚本并进行编译
        - `host-autoconf`
            - 生成`configure`脚本
        - `host-automake`
            - 生成`Makefile.in`
        - `host-libtool`
            - 提供跨平台的库编译和连接抽象
        - `host-m4`
            - autoconf的底层依赖
            - autoconf本身是用`m4`宏处理器来生成`configure`脚本的
        - `host-bison`
            - **语法分析生成器**
            - 通常在编译某些复杂软件(如glibc, 部分解析器或编译器项目)时, 用于将`.y`语法文件转成C代码
        - `host-gawk`
            - GNU版本的`awk`
            - 一些构建脚本依赖gawk的特征功能
    - **交叉编译工具链**
        - 当选择buildroot内部构建工具链时， 需要先在主机上编译出GCC交叉编译器
        - `host-gcc`
            - 在主机上运行的**gcc编译器**
            - buildroot用它来编译出**目标平台的gcc**, 以及编译其他所有`host-*`工具和软件包
        - `host-mpc`与`host-mpfr`
            - GCC在进行高精度浮点运算和复数运算时依赖的数学库
    - 其他
        - `host-ccache`
            - 编译缓存
            - 在编译软件时, `ccache`会缓存目标文件, 如果后续遇到**完全相同的源代码、编译器和编译选项**, 直接复用缓存, 跳过实际编译
            - 在buildroot中启用`BR2_CCACHE=y`后, 它会自动用于**所有主机和目标编译**



### 3.1.6 生成物: outpu/buildroot/下的5个目录
1. **build/**
    - 所有软件包的解压源码和编译中间文件
    - 每个软件包都会有一个独立子文件夹
    - 构建工作区
2. **host/**
    - 运行在主机上的工具集
3. **images/**
    - 最终的烧录镜像
4. **staging/**
    - 开发用的**素材库**
    - 一个专门给编译过程使用的目录
    - 可以把它看作一个未精简的、包含大量开发资源的“伪根文件系统”
    - 包含了交叉编译工具链以及所有目标软件包的开发文件
5. **target/**
    - 目标板的根文件系统"雏形"

### 3.1.7 构建顺序
1. **基础认知: 一切基于Makefile**
    - 构建顺序
        - 先生成conf: Kconfig解析器
        - 解析Config.in, defconfig生成配置
        - host前置(按需构建): host-skeleton, host-ccache, host-tar...
        - 交叉工具链: m4, gmp, mpc/mpfr, binutils, gcc, glibc, linux-headers
        - 包构建阶段
            - skeleton链
            - target包
            - U-Boot
            - Kernel
            - host rootfs工具
        - target-finalize: strip, 清理, fix-rpath
        - rootfs-common + rootfs镜像
        - post-image脚本
2. **配置阶段: Kconfig**
    - Makefile中指定规则, 默认情况匹配`%_defconfig`
    - 执行指令: make -C buildroot O=output/buildroot rk3568_ai_camera_defconfig
        - 本质是执行: conf --defconfig=rk3568_ai_camera_defconfig Config.in
    - buildroot/Config.in包含顺序
        - source "arch/Config.in"
        - source "toolchain/Config.in"
        - source "system/Config.in"
        - source "linux/Config.in"
        - source "package/Config.in"
        - source "fs/Config.in"
        - source "boot/Config.in"
        - source "package/Config.in.host"
    - 生成物
        - auto.conf
        - autoconf.h
        - tristate.config
3. **编译阶段: Makefile**
    - Makefile中的默认目标: all: world
        - world: target-post-image
            - TARGETS_ROOTFS
            - target-finalize
                - host-finalize
            - staging-finalize
    - Makefile会包含子.mk
        - include system/system.mk
        - include package/Makefile.in
        - include arch/arch.mk
        - include support/dependencies/dependencies.mk
        - include toolchain/*.mk
        - include toolchain/*/*.mk
        - include package/*/*.mk
        - include boot/common.mk
        - include linux/linux.mk
        - include fs/common.mk


### 3.1.8 查看构建顺序
1. **当前配置实际启用的包**
```sh
make -C buildroot O="$PWD/output/buildroot" show-targets
```
2. **按依赖关系打印构建顺序（会递归展开所有依赖）**
```sh
make -C buildroot O="$PWD/output/buildroot" show-build-order
```

3. **查看某个包的直接依赖**
```sh
make -C buildroot O="$PWD/output/buildroot" busybox-show-depends
make -C buildroot O="$PWD/output/buildroot" host-gcc-final-show-depends
make -C buildroot O="$PWD/output/buildroot" host-util-linux-show-depends
```

4. **生成依赖图（需要 graphviz）**
```sh
make -C buildroot O="$PWD/output/buildroot" graph-depends
```

5. **查看实际构建耗时顺序**
```sh
cat output/buildroot/build/build-time.log
```






