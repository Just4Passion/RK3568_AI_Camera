

# 原SDK: 基于正点原子开发板
1. **源码目录**
```
app
buildroot
build.sh -> 
common -> device/rockchip/common
device
docs
external
kernel
Makefile -> 
output
prebuilts
README.md -> 
.repo
rkbin
rkflash.sh -> 
rockdev -> output/firmware
tools
u-boot
yocto
```
2. **构建指令**
    - ./build.sh uboot
        - 生成物: MiniLoaderAll.bin , uboot.img
        - uboot.img: FIT格式镜像
            - trust(ARM Trusted Firmware + OP-TEE OS) + u-boot + u-boot dtb
        - MiniLoaderAll.bin
            - TPL和SPL
    - ./build.sh kernel: 编译kernel
        - 生成物: boot.img
        - boot.img
            - 内核镜像 + 内核DTB + resource.img
    - ./build.sh modules: 编译内核模块
    - ./build.sh rootfs: 编译根文件系统 
        - 生成物: rootfs.img
    - ./build.sh recovery: 编译recovery
    - ./build.sh updateimg: 所有镜像打包成一个update.img固件
        - 自动生成了: misc.img, oem.img, userdata.img
        - 最后生成了: update.img
3. **其他构建指令**
    - ./build.sh all: uboot、kernel、rootfs、recovery
    - ./build.sh firmware: 将镜像打包到rockdev目录
    - ./build.sh buildroot
    - ./build.sh debian
4. **分区**
    - misc.img
        - 包含BCB（Bootloader Control Block）信息
        - misc 分区是一个很重要的分区，其中存放了BCB数据块
        - 主要用于Android/Linux 系统、U-Boot 以及 recovery 之间的通信
    - oem.img
        - 给厂家使用，用于存放厂家的APP或数据，该镜像会烧写至开发板oem 分区
        - 系统启动之后会将其挂载到/oem目录
    - recovery.img
        - 用于进入recovery模式
        - recovery.img 会烧录到开发板recovery分区
        - ramdisk(进入 recovery 模式时挂载该根文件系统) + 内核镜像 + 内核DTB + resource.img
    - userdata.img
        - 给用户使用，可用于存放用户的App或数据
        - 该镜像会烧写至开发板userdata 分区
        - 系统启动之后，会将其挂载到/userdata目录

# 组成
0. **device配置**
    - 这一个配置, 控制u-boot镜像, 控制kernel镜像, 控制buildroot镜像
1. **u-boot镜像**
    - 如何单独编译u-boot, 不依赖外部
2. **kernel镜像**
3. **rootfs镜像**
4. **updateimg镜像**


# 移植计划

0. **阶段一 (最小 defconfig)**
    - defconfig默认机制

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





