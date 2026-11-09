
# 建立启动kernel启动认知

## 一句话总结

> **`start_kernel()` 在单核、关中断的环境里依次搭好架构、内存、调度、中断、时钟、控制台等内核基础设施；随后 `rest_init()` 创建 PID 1（`kernel_init`）和 PID 2（`kthreadd`），并让启动线程（PID 0）转入 CPU 0 的 idle；PID 1 继续完成 SMP 启动、workqueue、全部 initcall、rootfs/initramfs 解包和真实根文件系统挂载，最后 `execve` 用户态 `init`，内核初始化结束并进入 `SYSTEM_RUNNING`。**


如果只记住一条主线：

```text
start_kernel()  →  rest_init()  →  kernel_init()  →  execve(用户态 init)
   搭内核环境       分出 0/1/2 号    初始化驱动与根文件系统      交棒
```

## 启动链总图

```text
┌────────────────────────────── RK3568 上电启动链 ──────────────────────────────┐
│                                                                              │
│  BootROM ──► TPL / MiniLoader（DDR 初始化）──► U-Boot ──► boot.img (FIT)     │
│                                                          │                    │
│                              boot.img 内含：kernel + fdt + resource           │
│                              U-Boot 校验后跳转到 kernel entry，              │
│                              x0 = DTB 物理地址，x1~x3 = 0                     │
│                                                          │                    │
│                                                          ▼                    │
│              arch/arm64/kernel/head.S : primary_entry                        │
│                ├─ preserve_boot_args()      保存 x0~x3                       │
│                ├─ init_kernel_el()          确定 EL / 异常级别               │
│                ├─ __create_page_tables()    建早期页表                       │
│                ├─ __cpu_setup()             CPU 初始化                       │
│                └─ __primary_switch()                                          │
│                       └─ __primary_switched()                                │
│                            ├─ SP   = init_thread_union + THREAD_SIZE         │
│                            ├─ sp_el0 = &init_task                            │
│                            ├─ 清 BSS、映射 FDT、__fdt_pointer = x21          │
│                            └─ b start_kernel                                 │
│                                                          │                    │
└──────────────────────────────────────────────────────────┼────────────────────┘
                                                           ▼
                          ┌───────────────────────────────────────────────────┐
                          │ init/main.c : start_kernel()                      │
                          │ 单核 / 关中断 / PID 0 / __init 段可写              │
                          └───────────────────────┬───────────────────────────┘
                                                  ▼
                          ┌───────────────────────────────────────────────────┐
                          │ rest_init()                                       │
                          │   ├─ kernel_thread(kernel_init) ──► PID 1         │
                          │   ├─ kernel_thread(kthreadd)    ──► PID 2         │
                          │   └─ cpu_startup_entry()        ──► PID 0 变 idle │
                          └───────────────────────┬───────────────────────────┘
                                                  ▼
                          ┌───────────────────────────────────────────────────┐
                          │ PID 1 : kernel_init()                             │
                          │   ├─ kernel_init_freeable()                        │
                          │   │    ├─ wait kthreadd_done                       │
                          │   │    ├─ smp_init()          ──► 4×A55 online     │
                          │   │    ├─ do_basic_setup()                         │
                          │   │    │     └─ do_initcalls()                     │
                          │   │    │           └─ populate_rootfs()（rootfs级）│
                          │   │    └─ prepare_namespace() ──► 挂真实根         │
                          │   ├─ free_initmem() + mark_readonly()              │
                          │   ├─ system_state = SYSTEM_RUNNING                 │
                          │   └─ run_init_process() ──► execve(/sbin/init)     │
                          └───────────────────────┬───────────────────────────┘
                                                  ▼
                                          用户态 init 进程
```

## 三进程分叉图

```text
                     init_task（PID 0，swapper/0）
                     start_kernel() 的当前上下文
                               │
                          rest_init()
              ┌────────────────┼──────────────────┐
              │                │                  │
   kernel_thread()      kernel_thread()    schedule + cpu_startup_entry
              │                │                  │
              ▼                ▼                  ▼
          PID 1            PID 2              CPU0 idle
       kernel_init       kthreadd            swapper/0
              │                │
              │                └── 所有内核线程的父进程
              │                    （kworker、ksoftirqd、migration…）
              └── 所有用户进程的祖先
                  （init/systemd/busybox init）
```
- Linux 约定 **PID 1 必须是 init**，所以先创建 `kernel_init`；
- 但 `kernel_init` 后续会创建内核线程，而内核线程的父进程必须是 `kthreadd`；
- 如果先调度 `kernel_init`，它可能在 `kthreadd` 还不存在时调用 `kthread_create()`，从而 OOPS。


## rootfs 与 initramfs：两种根文件系统路线

```text
                       rootfs（内核内建 ramfs/tmpfs）
                                   │
                 ┌─────────────────┴──────────────────┐
                 │                                    │
        rootfs 中存在 /init                    rootfs 中无 /init
        （initramfs 自带 init）               （本 SDK 的默认情况）
                 │                                    │
    kernel_init 跳过 prepare_namespace       prepare_namespace()
                 │                                    │
        exec /init（用户态 initramfs init）   root= → 真实块设备
                 │                                    │
    /init 自己挂载真实根并 switch_root       mount_root() → /root
                 │                                    │
                 └──────────────► 用户态 init ◄───────┘
```
`rootfs` 不是某个磁盘分区，而是 **VFS 在初始化时自动挂载的一个内存文件系统**，永远是 `/` 的最初形态。`vfs_caches_init()` → `mnt_init()` → `init_rootfs()` + `init_mount_tree()` 完成挂载。

- 如果命令行没有 `root=` 且允许 tmpfs，`rootfs` 使用 tmpfs；
- 否则使用 ramfs（本 SDK 的情况）。

## 用户态 init 的启动顺序

`kernel_init()` 按固定优先级尝试：

```text
1. ramdisk_execute_command     ← rdinit= 或默认 "/init"
        │ 失败
        ▼
2. execute_command             ← init= 指定的程序；失败直接 panic
        │ 未指定/失败
        ▼
3. CONFIG_DEFAULT_INIT         ← 编译期默认 init（本配置为空）
        │ 失败
        ▼
4. /sbin/init → /etc/init → /bin/init → /bin/sh
        │ 全部失败
        ▼
panic("No working init found. Try passing init= option to kernel. ...")
```


# busybox-init
1. **链接成/sbin/init**
2. **busybox-init内部直接访问/etc/inittab**


# 遇到的问题及解决方法
## 大量pty, tty设备
1. **通过修改配置彻底关闭**
```
CONFIG_VT=y
CONFIG_VT_CONSOLE=y
CONFIG_UNIX98_PTYS=y
CONFIG_LEGACY_PTYS=y
CONFIG_LEGACY_PTY_COUNT=256
CONFIG_SERIAL_8250_NR_UARTS=10
CONFIG_SERIAL_8250_RUNTIME_UARTS=10
CONFIG_FIQ_DEBUGGER=y
CONFIG_DEVTMPFS_MOUNT=y
```
2. **设备**
    - /dev/ttyFIQ0: CONFIG_FIQ_DEBUGGER, 当前串口 console
    - /dev/ttyS0..ttyS9: CONFIG_SERIAL_8250 + UART 节点
    - /dev/tty0..tty63: CONFIG_VT / CONFIG_VT_CONSOLE, 本地显示/虚拟终端
    - /dev/tty: 当前进程控制终端
    - /dev/ptmx: CONFIG_UNIX98_PTYS, pty/ssh/telnet使用
    - /dev/pts/N: UNIX98 pty，按需创建
    - /dev/pty*: CONFIG_LEGACY_PTYS
    - /dev/ttyprintk: CONFIG_TTY_PRINTK

3. **增加启动脚本, 删除不需要的设备节点**
```sh
rm -f /dev/pty*
rm -f /dev/ttyprintk
rm -f /dev/tty[0-9]*
```

## fstab: 挂载
1. **格式**
```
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
```
2. **使用者**
    - `mount`和`umount`
        - mount读取fstab来获取挂载一个设备所需的全部信息
            - mount -a: 让mount按照fstab的记载挂载所有标记为"自动挂载"的文件系统
        - umount读取fstab来正确卸载文件系统
    - `fsck`
        - 文件系统检查工具
        - 读取fstab, 根据其中的`pass`字段来决定启动时是否需要检查文件系统, 以及检查的先后顺序

### init进程, busybox init, /etc/inittab
1. **基本认知**
    - 内核启动的时候, 最后会指定init进程启动: /bin/init, /sbin/init, /usr/bin/init
    - 在busybox的init源码init.c中, 指定访问`/etc/inittab`
2. **/etc/inittab**: 其中执行了mount -a
```sh
# /etc/inittab
#
# Copyright (C) 2001 Erik Andersen <andersen@codepoet.org>
#
# Note: BusyBox init doesn't support runlevels.  The runlevels field is
# completely ignored by BusyBox init. If you want runlevels, use
# sysvinit.
#
# Format for each entry: <id>:<runlevels>:<action>:<process>
#
# id        == tty to run on, or empty for /dev/console
# runlevels == ignored
# action    == one of sysinit, respawn, askfirst, wait, and once
# process   == program to run

# Startup the system
::sysinit:/bin/mount -t proc proc /proc
::sysinit:/bin/mount -o remount,rw /
::sysinit:/bin/mkdir -p /dev/pts /dev/shm
::sysinit:/bin/mount -a
::sysinit:/bin/mkdir -p /run/lock/subsys
::sysinit:/sbin/swapon -a
null::sysinit:/bin/ln -sf /proc/self/fd /dev/fd
null::sysinit:/bin/ln -sf /proc/self/fd/0 /dev/stdin
null::sysinit:/bin/ln -sf /proc/self/fd/1 /dev/stdout
null::sysinit:/bin/ln -sf /proc/self/fd/2 /dev/stderr
::sysinit:/bin/hostname -F /etc/hostname
# now run any rc scripts
::sysinit:/etc/init.d/rcS

# Put a getty on the serial port
console::respawn:/sbin/getty -L console 0 vt100 # GENERIC_SERIAL

# Stuff to do for the 3-finger salute
#::ctrlaltdel:/sbin/reboot

# Stuff to do before rebooting
::shutdown:/etc/init.d/rcK
::shutdown:/sbin/swapoff -a
::shutdown:/bin/umount -a -r
```
### 关于userdata挂载目录的resize
1. **e2fsprogs工具集**
    - 是ext2/ext3/ext4 文件系统的用户态工具集
    - **resize2fs**
        - 功能: 在线/离线扩容、缩容ext文件系统
    - **tune2fs**
        - 功能: 调整ext文件系统的超级块参数
        - 常用操作：修改 UUID、修改卷标、调整最大挂载次数、关闭日志、设置保留块、修改文件系统特性
        - 注意
            - 需要先 umount, 在执行操作
            - 禁止对已挂载的分区执行e2fsck
    - **e2fsck**
        - 功能: ext文件系统完整性检查与修复
        - 断电、异常重启后，用来检查文件系统是否损坏，修复日志、inode、块位图错误
        - 注意
            - 需要先 umount, 在执行操作
            - 禁止对已挂载的分区执行e2fsck
2. **增加e2fsprogs软件包**
```
# 1 buildroot/package中增加e2fsprogs配置
# 2 buildroot/package/Config.in中包含e2fsprogs的Config.in
由于e2fsprogs依赖util-linux
buildroot/package/Config.in中还需要包含util-linux
# 3 rk3568_ai_camera_defconfig中启用e2fsprogs包
# 4 构建
```
3. **增加启动脚本, 对挂载的文件系统进行resize**: 如果目录大小已经满足标准, 就不需要resize了
```sh
#!/bin/sh
#
# resize_userdata.sh  (无参数版本)
# 自动识别 /userdata 对应的块设备, 依次执行:
#   1) 确保 /userdata 存在
#   2) 查挂载状态
#   3) 若已挂载则 umount
#   4) resize2fs
#   5) 重新挂载
#
# 依赖: 仅 POSIX shell 内建 (read / case / command -v), 不用 awk
#

MOUNT_POINT="/userdata"

MOUNTED_DEV=""
MOUNT_FSTYPE=""
MOUNT_OPTS=""

log()  { echo "[INFO]  $*"; }
warn() { echo "[WARN]  $*" >&2; }
die()  { echo "[ERROR] $*" >&2; exit 1; }

# 解析 /proc/mounts, 结果写入 MOUNTED_DEV / MOUNT_FSTYPE / MOUNT_OPTS
# 返回 0 表示 /userdata 已挂载, 1 表示未挂载
find_mount_info() {
    MOUNTED_DEV=""
    MOUNT_FSTYPE=""
    MOUNT_OPTS=""
    while read -r dev mp fstype opts _; do
        if [ "$mp" = "$MOUNT_POINT" ]; then
            MOUNTED_DEV="$dev"
            MOUNT_FSTYPE="$fstype"
            MOUNT_OPTS="$opts"
            return 0
        fi
    done < /proc/mounts
    return 1
}

# ---------------- 1. 确保 /userdata 存在 ----------------
if [ ! -d "$MOUNT_POINT" ]; then
    log "$MOUNT_POINT 不存在, 创建中..."
    mkdir -p "$MOUNT_POINT" || die "创建 $MOUNT_POINT 失败"
else
    log "$MOUNT_POINT 已存在"
fi

# ---------------- 2. 确定设备 ----------------
DEV=""
if find_mount_info; then
    log "$MOUNT_POINT 已挂载: 设备=$MOUNTED_DEV 类型=$MOUNT_FSTYPE 选项=$MOUNT_OPTS"
    DEV="$MOUNTED_DEV"
else
    log "$MOUNT_POINT 未挂载, 从 /etc/fstab 查找设备"
    if [ -f /etc/fstab ]; then
        while read -r fdev fmp ffstype fopts _; do
            # 跳过注释行和空行
            case "$fdev" in
                \#*|"") continue ;;
            esac
            if [ "$fmp" = "$MOUNT_POINT" ]; then
                DEV="$fdev"
                MOUNT_FSTYPE="$ffstype"
                MOUNT_OPTS="$fopts"
                break
            fi
        done < /etc/fstab
    fi

    # 把 UUID=/LABEL= 解析成真实块设备
    case "$DEV" in
        UUID=*|LABEL=*)
            command -v findfs >/dev/null 2>&1 || \
                die "fstab 中是 $DEV, 但系统没有 findfs, 无法解析"
            DEV=$(findfs "$DEV") || die "findfs 解析 $DEV 失败"
            ;;
    esac

    [ -n "$DEV" ] || die "既未挂载, /etc/fstab 中也没有 $MOUNT_POINT, 无法确定设备"
    log "从 fstab 得到设备: $DEV (类型=$MOUNT_FSTYPE 选项=$MOUNT_OPTS)"
fi

[ -b "$DEV" ] || die "$DEV 不是块设备"

# ---------------- 3. 卸载 ----------------
if find_mount_info; then
    log "卸载 $MOUNT_POINT ..."
    umount "$MOUNT_POINT" || {
        warn "umount 失败, 1 秒后重试..."
        sleep 1
        umount "$MOUNT_POINT" || die "卸载 $MOUNT_POINT 失败 (可能有进程占用)"
    }
    find_mount_info && die "$MOUNT_POINT 卸载后仍处于挂载状态"
    log "卸载完成"
fi

# ---------------- 4. resize2fs ----------------
log "开始 resize2fs $DEV ..."
if command -v e2fsck >/dev/null 2>&1; then
    log "执行 e2fsck -f $DEV ..."
    e2fsck -f -y "$DEV" || warn "e2fsck 返回非 0, 继续尝试 resize2fs"
fi
resize2fs "$DEV" || die "resize2fs $DEV 失败"
log "resize2fs 完成"

# ---------------- 5. 重新挂载 ----------------
log "挂载 $DEV 到 $MOUNT_POINT ..."
if [ -n "${MOUNT_FSTYPE:-}" ] && [ "$MOUNT_FSTYPE" != "auto" ]; then
    mount -t "$MOUNT_FSTYPE" -o "${MOUNT_OPTS:-defaults}" "$DEV" "$MOUNT_POINT"
else
    mount "$DEV" "$MOUNT_POINT"
fi || die "挂载 $DEV 到 $MOUNT_POINT 失败"

# ---------------- 验证 ----------------
log "当前状态:"
if find_mount_info; then
    log "  $MOUNTED_DEV on $MOUNT_POINT type $MOUNT_FSTYPE ($MOUNT_OPTS)"
else
    warn "验证时发现 $MOUNT_POINT 未处于挂载状态"
fi
df -h "$MOUNT_POINT" 2>/dev/null || true

log "全部完成"
```
4. **总结**
    - 对于userdata.img, 可以在启动的时候进行resize
    - 如果已经满足大小, 就不需要重新resize



## buildroot增量构建问题
1. **buildroot不会自动重配已构建的包**
    - 清理后重新构建
        - make -C buildroot O="$PWD/output/buildroot" packagename-dirclean
    - 重新配置, 重新构建
        - make -C buildroot O="$PWD/output/buildroot" e2fsprogs-reconfigure
        - make -C buildroot O="$PWD/output/buildroot" e2fsprogs-rebuild

## /dev/root
1. **/dev/root是什么**
    - 不是一个真实存在的物理设备节点
    - 是一个由内核或启动加载器在启动早期动态创建的“符号链接”或“别名”
    - 最终指向你存放根文件系统的那个真实块设备分区
    - 在你以 initramfs 方式启动时，内核会先加载一个临时的内存文件系统
    - 然后由 initramfs 中的脚本去查找真正的根分区（例如 /dev/mmcblk0p2），找到后通过 switch_root 切换过去
    - 为了保持兼容性，内核会把这个真实的根分区“包装”成 /dev/root 这个名字



# 定制需求
1. **rootfs overlay**: 覆盖
    - target-finalize: 会调用某个变量指定的目录下的脚本
    - 这里启动的时候, 新的脚本无法执行, 没有可执行权限
    - 在POST变量指定的脚本中给init脚本增加可执行权限
2. **启动输入密码**: 如何删除
    - BR2_TARGET_GENERIC_ROOT_PASSWD=""
## 启动后的用户创建
### 厂商启动无需输入密码
1. **配置**
    - buildroot/package/busybox/busybox.mk中存在/etc/inittab的生成逻辑
        - BR2_TARGET_SERIAL_SHELL_SH=y
            - BUSYBOX_SERIAL_SHELL = "::respawn:-/bin/sh"
        - BR2_TARGET_SERIAL_SHELL_LOGIN=y
            - BUSYBOX_SERIAL_SHELL = "::respawn:-/bin/login"
    - 厂商板: root@ATK-DLRK3568:/# 
2. **设计原理: /etc/inittab**
    - ::：使用 /dev/console
    - -/bin/sh：以 login shell 方式直接启动 root shell
    - 不经过 getty/login
    - 没有登录提示、没有密码
    - shell 的工作目录是 /
    - 因为 BR2_PACKAGE_ROCKCHIP=y 时，Buildroot 的默认选择是：
        - BR2_TARGET_SERIAL_SHELL_SH=y
### 个人裁剪板
1. **启动登陆**
    - Welcome to RK3568 AI Camera
        - rk3568-ai-camera login:
        - Password:
        - login[213]: root login on 'console'
           - ~ #
2. **设计原理: /etc/inittab**
    - 先启动 getty
    - getty 打印 /etc/issue，所以看到 Welcome to RK3568 AI Camera
    - 然后提示 rk3568-ai-camera login:
    - 输入 root 后由 login 要求密码
    - 登录成功后打印 login[213]: root login on 'console'
    - shell 登录后进入 /root，所以提示 ~ #

## 分区自动挂载
1. **原理**
    - busybox init /etc/inittab
        - mount -a 访问 /etc/fstab
        - 在fstab中指定待挂载的对象
2. **分区表**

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

3. **fstab**
```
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
```

4. **PARTLABEL**
    - busybox.fragment
        - CONFIG_FEATURE_MOUNT_LABEL=y
        - 所以支持按照分区挂载
        - mount -a 能解析 PARTLABEL=oem / PARTLABEL=userdata
    - 按 GPT 分区标签查找分区；分区名来自 parameter.txt 的
    - 分区排查
        - cat /proc/partitions
        - fdisk -l /dev/mmcblk0
        - cat /proc/mounts
    - 工具
        - CONFIG_FDISK=y
        - CONFIG_FEATURE_FDISK_WRITABLE=y
        - CONFIG_FEATURE_GPT_LABEL=y
        - CONFIG_BLKID=y