
# 启动进程: busybox init
1. **busybox init /etc/inittab**
```sh
# /etc/inittab
# Format for each entry: <id>:<runlevels>:<action>:<process>
#
# id        == tty to run on, or empty for /dev/console
# runlevels == ignored
# action    == one of sysinit, respawn, askfirst, wait, and once
# process   == program to run

# Startup the system
# 挂载 proc 虚拟文件系统（内核导出进程信息，`/proc`），属于内核虚拟文件系统，无实际磁盘分区
::sysinit:/bin/mount -t proc proc /proc
# 内核**早期挂载根文件系统默认只读 (ro)**，这一步重新挂载为**可读写 rw**
::sysinit:/bin/mount -o remount,rw /
# 创建两个目录
# `/dev/pts`：伪终端（ssh、串口、adb shell 终端都依赖）
# `/dev/shm`：tmpfs 共享内存，内存文件系统
::sysinit:/bin/mkdir -p /dev/pts /dev/shm
# 读取 `/etc/fstab`，挂载 fstab 里所有标记`auto`的文件系统（你的`/oem`、`/userdata` ext4 分区就在这里挂载）
::sysinit:/bin/mount -a
# 创建锁文件目录，供服务脚本记录运行状态
::sysinit:/bin/mkdir -p /run/lock/subsys
# 开启所有 `/etc/fstab` 中配置的 swap 交换分区。
::sysinit:/sbin/swapon -a
# 创建软链接：标准输入输出错误的文件描述符符号链接
null::sysinit:/bin/ln -sf /proc/self/fd /dev/fd
null::sysinit:/bin/ln -sf /proc/self/fd/0 /dev/stdin
null::sysinit:/bin/ln -sf /proc/self/fd/1 /dev/stdout
null::sysinit:/bin/ln -sf /proc/self/fd/2 /dev/stderr
# 读取 `/etc/hostname` 设置主机名
::sysinit:/bin/hostname -F /etc/hostname
# now run any rc scripts
# 执行开机启动脚本 `rcS`
::sysinit:/etc/init.d/rcS

# Put a getty on the serial port
# `respawn`，一旦串口 shell 退出，getty 会自动重启，持续提供串口登录
#console::respawn:/sbin/getty -L console 0 vt100 # GENERIC_SERIAL

# Stuff to do for the 3-finger salute
# ctrl+alt+del 组合键触发重启
#::ctrlaltdel:/sbin/reboot

# Stuff to do before rebooting
# 关机 / 重启阶段执行，顺序从上到下
::shutdown:/etc/init.d/rcK
::shutdown:/sbin/swapoff -a
::shutdown:/bin/umount -a -r
```
### /etc/inittab内容概述
1. **格式**
    - <id>:<runlevels>:<action>:<process>
        - id: 一般是tty的名字, 为空, 则使用/dev/console; null, 代表不绑定tty
        - runlevels: 被 busybox init 忽略
        - action
            - sysinit: 系统初始化阶段, 开机最先执行, 只执行一次; 顺序从上往下串行执行
            - respawn: 进程退出后自动重新拉起（串口 getty 登录终端就是这个）
            - shutdown: 系统关机/重启的时候执行
            - once: 执行一次, 失败不重启
            - askfirst: 等待回车再启动hsell
        - process: 要运行的命令/脚本
2. **执行逻辑**
    - 第一步就是挂载内存临时文件系统: /proc, /tmp, /run, /var/log, /dev
    - 第二步将根文件系统挂载为可读写
    - 第三步开启交换分区
    - 第四步配置标准输入输出错误的文件描述符
    - 第五步执行启动脚本

# df -h: 文件系统大小和分区大小
1. **背景**
    - 分区表中配置了 userdata 分区大小为eMMC剩余存储空间
    - 启动后执行 df -h 发现 userdata 只有 3M
    - df指令显示的是分区中文件系统的大小, 不是分区的实际大小
2. **解决方法**
    - 接入 e2fsprogs 工具集合
        - resize2fs: 扩展或收缩文件系统
            - resize2fs /dev/mmcblk0p8
            - 通过这种方式可以扩展文件系统
        - e2fsck: 检查文件系统是否损坏
        - tune2fs: 修改文件系统的超级块信息
    - 在启动脚本中加入逻辑
        - 读取 /etc/fstab
        - 获取挂载点, 对挂载的分区进行 resize2fs

## 基于内存的文件系统
1. **df -h**
```c
Filesystem                Size      Used Available Use% Mounted on
/dev/root                24.5M     12.9M      9.4M  58% /
devtmpfs                  1.8G         0      1.8G   0% /dev
tmpfs                     1.8G         0      1.8G   0% /tmp
tmpfs                     1.8G      8.0K      1.8G   0% /run
tmpfs                     1.8G      8.0K      1.8G   0% /var/log
tmpfs                     1.8G         0      1.8G   0% /dev/shm
/dev/mmcblk0p7          120.6M     11.6M    104.7M  10% /oem
/dev/mmcblk0p8           50.2G    279.0K     49.5G   0% /userdata
```
2. **/dev, /tmp, /run, /var/log, /dev/shm**
    - **大小默认是内存的一半**
        - 1.8G是虚拟上限, 不是预分配
        - 不存不占用
    - /dev
        - devtmpfs
            - 内核维护, 自动创建设备节点
            - 驱动probe 时自动在 /dev 下创建设备文件
            - 不能随便卸载
        - 设备文件目录, 内核自动创建mmcblk0, ttyFIQ0等设备节点
        - 内核在启动早期自动挂载，由 devtmpfs 子系统维护
    - /tmp, run, /var/log, /dev/shm
        - tmpfs
            - 用户态管理，手动创建文件
            - 通用内存文件系统
            - 可以指定大小、用户、权限
        - init脚本挂载
3. **/dev/root**
    - 内核为根文件系统创建的虚拟别名, 实际指向 /dev/mmcblk0p6
    - 24.5M 是裁剪后 rootfs 镜像本身的 ext4 文件系统大小，不是分区大小

