misc、oem、userdata 三个分区的性质不同：
 
- oem、userdata 是 ext4 文件系统，可以用 fstab 挂载。
- misc 是裸分区，里面是 BCB 数据，不是文件系统，不能挂载。
 
1. 修改 fstab

文件：

D:\Linux\RK3568_AI_Camera\br2-external\board\rk3568_ai_camera\rootfs-overlay\etc\fstab

在末尾增加：

fstab
# 厂商分区
PARTLABEL=oem       /oem       ext4  defaults  0 2

# 用户数据分区
PARTLABEL=userdata  /userdata  ext4  defaults  0 2

完整文件示例：

fstab
# <file system>  <mount pt>  <type>     <options>                 <dump> <pass>
/dev/root        /           ext4       rw,noauto                 0      1
proc             /proc       proc       defaults                  0      0
devtmpfs         /dev        devtmpfs   defaults                  0      0
devpts           /dev/pts    devpts     mode=0620,ptmxmode=0666,gid=5 0 0
sysfs            /sys        sysfs      defaults                  0      0
tmpfs            /tmp        tmpfs      mode=1777                 0      0
tmpfs            /run        tmpfs      mode=0755,nosuid,nodev    0      0
tmpfs            /dev/shm    tmpfs      nosuid,nodev,noexec       0      0

PARTLABEL=oem       /oem       ext4  defaults  0 2
PARTLABEL=userdata  /userdata  ext4  defaults  0 2

字段说明：

┌───────────────┬───────────────────────────────────────────────────────────────────────────────────────┐
│     字段      │                                         含义                                          │
├───────────────┼───────────────────────────────────────────────────────────────────────────────────────┤
│ PARTLABEL=oem │ 按 GPT 分区标签查找分区；分区名来自 parameter.txt 的 (oem)                            │
├───────────────┼───────────────────────────────────────────────────────────────────────────────────────┤
│ /oem          │ 挂载点；post-build.sh 已经创建了 /oem 和 /userdata                                    │
├───────────────┼───────────────────────────────────────────────────────────────────────────────────────┤
│ ext4          │ 文件系统类型；mk-firmware.sh 生成的 oem.img/userdata.img 是 ext4                      │
├───────────────┼───────────────────────────────────────────────────────────────────────────────────────┤
│ defaults      │ 默认挂载选项，等价于 rw,suid,dev,exec,auto,nouser,async                               │
├───────────────┼───────────────────────────────────────────────────────────────────────────────────────┤
│ 0 2           │ dump/pass 字段；当前 BusyBox 没启用 FSCK，pass 实际不生效，写 0 2 与参考 SDK 一致即可 │
└───────────────┴───────────────────────────────────────────────────────────────────────────────────────┘

2. 为什么可以用 PARTLABEL=

当前 defconfig 使用了：

kconfig
BR2_PACKAGE_BUSYBOX_CONFIG_FRAGMENT_FILES="board/rockchip/common/base/busybox.fragment"

busybox.fragment 中有：

CONFIG_FEATURE_MOUNT_LABEL=y

同时 BusyBox 包带有 Rockchip 补丁：

package/busybox/0006-Support-PARTLABEL.patch

因此 BusyBox 的 mount -a 能解析 PARTLABEL=oem / PARTLABEL=userdata。

如果以后把 BusyBox 配置改回 busybox-min.config 且不带这个 fragment，PARTLABEL= 就会失效，需要改用 /dev/mmcblk0pX。

3. 为什么 misc 不能挂载

parameter.txt 中：

misc: 0x00002000@0x00006000

即 4 MiB 的裸分区。misc.img 是 48K 的 BCB 数据，BCB 结构从分区偏移 16 KiB 开始：

offset 0x0000 ~ 0x3FFF：保留
offset 0x4000：BCB 结构

它不是 ext4/FAT 等文件系统。如果在 fstab 中写：

fstab
PARTLABEL=misc  /misc  ext4  defaults  0 0

mount -a 会失败，甚至拖慢启动。

如果你只是想查看 misc 内容，可以在板端执行：

# 1. 确认 misc 分区号
cat /proc/partitions
dmesg | grep -i mmcblk

# 2. 假设 misc 是 /dev/mmcblk0p2，读取 BCB 前 64 字节
dd if=/dev/mmcblk0p2 bs=1 skip=16384 count=64 2>/dev/null | od -Ax -tx1z

或者：

dd if=/dev/mmcblk0p2 bs=1 skip=16384 count=64 2>/dev/null | xxd

BusyBox 当前配置里 CONFIG_OD=y、CONFIG_XXD=y，所以 od/xxd 可用。

不要对 misc 执行 mkfs，否则会破坏 BCB，影响 recovery/升级流程。

4. 重新构建和验证

修改 fstab 后需要重新生成 rootfs 和整机镜像：

cd /home/ybf/RK3568_AI_Camera/RK3568_AI_Camera

./build.sh rootfs
./build.sh firmware
./build.sh updateimg

或者：

./build.sh all

烧录后在板端检查：

mount | grep -E 'oem|userdata'
df -h /oem /userdata
cat /proc/mounts | grep -E 'oem|userdata'

预期：

/dev/mmcblk0p7 on /oem type ext4 ...
/dev/mmcblk0p8 on /userdata type ext4 ...

5. 挂载失败时的排查

1. 确认分区存在：

cat /proc/partitions
ls -l /dev/mmcblk0p*

2. 确认文件系统：

blkid /dev/mmcblk0p7
blkid /dev/mmcblk0p8

当前 BusyBox 最小配置没有 CONFIG_BLKID，所以 blkid 可能不存在；可以在构建机上检查镜像：

file output/firmware/oem.img
file output/firmware/userdata.img

3. 如果 PARTLABEL= 解析失败，临时改用设备路径：

# 根据 /proc/partitions 实际编号替换
mount -t ext4 /dev/mmcblk0p7 /oem
mount -t ext4 /dev/mmcblk0p8 /userdata

4. 确认 oem.img / userdata.img 不是空文件。当前 mk-firmware.sh 生成的是 8 MiB 空 ext4 占位；userdata 分区实际是 grow
 的，后续阶段可以在首次启动时用 resize2fs 扩展。





1. 直接映射
 
┌───────────┬───────────────┬───────────┬────────────────────┬──────────┬─────────────────┐
│   设备    │ #blocks (KiB) │   大小    │ parameter 中的大小 │  分区名  │      用途       │
├───────────┼───────────────┼───────────┼────────────────────┼──────────┼─────────────────┤
│ mmcblk0p1 │          4096 │     4 MiB │ 0x2000 扇区        │ uboot    │ U-Boot 镜像     │
├───────────┼───────────────┼───────────┼────────────────────┼──────────┼─────────────────┤
│ mmcblk0p2 │          4096 │     4 MiB │ 0x2000 扇区        │ misc     │ BCB 裸分区      │
├───────────┼───────────────┼───────────┼────────────────────┼──────────┼─────────────────┤
│ mmcblk0p3 │         65536 │    64 MiB │ 0x20000 扇区       │ boot     │ kernel FIT 镜像 │
├───────────┼───────────────┼───────────┼────────────────────┼──────────┼─────────────────┤
│ mmcblk0p4 │        131072 │   128 MiB │ 0x40000 扇区       │ recovery │ recovery        │
├───────────┼───────────────┼───────────┼────────────────────┼──────────┼─────────────────┤
│ mmcblk0p5 │         32768 │    32 MiB │ 0x10000 扇区       │ backup   │ 保留            │
├───────────┼───────────────┼───────────┼────────────────────┼──────────┼─────────────────┤
│ mmcblk0p6 │       6291456 │     6 GiB │ 0xc00000 扇区      │ rootfs   │ 根文件系统      │
├───────────┼───────────────┼───────────┼────────────────────┼──────────┼─────────────────┤
│ mmcblk0p7 │        131072 │   128 MiB │ 0x40000 扇区       │ oem      │ 厂商分区        │
├───────────┼───────────────┼───────────┼────────────────────┼──────────┼─────────────────┤
│ mmcblk0p8 │      54444000 │ ≈51.9 GiB │ userdata:grow      │ userdata │ 用户数据        │
└───────────┴───────────────┴───────────┴────────────────────┴──────────┴─────────────────┘

对应关系：

mmcblk0p1 -> uboot
mmcblk0p2 -> misc
mmcblk0p3 -> boot
mmcblk0p4 -> recovery
mmcblk0p5 -> backup
mmcblk0p6 -> rootfs
mmcblk0p7 -> oem
mmcblk0p8 -> userdata

2. 换算依据

parameter.txt 中：

CMDLINE: mtdparts=:0x00002000@0x00004000(uboot),0x00002000@0x00006000(misc),0x00020000@0x00008000(boot),0x
00040000@0x00028000(recovery),0x00010000@0x00068000(backup),0x00c00000@0x00078000(rootfs),0x00040000@0x00c
78000(oem),-@0x00cb8000(userdata:grow)

- parameter.txt 的单位是 512 字节扇区。
- /proc/partitions 的 #blocks 单位是 1024 字节。
- 所以：

KiB = 扇区数 / 2

例如：

uboot:    0x2000 = 8192 扇区 / 2 = 4096 KiB = 4 MiB
boot:     0x20000 = 131072 扇区 / 2 = 65536 KiB = 64 MiB
rootfs:   0xc00000 = 12582912 扇区 / 2 = 6291456 KiB = 6 GiB
oem:      0x40000 = 262144 扇区 / 2 = 131072 KiB = 128 MiB

userdata 是 grow，即占用剩余空间，所以是 54444000 KiB。

3. 在板端进一步确认

方法一：看挂载结果

rootfs 挂载后：

mount | grep ' / '

通常是：

/dev/root on / type ext4 ...

内核启动参数是：

root=PARTUUID=614e0000-0000

对应的就是 rootfs 分区，也就是 mmcblk0p6。

挂载 oem/userdata 后：

mount | grep -E 'oem|userdata'
# /dev/mmcblk0p7 on /oem type ext4 ...
# /dev/mmcblk0p8 on /userdata type ext4 ...

方法二：看内核日志

dmesg | grep -E 'mmcblk0|GPT|partition'

通常会看到：

mmcblk0: p1 p2 p3 p4 p5 p6 p7 p8

但不一定打印 GPT 分区名，所以主要还是靠大小对照。

方法三：启用 BusyBox fdisk 查看 GPT 名称

当前 busybox-min.config 关闭了 CONFIG_FDISK，所以板端没有 fdisk/blkid/fdisk -l 可用。

如果需要在板端直接看到分区名，可以在：

buildroot/board/rockchip/common/base/busybox.fragment

中增加：

CONFIG_FDISK=y
CONFIG_FEATURE_FDISK_WRITABLE=y
CONFIG_FEATURE_GPT_LABEL=y
CONFIG_BLKID=y

然后重新构建 rootfs：

./build.sh rootfs

板端执行：

fdisk -l /dev/mmcblk0

BusyBox fdisk 的 GPT 输出会包含 Name 列：

Number  Start (sector)    End (sector)  Size Name
   1            16384            24575   4M uboot
   2            24576            32767   4M misc
   3            32768           163839  64M boot
   4           163840           425983 128M recovery
   5           425984           491519  32M backup
   6           491520        13074431   6G rootfs
   7         13074432        13336575 128M oem
   8         13336576       122224639 52G userdata

方法四：查看 /dev/disk/by-partlabel

如果 rootfs 里有 udev，可以看：

ls -l /dev/disk/by-partlabel/

但当前系统使用的是 devtmpfs only，没有 udev，所以这个目录通常不存在。

4. 注意点

1. mmcblk0p1 是 uboot 分区，但 MiniLoaderAll.bin 是 loader，不是这个分区的内容；loader 由 rkImageMaker
 写到磁盘的 loader 区域。
2. mmcblk0p2 是 misc，不能挂载；它是 4 MiB 裸分区，BCB 在偏移 16 KiB。
3. mmcblk0p4 是 recovery，当前镜像没有生成 recovery.img，所以这个分区可能是空的或保留旧数据。
4. mmcblk0p5 是 backup，32 MiB 保留。
5. mmcblk0p7 是 oem，分区 128 MiB，但当前 oem.img 只有 8 MiB 的 ext4 占位，挂载后文件系统可用空间是 8
 MiB。
6. mmcblk0p8 是 userdata，分区约 52 GiB，但当前 userdata.img 只有 8 MiB；后续需要在首次启动时 resize2fs
 扩展到整个分区。




下面分两部分：/dev 下 pty/tty 裁剪，以及为什么没有 /dev/video*。
 
---
 
一、/dev 下大量 pty/tty 如何裁剪

先区分这些节点分别来自哪里。

1. 先看节点类型

在板端执行：

ls -l /dev | grep -E 'tty|pty'
cat /proc/tty/drivers
cat /proc/consoles
ls /sys/class/tty

常见来源：

┌───────────────────┬────────────────────────────────┬──────────────────────────────────────────┐
│       节点        │              来源              │                 是否必需                 │
├───────────────────┼────────────────────────────────┼──────────────────────────────────────────┤
│ /dev/ttyFIQ0      │ CONFIG_FIQ_DEBUGGER            │ 当前串口 console，保留                   │
├───────────────────┼────────────────────────────────┼──────────────────────────────────────────┤
│ /dev/ttyS0..ttyS9 │ CONFIG_SERIAL_8250 + UART 节点 │ 只保留实际使用的                         │
├───────────────────┼────────────────────────────────┼──────────────────────────────────────────┤
│ /dev/tty0..tty63  │ CONFIG_VT / CONFIG_VT_CONSOLE  │ 无本地显示/虚拟终端时可全部去掉          │
├───────────────────┼────────────────────────────────┼──────────────────────────────────────────┤
│ /dev/tty          │ 当前进程控制终端               │ 保留                                     │
├───────────────────┼────────────────────────────────┼──────────────────────────────────────────┤
│ /dev/ptmx         │ CONFIG_UNIX98_PTYS             │ 需要 pty/ssh/telnet 时保留               │
├───────────────────┼────────────────────────────────┼──────────────────────────────────────────┤
│ /dev/pts/N        │ UNIX98 pty，按需创建           │ 不是预先创建；有 N 个说明有 N 个活跃 pty │
├───────────────────┼────────────────────────────────┼──────────────────────────────────────────┤
│ /dev/pty*         │ CONFIG_LEGACY_PTYS             │ 一般不需要，可关闭                       │
├───────────────────┼────────────────────────────────┼──────────────────────────────────────────┤
│ /dev/ttyprintk    │ CONFIG_TTY_PRINTK              │ 一般不需要，可关闭                       │
└───────────────────┴────────────────────────────────┴──────────────────────────────────────────┘

参考内核当前配置（kernel/.config）是：

kconfig
CONFIG_VT=y
CONFIG_VT_CONSOLE=y
CONFIG_UNIX98_PTYS=y
CONFIG_LEGACY_PTYS=y
CONFIG_LEGACY_PTY_COUNT=256
CONFIG_SERIAL_8250_NR_UARTS=10
CONFIG_SERIAL_8250_RUNTIME_UARTS=10
CONFIG_FIQ_DEBUGGER=y
CONFIG_DEVTMPFS_MOUNT=y

所以会看到：

- tty0..tty63：VT
- ttyS0..ttyS9：10 个 8250 UART
- /dev/pty*：最多 256 组 legacy pty
- /dev/pts/N：活跃的 UNIX98 pty
- ttyFIQ0：FIQ debugger console

2. 正确的裁剪方式：改内核配置

（1）去掉虚拟终端 tty0..tty63

如果板子只用串口 console，不用本地显示/虚拟终端：

kconfig
# CONFIG_VT is not set
# CONFIG_VT_CONSOLE is not set

去掉后：

- 不再创建 /dev/tty0..tty63
- 不影响 /dev/ttyFIQ0 串口 console
- 如果以后要用 framebuffer console，需要重新打开

（2）去掉 legacy pty

kconfig
# CONFIG_LEGACY_PTYS is not set

保留：

kconfig
CONFIG_UNIX98_PTYS=y

这样：

- 不再创建大量 /dev/pty*
- 仍保留 /dev/ptmx 和按需创建的 /dev/pts/N

如果系统完全不需要 pty（没有 ssh/telnet/需要 pty 的应用），也可以把 CONFIG_UNIX98_PTYS 关掉，但一般不建议，很多程序会用到
pty。

（3）减少 8250 UART 数量

kconfig
CONFIG_SERIAL_8250_NR_UARTS=2
CONFIG_SERIAL_8250_RUNTIME_UARTS=2

同时检查 DTB，只使能实际使用的 UART：

&uart0 { status = "disabled"; };
&uart1 { status = "disabled"; };
&uart2 { status = "disabled"; };
&uart3 { status = "okay"; };
...

注意：当前自定义 DTS 里 &uart2 被禁用，因为调试串口走的是 ttyFIQ0（FIQ debugger），不是普通 8250 ttyS2。

（4）去掉 ttyprintk

kconfig
# CONFIG_TTY_PRINTK is not set

（5）不要误关 FIQ debugger

如果 console 是：

console=ttyFIQ0

就必须保留：

kconfig
CONFIG_FIQ_DEBUGGER=y
CONFIG_FIQ_DEBUGGER_CONSOLE=y

否则串口 console 会失效。

3. 临时方案：rootfs 启动脚本清理

如果暂时不想重编内核，可以在 rootfs overlay 里加一个启动脚本：

#!/bin/sh
# br2-external/board/rk3568_ai_camera/rootfs-overlay/etc/init.d/S00trimdev

rm -f /dev/pty*
rm -f /dev/ttyprintk
rm -f /dev/tty[0-9]*

说明：

- /dev/tty[0-9]* 只匹配 tty0..tty63，不会匹配 ttyS0、ttyFIQ0、/dev/tty。
- 不要删除 /dev/pts/*；它们是活跃 pty，进程关闭后会自动消失。
- 这只是"启动后删除"，不是从内核层面不创建；重编内核更彻底。

脚本需要可执行：

chmod +x br2-external/board/rk3568_ai_camera/rootfs-overlay/etc/init.d/S00trimdev

Buildroot 当前使用：

kconfig
BR2_ROOTFS_DEVICE_CREATION_DYNAMIC_DEVTMPFS=y

没有 udev/mdev，节点由内核 devtmpfs 创建，所以内核配置是根本手段。

---

二、为什么 /dev 下没有 video 设备

我解析了你当前工程和参考 SDK 的 kernel/boot.img，结论很明确：

1. 当前工程的 boot.img

FIT 里的 DTB 是：

model = "Alientek ATK-DLRK3568 Board"
compatible = "rockchip,rk3568-evb1-ddr4-v10", "rockchip,rk3568"

相机节点状态：

imx415@1a        status = okay
csi2-dphy0       status = okay
rkisp@fdff0000   status = okay
rkisp-vir0       status = okay
mipi-csi2        status = disabled
rkcif@fdfe0000   status = disabled

也就是说，DTB 里 ISP 通路是打开的：

imx415 -> csi2_dphy0 -> rkisp_vir0

但是，当前 boot.img 的内核镜像部分里没有：

video_rkisp
video_rkcif
imx415
imx415_set_fmt

这些驱动字符串。

2. 参考 SDK 的 boot.img

参考 SDK 的 kernel/boot.img 里：

video_rkisp        存在
video_rkcif        存在
imx415_set_fmt     存在

说明参考内核编译进了 camera 驱动。

但它的 DTB 里：

rkisp@fdff0000   status = disabled
rkisp-vir0       status = disabled
csi2-dphy-hw     status = disabled
csi2-dphy0       status = disabled
imx415@1a        status = disabled

也就是说：

┌──────────────────────────┬──────────┬──────────────┐
│           镜像           │ 内核驱动 │ DTB 相机节点 │
├──────────────────────────┼──────────┼──────────────┤
│ 当前工程 kernel/boot.img │ 没有     │ okay         │
├──────────────────────────┼──────────┼──────────────┤
│ 参考 SDK kernel/boot.img │ 有       │ disabled     │
└──────────────────────────┴──────────┴──────────────┘

3. 结论

你当前烧录的 kernel/boot.img：

- DTB 已经把相机管线打开；
- 但内核镜像里没有 rkisp/rkcif/imx415 驱动。

没有驱动去 probe，就不会注册 V4L2 video_device，所以 /dev/video* 不存在。

"内核配置里使能了 MIPI CSI、ISP、Sensor" 只改了源码配置；如果最终没有重新编译内核并替换
kernel/boot.img，板子运行的仍然是旧内核，配置不会生效。

4. 正确修复顺序

第一步：确认内核配置

在参考 SDK 内核源码目录：

cd /home/ybf/rk3568_linux_sdk/kernel
grep -E 'CONFIG_(MEDIA_CONTROLLER|VIDEO_DEV|VIDEO_V4L2|VIDEO_ROCKCHIP_ISP|VIDEO_ROCKCHIP_CIF|VIDEO_IMX415|PHY_ROCKCHIP_CS
I2_DPHY)' .config

应该是：

kconfig
CONFIG_MEDIA_CONTROLLER=y
CONFIG_VIDEO_DEV=y
CONFIG_VIDEO_V4L2=y
CONFIG_VIDEO_V4L2_SUBDEV_API=y
CONFIG_VIDEO_ROCKCHIP_ISP=y
CONFIG_VIDEO_ROCKCHIP_CIF=y
CONFIG_VIDEO_IMX415=y
CONFIG_PHY_ROCKCHIP_CSI2_DPHY=y

注意：

- =y 是编进内核；
- =m 是模块，需要 rootfs 里有 /lib/modules/<version> 并加载；
- 当前最小 rootfs 没有模块工具，也没有模块目录，所以建议直接 =y。

第二步：确认 DTS 相机节点

使用当前的自定义 DTS：

kernel/arch/arm64/boot/dts/rockchip/rk3568-atk-custom.dts

里面应该保持：

&i2c4 { status = "okay"; };
&imx415 { status = "okay"; };
&csi2_dphy_hw { status = "okay"; };
&csi2_dphy0 { status = "okay"; };
&rkisp { status = "okay"; };
&rkisp_mmu { status = "okay"; };
&rkisp_vir0 { status = "okay"; };

如果走 VICAP 路径（Sensor -> DPHY -> MIPI CSI2 -> VICAP），还需要：

&mipi_csi2 { status = "okay"; };
&rkcif { status = "okay"; };
&rkcif_mipi_lvds { status = "okay"; };

当前 DTS 的 mipi_csi2、rkcif 是 disabled，只走 ISP 直连路径。

第三步：重新编译内核和 boot.img

使用 Rockchip SDK 的 kernel 构建：

cd /home/ybf/rk3568_linux_sdk
./build.sh kernel

或者直接：

cd /home/ybf/rk3568_linux_sdk/kernel
./make.sh --skip-config board=ATK_DLRK3568 arch=arm64 \
  defconfig="rockchip_linux_defconfig" \
  dts=rk3568-atk-custom \
  jobs=24

关键是 dts=rk3568-atk-custom，确保最终 boot.img 里的 DTB 是带 camera okay 的那个。

编译完成后检查：

ls -l kernel/boot.img
grep -a 'video_rkisp\|video_rkcif\|imx415_set_fmt' kernel/boot.img | head

有输出，说明内核里带驱动。

第四步：替换工程的 boot.img 并重新打包

cp /home/ybf/rk3568_linux_sdk/kernel/boot.img \
 /home/ybf/RK3568_AI_Camera/RK3568_AI_Camera/kernel/boot.img

cd /home/ybf/RK3568_AI_Camera/RK3568_AI_Camera
./build.sh firmware
./build.sh updateimg

烧录后检查。

第五步：板端验证

uname -a
cat /proc/devices | grep -i video
ls -l /sys/class/video4linux /sys/class/media
ls -l /dev/video* /dev/media* 2>/dev/null
dmesg | grep -iE 'rkisp|rkcif|csi|dphy|imx415|i2c4|probe|defer|failed'

预期：

/dev/video0
/dev/video1
...
/dev/media0
/sys/class/video4linux/video0

如果仍然没有，重点看 dmesg：

- imx415 4-001a: ... failed → sensor 没探测到
- -EPROBE_DEFER → 缺少 clock/regulator/power-domain
- rkisp ... probe failed → ISP 管线依赖没准备好
- 没有 imx415 日志 → I2C4 没通、地址不对、或 sensor 没接

第六步：确认 sensor 硬件

当前 DTS 是 IMX415，I2C4，地址 0x1a。如果实际板子接的是：

- OV13850：需要 CONFIG_VIDEO_OV13850=y 和对应 DTS 节点
- IMX335：需要 CONFIG_VIDEO_IMX335=y 和对应 DTS 节点

参考内核当前配置里：

kconfig
CONFIG_VIDEO_IMX415=y
# CONFIG_VIDEO_OV13850 is not set
# CONFIG_VIDEO_IMX335 is not set

如果硬件不是 IMX415，驱动不会 probe，也不会有 /dev/video*。

可以临时加 i2c-tools 检查：

i2cdetect -y 4

看到 0x1a 说明 IMX415 在 I2C4 上应答。

---

总结

1. pty/tty 裁剪：优先改内核配置：
 - CONFIG_VT=n
 - CONFIG_LEGACY_PTYS=n
 - CONFIG_SERIAL_8250_NR_UARTS 减小
 - 保留 CONFIG_FIQ_DEBUGGER（ttyFIQ0）
 - 临时可用 /etc/init.d/S00trimdev 删除静态节点
2. 没有 /dev/video*：不是 DTB 的问题，而是你当前烧录的 kernel/boot.img 内核部分没有 rkisp/rkcif/imx415
 驱动。需要重新编译带 camera 驱动的内核，并生成同时包含 camera 驱动和camera-enabled DTB 的 boot.img，替换工程里的
 kernel/boot.img 后重新打包烧录。





