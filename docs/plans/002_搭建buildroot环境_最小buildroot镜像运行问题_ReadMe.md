
个报错是 Buildroot 的依赖一致性检查：

util-linux is in the dependency chain of
e2fsprogs that has added it to
its _DEPENDENCIES variable without
selecting it or depending on it from
Config.in

含义是：

- package/e2fsprogs/e2fsprogs.mk 里写了：

E2FSPROGS_DEPENDENCIES = host-pkgconf
util-linux

也就是 target 版 e2fsprogs 依赖 target
版 util-linux。
- 但你的 package/Config.in 只 source 了
package/e2fsprogs/Config.in，没有 source
package/util-linux/Config.in。
- package/e2fsprogs/Config.in 里的：

kconfig
select BR2_PACKAGE_UTIL_LINUX
select BR2_PACKAGE_UTIL_LINUX_LIBBLKID
select BR2_PACKAGE_UTIL_LINUX_LIBUUID

在 BR2_PACKAGE_UTIL_LINUX
等符号没有定义时是无效的，所以 target
util-linux 没有被启用。
- Buildroot
发现这个依赖链不完整，直接报错停止。

修复方法

方案一：保留 target e2fsprogs，补上
util-linux 菜单

在 buildroot/package/Config.in 里增加：

kconfig
source "package/util-linux/Config.in"

你当前的 Config.in 可以改成：

kconfig
menu "Filesystem and flash utilities"
	source
"package/e2fsprogs/Config.in"
	# target e2fsprogs depends on
util-linux (libblkid/libuuid)
	source
"package/util-linux/Config.in"
endmenu

Windows 工程里我已经加上了这一行。Linux
构建机上同步或手动添加后执行：

cd /home/ybf/RK3568_AI_Camera/RK3568_AI_Ca
mera

grep -n 'package/util-linux/Config.in'
buildroot/package/Config.in

./build.sh rootfs

添加后，BR2_PACKAGE_E2FSPROGS=y 会通过
select 自动打开：

kconfig
BR2_PACKAGE_UTIL_LINUX=y
BR2_PACKAGE_UTIL_LINUX_LIBBLKID=y
BR2_PACKAGE_UTIL_LINUX_LIBUUID=y

依赖检查就会通过。

可以验证生成的 .config：

grep -E
'BR2_PACKAGE_(E2FSPROGS|UTIL_LINUX)'
output/buildroot/.config

预期包含：

BR2_PACKAGE_E2FSPROGS=y
BR2_PACKAGE_UTIL_LINUX=y
BR2_PACKAGE_UTIL_LINUX_LIBBLKID=y
BR2_PACKAGE_UTIL_LINUX_LIBUUID=y

方案二：不需要 target e2fsprogs，直接去掉

如果你只是需要 Buildroot 在宿主机上生成
rootfs.ext2，那么 target 版 e2fsprogs
其实不是必需的：

- BR2_TARGET_ROOTFS_EXT2=y 会自动 select
宿主机版 host-e2fsprogs；
- host-e2fsprogs 在 package/Config.in.host
里，和 target e2fsprogs 是两回事。

这种情况下可以：

1. 从 defconfig 删除：

kconfig
BR2_PACKAGE_E2FSPROGS=y
2. 从 package/Config.in 删除：

kconfig
source "package/e2fsprogs/Config.in"

这样 target rootfs 不再包含
e2fsck、resize2fs 等工具，rootfs
会更小；但宿主机生成 ext4 镜像不受影响。

如果你后续要在板端用 resize2fs 扩展
userdata 分区，那就保留 target
e2fsprogs，采用方案一。

不要关闭依赖检查

不要用：

BR_FORCE_CHECK_DEPENDENCIES=NO

来绕过。这只是隐藏错误；真实构建时 target
e2fsprogs 仍然需要 util-linux 的
libblkid、libuuid 和 staging
库，最后还是会失败或产生不完整结果。

补充
source "package/e2fsprogs/Config.in"

这样 target rootfs 不再包含 e2fsck、resize2fs 等工具，rootfs 会更小；但宿主机生成 ext4 镜像不受影响。

kconfig
source "package/e2fsprogs/Config.in"

这样 target rootfs 不再包含 e2fsck、resize2fs 等工具，rootfs 会更小；但宿主机生成 ext4 镜像不受影响。

如果你后续要在板端用 resize2fs 扩展 userdata 分区，那就保留 target e2fsprogs，采用方案一。

不要关闭依赖检查

不要用：

BR_FORCE_CHECK_DEPENDENCIES=NO

来绕过。这只是隐藏错误；真实构建时 target e2fsprogs 仍然需要 util-linux 的 libblkid、libuuid 和 staging 库，最后还是会失败或产生不完整结果。

补充

target util-linux 需要：

- host-autoconf、host-automake、host-libtool（UTIL_LINUX_AUTORECONF=YES）
- host-pkgconf
- e2fsprogs 需要的 libblkid、libuuid

你当前 package/ 下这些目录已经存在，补上 Config.in 的 source 后可以继续构建













最终 /etc/inittab 中类似：

::respawn:-/bin/sh

含义：

- ::：使用 /dev/console
- -/bin/sh：以 login shell 方式直接启动 root shell
- 不经过 getty/login
- 没有登录提示、没有密码
- shell 的工作目录是 /
- 因为 BR2_PACKAGE_ROCKCHIP=y 时，Buildroot 的默认选择是：

kconfig
BR2_TARGET_SERIAL_SHELL_SH=y

个人裁剪板

最终 /etc/inittab 中类似：

console::respawn:/sbin/getty -L console 0 vt100

含义：

- 先启动 getty
- getty 打印 /etc/issue，所以看到 Welcome to RK3568 AI Camera
- 然后提示 rk3568-ai-camera login:
- 输入 root 后由 login 要求密码
- 登录成功后打印 login[213]: root login on 'console'
- shell 登录后进入 /root，所以提示 ~ #

对应 defconfig：

kconfig
BR2_TARGET_SERIAL_SHELL_GETTY=y
BR2_TARGET_GENERIC_GETTY=y
BR2_TARGET_GENERIC_GETTY_PORT="console"
BR2_TARGET_GENERIC_ROOT_PASSWD="rockchip"

BR2_TARGET_SERIAL_SHELL_GETTY 会 select BR2_TARGET_GENERIC_GETTY，于是 Buildroot 生成 getty 行。

2. 代码在哪里

选择项在：

buildroot/system/Config.in

kconfig
choice
	prompt "Run a shell on serial console after boot"
	default BR2_TARGET_SERIAL_SHELL_SH if BR2_PACKAGE_ROCKCHIP

config BR2_TARGET_SERIAL_SHELL_GETTY
	bool "/sbin/getty (login prompt)"
	select BR2_TARGET_GENERIC_GETTY

config BR2_TARGET_SERIAL_SHELL_SH
	bool "/bin/sh"

config BR2_TARGET_SERIAL_SHELL_LOGIN
	bool "/bin/login"

config BR2_TARGET_SERIAL_SHELL_NONE
	bool "none"
endchoice

具体生成 inittab 行的逻辑在：

buildroot/package/busybox/busybox.mk

ifeq ($(BR2_TARGET_SERIAL_SHELL_GETTY),y)
BUSYBOX_SERIAL_SHELL = "$(SYSTEM_GETTY_PORT)::respawn:/sbin/getty -L ..."
else
ifeq ($(BR2_TARGET_SERIAL_SHELL_SH),y)
BUSYBOX_SERIAL_SHELL = "::respawn:-/bin/sh"
else ifeq ($(BR2_TARGET_SERIAL_SHELL_LOGIN),y)
BUSYBOX_SERIAL_SHELL = "::respawn:-/bin/login"
endif
endif

然后 BUSYBOX_SET_GETTY 会把 package/busybox/inittab 中的：

# GENERIC_SERIAL

替换成上面的内容。

3. 为什么提示符一个是 root@ATK-DLRK3568:/#，一个是 ~ #

除了 shell 启动方式，PS1 也不一样。

厂商板

厂商 rootfs 中有类似：

/etc/profile.d/extra.sh

export PS1='\[\e[1;31m\]\u\[\e[m\]@\[\e[1;34m\]\h:\[\e[m\]\w\$ '

所以提示符是：

root@ATK-DLRK3568:/#

- \u = root
- \h = 主机名 ATK-DLRK3568
- \w = 当前目录 /
- \$ = root 时为 #

个人裁剪板

只有 Buildroot 默认的 /etc/profile：

if [ "$PS1" ]; then
if [ "$BASH" ]; then
	...
else
	if [ "`id -u`" -eq 0 ]; then
	PS1='# '
	else
	PS1='$ '
	fi
fi
fi

登录 shell 启动时 PS1 可能还没设置，这个 if 不成立，于是 BusyBox ash 使用默认提示符：

\w \$

所以显示：

~ #

另外 hostname 也不同：

- 厂商：ATK-DLRK3568
- 个人：rk3568-ai-camera

4. 对比总结

┌────────────────┬──────────────────────────────────┬─────────────────────────────────────────────────┐
│      项目      │              厂商板              │                   个人裁剪板                    │
├────────────────┼──────────────────────────────────┼─────────────────────────────────────────────────┤
│ inittab        │ ::respawn:-/bin/sh               │ console::respawn:/sbin/getty -L console 0 vt100 │
├────────────────┼──────────────────────────────────┼─────────────────────────────────────────────────┤
│ Buildroot 选项 │ BR2_TARGET_SERIAL_SHELL_SH=y     │ BR2_TARGET_SERIAL_SHELL_GETTY=y                 │
├────────────────┼──────────────────────────────────┼─────────────────────────────────────────────────┤
│ 登录方式       │ 直接 root shell                  │ getty + login                                   │
├────────────────┼──────────────────────────────────┼─────────────────────────────────────────────────┤
│ 登录提示       │ 无                               │ rk3568-ai-camera login:                         │
├────────────────┼──────────────────────────────────┼─────────────────────────────────────────────────┤
│ 密码           │ 无                               │ rockchip                                        │
├────────────────┼──────────────────────────────────┼─────────────────────────────────────────────────┤
│ /etc/issue     │ 不显示                           │ Welcome to RK3568 AI Camera                     │
├────────────────┼──────────────────────────────────┼─────────────────────────────────────────────────┤
│ login 日志     │ 无                               │ login[213]: root login on 'console'             │
├────────────────┼──────────────────────────────────┼─────────────────────────────────────────────────┤
│ shell 工作目录 │ /                                │ /root                                           │
├────────────────┼──────────────────────────────────┼─────────────────────────────────────────────────┤
│ PS1            │ /etc/profile.d/extra.sh 中自定义 │ 默认 \w \$                                      │
├────────────────┼──────────────────────────────────┼─────────────────────────────────────────────────┤
│ hostname       │ ATK-DLRK3568                     │ rk3568-ai-camera                                │
└────────────────┴──────────────────────────────────┴─────────────────────────────────────────────────┘

5. 如果想让个人板变成厂商板的效果

方式一：直接 root shell（最接近厂商）

修改 defconfig：

kconfig
# 删除或注释
# BR2_TARGET_SERIAL_SHELL_GETTY=y
# BR2_TARGET_GENERIC_GETTY=y
# BR2_TARGET_GENERIC_GETTY_PORT="console"
# BR2_TARGET_GENERIC_GETTY_BAUDRATE_KEEP=y
# BR2_TARGET_GENERIC_GETTY_TERM="vt100"

# 改为
BR2_TARGET_SERIAL_SHELL_SH=y

重新构建后，inittab 会变成：

::respawn:-/bin/sh

效果：

- 没有 login 提示
- 没有密码
- 直接进入 root shell
- 工作目录 /

如果要完全匹配厂商提示符，再加：

br2-external/board/rk3568_ai_camera/rootfs-overlay/etc/profile.d/extra.sh

export PS1='\u@\h:\w\$ '

以及 defconfig：

kconfig
BR2_TARGET_GENERIC_HOSTNAME="ATK-DLRK3568"

方式二：保留 getty，只改提示符

保留：

kconfig
BR2_TARGET_SERIAL_SHELL_GETTY=y
BR2_TARGET_GENERIC_GETTY=y

增加 /etc/profile.d/extra.sh 设置 PS1，并修改 hostname。这样仍然有登录提示和密码，只是登录后的提示符变成：

root@ATK-DLRK3568:/#

方式三：保留 getty，但不要密码

kconfig
BR2_TARGET_GENERIC_ROOT_PASSWD=""

这样仍然有：

rk3568-ai-camera login:

但 root 直接回车即可登录。

6. 安全建议


rk3568-ai-camera login:

但 root 直接回车即可登录。

6. 安全建议

- BR2_TARGET_SERIAL_SHELL_SH=y 相当于串口直接 root 无密码登录，只适合开发板调试。
- 量产或联网设备建议保留 getty + root 密码，或者关闭串口 shell、使用 SSH。
- 厂商板之所以直接 root，是因为它是开发板默认配置，不代表安全配置。

如果你希望，我可以直接把 defconfig 改成 BR2_TARGET_SERIAL_SHELL_SH=y 并加上 extra.sh，让个人板行为和厂商板一致



