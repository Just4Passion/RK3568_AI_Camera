

# 1 项目环境搭建
1. **背景概述**
    - 开发板: 正点原子RK3568
    - 二进制资源
        - u-boot/uboot.img: FIT格式, 已经打包配置好的uboot资源
        - kernel/kernel.img: FIT格式, 已经打包配好的kernel资源
        - rkbin/MiniLoaderAll.bin: RK格式, TPL + SPL资源
    - 初步规划
        - 阶段一
            - 基于现有资源搭建最小buildroot环境, 实现自动构建打包整机镜像
        - 阶段二
            - 基于最小buildroot环境, 移植有线网络资源
            - 基于有线网络buildroot环境, 移植相机资源
            - 基于相机buildroot环境, 移植显示资源
            - 基于显示buildroot环境, 移植音频资源

## 1.1 项目总体设计

### 1.1.1 技术选型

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

### 1.1.2 构建流水线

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

### 1.1.3 目标目录结构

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

## 1.2 基本构建环境安装
1. **安装依赖**
```
sudo apt update
sudo apt install -y \
    build-essential git bison flex bc rsync cpio unzip wget curl file \
    python3 perl patch libncurses-dev libcrypt-dev \
    fakeroot e2fsprogs dosfstools mtools \
    bsdextrautils expect
```
3. **检查版本**
```
make --version | head -1        # 需要 >= 4.0
gcc --version | head -1
python3 --version
```


## 1.3 检查编译环境部署: 获取交叉编译工具
1. **解压到工具链目录**
```
/opt/toolchains/
├── gcc-arm-10.3-2021.07-x86_64-arm-none-linux-gnueabihf/
└── gcc-arm-10.3-2021.07-x86_64-aarch64-none-linux-gnu/
```
2. **两个bin都加入PATH**
```
export ARM32_GCC_HOME=/opt/toolchains/gcc-arm-10.3-2021.07-x86_64-arm-none-linux-gnueabihf
export ARM64_GCC_HOME=/opt/toolchains/gcc-arm-10.3-2021.07-x86_64-aarch64-none-linux-gnu

export PATH="$ARM32_GCC_HOME/bin:$ARM64_GCC_HOME/bin:$PATH"
```
3. **启动生效**: /etc/profile.d/cross-toolchains.sh. 把配置写进 shell 启动时会自动读取的文件，并区分登录方式
```
export ARM32_GCC_HOME=/opt/toolchains/gcc-arm-10.3-2021.07-x86_64-arm-none-linux-gnueabihf
export ARM64_GCC_HOME=/opt/toolchains/gcc-arm-10.3-2021.07-x86_64-aarch64-none-linux-gnu

case ":$PATH:" in
  *":$ARM32_GCC_HOME/bin:"*) ;;
  *) export PATH="$ARM32_GCC_HOME/bin:$PATH" ;;
esac
case ":$PATH:" in
  *":$ARM64_GCC_HOME/bin:"*) ;;
  *) export PATH="$ARM64_GCC_HOME/bin:$PATH" ;;
esac
EOF
```

### 1.3.1 项目配置
1. **env.sh**
```sh
export CROSS_COMPILE=arm-none-linux-gnueabihf-
export CC=${CROSS_COMPILE}gcc
export CXX=${CROSS_COMPILE}g++
export AR=${CROSS_COMPILE}ar
export LD=${CROSS_COMPILE}ld
```

## CMAKE项目
1. **toolchain-arm32.cmake**
```
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR arm)
set(CMAKE_C_COMPILER arm-none-linux-gnueabihf-gcc)
set(CMAKE_CXX_COMPILER arm-none-linux-gnueabihf-g++)
```
2. **toolchain-arm64.cmake**
```
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_C_COMPILER aarch64-none-linux-gnu-gcc)
set(CMAKE_CXX_COMPILER aarch64-none-linux-gnu-g++)
```

# 2 buildroot
1. **源码下载**
    - https://github.com/buildroot/buildroot.git
2. **四个关键词**
    - Kconfig配置驱动
    - 一切皆包
    - 时间戳状态机
    - 目录隔离
3. **检查编译工具下载地址**
    - https://gitlab.arm.com/tooling/gnu-toolchains-for-arm/-/branches

4. **问题**
    - source指令
        - 在当前 shell 环境中读取并执行指定文件中的命令，而不是启动一个子 shell 去执行
    - eval指令
        - 把参数拼接成一个字符串后，再交给 shell 重新解析并执行一次——也就是“二次解析”. 主要用于执行复杂命令
    - strip指令
        - 移除目标文件（如可执行文件、动态库）中的符号表和调试信息，以达到减小文件体积和增加逆向分析难度的目的
        - 移除的是静态符号

## 2.1 buildroot概述
1. **一句话定义**: 是一个用 **Makefile + Kconfig** 驱动的嵌入式 Linux 系统构建框架
    - 自动完成软件源码的下载、校验、解压、打补丁、交叉编译、安装和根文件系统打包
    - 产物
        - 交叉工具链
        - 根文件系统
        - 目标板上的用户软件
        - 可选的内核/bootloader
        - 合规材料

2. **设计原理**: Kconfig配置驱动
    - **Kconfig配置驱动**: buildroot复用了Linux内核的Kconfig体系
        - depends on, 说明依赖; select, 强制选中
        - 所有配置命名为`BR_*`
        - 顶层入口是`Config.in`, 逐级`source`子目录的`Config.in`
            - arch/Config.in: 架构、CPU、ABI、浮点
            - Build options
            - toolchain/Config.in: 工具链类型、libc、gcc、内核头文件
            - boot/Config.in: Bootloader
            - linux/Config.in: 内核
            - system/Config.in: skeleton、init、设备节点、hostname、getty、用户
            - fs/Config.in: 根文件系统格式
            - package/Config.in: 目标软件包
            - package/Config.in.host: host工具包
            - Config.in.legacy: 废弃选项迁移
        - make menuconfig生成.config
    - **一切皆包**
        - recipe + package infrastructure
        - 软件包不是一个二进制, 而是一份配方
        - 包结构
            - package/nano/
                - Config.in: 在 menuconfig 中的选项
                - nano.mk: 版本、下载地址、依赖、编译/安装命令
                    - `$(eval $(autotools-package))` 这一行会在 make 展开时**生成一整套目标**：下载、解压、打补丁、configure、build、install staging、install target、清理、rebuild、reconfigure…… 包作者不需要自己写这些
                - nano.hash: 源码与许可证文件的哈希
                - *.patch: 补丁
        - 每个包都会带来依赖、体积和攻击面；用 `make graph-depends` 和 `make graph-size` 检查
    - **时间戳状态机**: 增量构建的核心
        - 每个包在 `output/<board>/build/<pkg>-<version>/` 下都有自己的源码目录，构建过程被拆成一串**有序步骤**，每一步成功后生成一个 `.stamp_*` 文件
        - 下次执行 make 时，只要依赖没有更新、stamp 还在，这一步就会被跳过。这就是 Buildroot 能“改一个包只重编一个包”的原因
        - 对应源码：`package/pkg-generic.mk` 第 202 行起定义了 `$(BUILD_DIR)/%/.stamp_downloaded`、`.stamp_extracted`、`.stamp_patched`……；第 546 行的 `inner-generic-package` 宏把包变量展开成具体规则
        - 常用的单包操作就是围绕这些 stamp 做的
            - make <pkg>-rebuild       # 从 build 步骤重来（保留 configure 结果）
            - make <pkg>-reconfigure   # 从 configure 步骤重来
            - make <pkg>-reinstall     # 只重跑安装
            - make <pkg>-dirclean      # 删掉该包 build 目录
            - make <pkg>-extract       # 只解压
            - make <pkg>-patch         # 只打补丁
    - **三份安装目录**
        - host: 在**主机上运行**的工具：交叉 gcc、cmake、pkg-config、makedevs
            - `$(HOST_DIR)` = `output/<board>/host`
        - staging: 目标架构的**头文件和库**，供其它包编译时链接
            - `$(STAGING_DIR)` = `host/<tuple>/sysroot`
        - target: 最终 rootfs 的目录树
            - `$(TARGET_DIR)` = `output/<board>/target`
