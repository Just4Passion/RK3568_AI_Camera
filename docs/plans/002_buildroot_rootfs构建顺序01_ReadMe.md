# ./build.sh rootfs 的构建顺序
 
先明确调用链：
 
./build.sh rootfs
└─ scripts/mk-rootfs.sh
 ├─ make -C buildroot O=output/buildroot BR2_EXTERNAL=br2-external rk3568_ai_camera_defconfig
 └─ make -C buildroot O=output/buildroot BR2_EXTERNAL=br2-external -j$JOBS
	└─ 默认目标 world

你的 defconfig 没有 BR2_LINUX_KERNEL=y，也没有 BR2_TARGET_UBOOT=y，所以：

- 不构建 Linux 内核镜像
- 不构建 U-Boot
- 唯一和 linux 有关的是 linux-headers（工具链用的内核头文件）
- kernel/boot.img、u-boot/uboot.img 是预编译资源，只在后面 ./build.sh firmware 时被拷贝使用

---

# 1. 顶层大模块顺序

Buildroot 顶层依赖定义在 buildroot/Makefile：

world: target-post-image                              # Makefile:624
target-post-image: $(TARGETS_ROOTFS) target-finalize staging-finalize   # Makefile:860
$(TARGETS_ROOTFS): target-finalize                    # Makefile:751
target-finalize: $(PACKAGES) $(TARGET_DIR) host-finalize   # Makefile:769

本配置的 TARGETS_ROOTFS = rootfs-ext2，因此整体是：

world
└── target-post-image
  ├── rootfs-ext2
  │   ├── rootfs-common
  │   │   ├── host-fakeroot
  │   │   ├── host-makedevs
  │   │   ├── host-mkpasswd
  │   │   └── target-finalize
  │   └── host-e2fsprogs
  ├── target-finalize
  │   ├── $(PACKAGES)          # 所有已启用包
  │   ├── target 目录
  │   └── host-finalize
  └── staging-finalize

可以概括为 5 个大阶段：

┌──────┬───────────────────────────────────────────────────────────────────────────────────────┐
│ 阶段 │                                         内容                                          │
├──────┼───────────────────────────────────────────────────────────────────────────────────────┤
│ 1    │ 全局 host 前置：host-skeleton、host-ccache、按需的 host-tar/xz/lzip/fakedate          │
├──────┼───────────────────────────────────────────────────────────────────────────────────────┤
│ 2    │ 内部工具链：host-binutils → host-gcc-initial → linux-headers → glibc → host-gcc-final │
├──────┼───────────────────────────────────────────────────────────────────────────────────────┤
│ 3    │ 与工具链并行的 host 工具：host-util-linux、host-e2fsprogs、host-mkpasswd 等           │
├──────┼───────────────────────────────────────────────────────────────────────────────────────┤
│ 4    │ 目标包：skeleton 链、busybox、initscripts                                             │
├──────┼───────────────────────────────────────────────────────────────────────────────────────┤
│ 5    │ 生成 rootfs：target-finalize → rootfs-common → rootfs-ext2 → target-post-image        │
└──────┴───────────────────────────────────────────────────────────────────────────────────────┘

▎ make -j$JOBS 下，第 2 阶段和第 3 阶段是并行的。上面是依赖偏序，不是实际启动时间顺序。实际日志里会看到 host 工具和工具链穿插进行。

---

# 2. 工具链内部子顺序（精确到包）

依赖定义主要在：

- package/gcc/gcc.mk
- package/gcc/gcc-initial/gcc-initial.mk
- package/gcc/gcc-final/gcc-final.mk
- package/glibc/glibc.mk
- package/linux-headers/linux-headers.mk
- toolchain/toolchain-buildroot/toolchain-buildroot.mk
- toolchain/toolchain/toolchain.mk

顺序：

host-m4
└── host-gmp
	  ├── host-mpfr
	  └── host-mpc          (依赖 host-gmp + host-mpfr)
			│
host-binutils ┘
	  │
	  └── host-gcc-initial   (依赖 host-binutils + host-gmp + host-mpc + host-mpfr)
				  │
host-bison ────────┤          (host-bison 依赖 host-m4)
host-gawk ─────────┤
linux-headers ─────┤
				  ▼
				glibc        (依赖 host-gcc-initial + linux-headers + host-bison + host-gawk)
				  │
				  ▼
			host-gcc-final   (依赖 host-binutils + host-gmp + host-mpc + host-mpfr + glibc)
				  │
				  ▼
		  toolchain-buildroot (依赖 host-gcc-final)
				  │
				  ▼
			  toolchain

关键点：

1. host-gcc-initial 是临时交叉编译器，只编译 C、不带 glibc 头文件。
2. linux-headers 目标包设置了 LINUX_HEADERS_ADD_TOOLCHAIN_DEPENDENCY = NO，所以它不等 toolchain。
3. glibc 依赖 host-gcc-initial 和 linux-headers。
4. host-gcc-final 依赖 glibc，它产出最终的交叉编译器、libgcc 等。
5. toolchain 是一个虚拟包，真正触发的是 toolchain-buildroot → host-gcc-final。
6. host-isl 只有在 BR2_GCC_ENABLE_GRAPHITE=y 时才加入；当前 defconfig 没开。
7. host-flex/host-bison 只有在 binutils 从 git 构建（BINUTILS_FROM_GIT=y）时才需要；默认 binutils 2.40 是 release tarball，不需要 host-flex。

---

# 3. Host 工具链/rootfs 工具子顺序

这部分和工具链并行，不依赖目标交叉编译器。依赖定义在各包自己的 .mk：

host-pkgconf
├── host-util-linux
│     ├── host-libtool   (host-m4)
│     ├── host-autoconf  (host-m4 + host-libtool)
│     ├── host-automake  (host-autoconf)
│     └── host-zlib → host-libzlib   (当前构建中 host-util-linux 需要)
│           │
│           ▼
│     host-e2fsprogs    (依赖 host-pkgconf + host-util-linux)
│
├── host-mkpasswd       (无额外依赖)
├── host-fakeroot
└── host-makedevs

对应关系：

┌─────────────────┬─────────────────────────────────────────────────────────────────────────────────────────────┬──────────────────────────────────┐
│       包        │                                            依赖                                             │             定义位置             │
├─────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────┼──────────────────────────────────┤
│ host-util-linux │ host-pkgconf、host-autoconf/automake/libtool（UTIL_LINUX_AUTORECONF=YES）、条件性 host-zlib │ package/util-linux/util-linux.mk │
├─────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────┼──────────────────────────────────┤
│ host-e2fsprogs  │ host-pkgconf host-util-linux                                                                │ package/e2fsprogs/e2fsprogs.mk   │
├─────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────┼──────────────────────────────────┤
│ host-mkpasswd   │ 无                                                                                          │ package/mkpasswd/mkpasswd.mk     │
├─────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────┼──────────────────────────────────┤
│ host-libzlib    │ 无                                                                                          │ package/libzlib/libzlib.mk       │
├─────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────┼──────────────────────────────────┤
│ host-autoconf   │ host-m4 host-libtool                                                                        │ package/autoconf/autoconf.mk     │
├─────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────┼──────────────────────────────────┤
│ host-automake   │ host-autoconf                                                                               │ package/automake/automake.mk     │
├─────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────┼──────────────────────────────────┤
│ host-libtool    │ host-m4                                                                                     │ package/libtool/libtool.mk       │
└─────────────────┴─────────────────────────────────────────────────────────────────────────────────────────────┴──────────────────────────────────┘

pkg-autotools.mk 中：

ifeq ($($(2)_AUTORECONF),YES)
$(2)_DEPENDENCIES += host-automake host-autoconf host-libtool
endif

所以 util-linux 会额外拉入这三个 host 包。

---


# 4. 目标包内部子顺序

依赖定义：

- package/skeleton/skeleton.mk
- package/skeleton-init-common/skeleton-init-common.mk
- package/skeleton-init-sysv/skeleton-init-sysv.mk
- package/initscripts/initscripts.mk
- package/busybox/busybox.mk
- system/Config.in

顺序：

skeleton-init-common
	  │
	  ▼
skeleton-init-sysv      (SKELETON_INIT_SYSV_DEPENDENCIES = skeleton-init-common)
	  │
	  ▼
skeleton (virtual)      (provider = skeleton-init-sysv)
	  │
	  ├── busybox     (依赖 skeleton + toolchain + host-pkgconf + host-ccache)
	  └── initscripts (依赖 skeleton + toolchain + host-ccache + host-skeleton)

关键点：

- skeleton-init-common、skeleton-init-sysv 都设置了：
ADD_TOOLCHAIN_DEPENDENCY = NO
ADD_SKELETON_DEPENDENCY = NO
所以它们可以在工具链完成前构建。
- busybox 和 initscripts 是普通目标包，pkg-generic.mk 会自动给它们加 skeleton 和 toolchain 依赖，因此它们必须等 host-gcc-final 完成。
- busybox 还会依赖 host-pkgconf 和 host-ccache。
- glibc 虽然是目标包，但它属于工具链阶段，不是 busybox 之后。

---

# 5. rootfs 镜像生成顺序

依赖定义：

- fs/common.mk
- fs/ext2/ext2.mk
- Makefile 的 target-finalize / target-post-image

顺序：

target-finalize
├── 等待 $(PACKAGES) 全部完成
├── 生成 target 目录
├── host-finalize
├── 应用 BR2_ROOTFS_OVERLAY
├── 执行 BR2_ROOTFS_POST_BUILD_SCRIPT
└── strip / 清理等

rootfs-common
├── host-fakeroot
├── host-makedevs
├── host-mkpasswd
├── 等待 target-finalize
└── 生成 users/devices tables

rootfs-ext2
├── 等待 rootfs-common
├── host-e2fsprogs
├── fakeroot 脚本
├── mkfs.ext4
├── resize2fs -M
├── e2fsck -fy
└── 输出 images/rootfs.ext2 + images/rootfs.ext4（符号链接）

target-post-image
├── 等待 rootfs-ext2、target-finalize、staging-finalize
└── 执行 BR2_ROOTFS_POST_IMAGE_SCRIPT

fs/ext2/ext2.mk 中：

ROOTFS_EXT2_DEPENDENCIES = host-e2fsprogs

fs/common.mk 中：

ROOTFS_COMMON_DEPENDENCIES = \
  host-fakeroot host-makedevs \
  $(BR2_TAR_HOST_DEPENDENCY) \
  $(if $(PACKAGES_USERS)$(ROOTFS_USERS_TABLES),host-mkpasswd)

rootfs-common: $(ROOTFS_COMMON_DEPENDENCIES) target-finalize

---

# 6. 依赖定义在哪里

┌──────────────────────────────────────────────────┬──────────────────────────────────────────────────────────────────────────────────┐
│                     依赖类型                     │                                       文件                                       │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ 顶层 world / target-post-image / target-finalize │ buildroot/Makefile:624,751,769,860                                               │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ 自动加 skeleton、toolchain                       │ buildroot/package/pkg-generic.mk:803-812                                         │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ 所有包自动加 host-skeleton                       │ buildroot/package/pkg-generic.mk:817                                             │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ BR2_CCACHE 自动加 host-ccache                    │ buildroot/package/pkg-generic.mk:836-839                                         │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ 自动加 host-tar/xz/lzip（按宿主机工具）          │ buildroot/package/pkg-generic.mk:820-834                                         │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ 自动加 host-fakedate（BR2_REPRODUCIBLE）         │ buildroot/package/pkg-generic.mk:842-845                                         │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ 包注册进 PACKAGES                                │ buildroot/package/pkg-generic.mk:1277                                            │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ _FINAL_DEPENDENCIES / 递归依赖                   │ buildroot/package/pkg-generic.mk:849-869                                         │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ 工具链触发入口                                   │ buildroot/toolchain/toolchain/toolchain.mk:8、toolchain-buildroot.mk:13          │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ gcc 公共依赖                                     │ buildroot/package/gcc/gcc.mk:63-70                                               │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ gcc-initial 依赖                                 │ buildroot/package/gcc/gcc-initial/gcc-initial.mk:17                              │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ gcc-final 依赖                                   │ buildroot/package/gcc/gcc-final/gcc-final.mk:11-13                               │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ glibc 依赖                                       │ buildroot/package/glibc/glibc.mk:32                                              │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ linux-headers 不依赖 toolchain                   │ buildroot/package/linux-headers/linux-headers.mk:139                             │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ skeleton 链                                      │ buildroot/package/skeleton/skeleton.mk、skeleton-init-sysv/skeleton-init-sysv.mk │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ busybox 依赖                                     │ buildroot/package/busybox/busybox.mk:25,80                                       │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ util-linux host 依赖 / AUTORECONF                │ buildroot/package/util-linux/util-linux.mk:35,48,251                             │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ e2fsprogs host 依赖                              │ buildroot/package/e2fsprogs/e2fsprogs.mk:23-24                                   │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ AUTORECONF 自动加 host 工具                      │ buildroot/package/pkg-autotools.mk:257                                           │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ rootfs-common 依赖                               │ buildroot/fs/common.mk:41-45,75                                                  │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ rootfs-ext2 依赖                                 │ buildroot/fs/ext2/ext2.mk:36                                                     │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ 系统初始化选择包                                 │ buildroot/system/Config.in:91-95                                                 │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ 虚拟包 provider 解析                             │ buildroot/package/pkg-virtual.mk                                                 │
├──────────────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────┤
│ 宿主机工具检测变量                               │ buildroot/support/dependencies/                                                  │
└──────────────────────────────────────────────────┴──────────────────────────────────────────────────────────────────────────────────┘

---

# 7. 如何查看你机器上的真实顺序

在构建目录执行：

cd /home/ybf/RK3568_AI_Camera/RK3568_AI_Camera

# 1. 当前配置实际启用的包
make -C buildroot O="$PWD/output/buildroot" show-targets

# 2. 按依赖关系打印构建顺序（会递归展开所有依赖）
make -C buildroot O="$PWD/output/buildroot" show-build-order

# 3. 查看某个包的直接依赖
make -C buildroot O="$PWD/output/buildroot" busybox-show-depends
make -C buildroot O="$PWD/output/buildroot" host-gcc-final-show-depends
make -C buildroot O="$PWD/output/buildroot" host-util-linux-show-depends

# 4. 生成依赖图（需要 graphviz）
make -C buildroot O="$PWD/output/buildroot" graph-depends

# 5. 查看实际构建耗时顺序
cat output/buildroot/build/build-time.log

# 2. 按依赖关系打印构建顺序（会递归展开所有依赖）
make -C buildroot O="$PWD/output/buildroot" show-build-order

# 3. 查看某个包的直接依赖
make -C buildroot O="$PWD/output/buildroot" busybox-show-depends
make -C buildroot O="$PWD/output/buildroot" host-gcc-final-show-depends
make -C buildroot O="$PWD/output/buildroot" host-util-linux-show-depends

# 4. 生成依赖图（需要 graphviz）
make -C buildroot O="$PWD/output/buildroot" graph-depends

# 5. 查看实际构建耗时顺序
cat output/buildroot/build/build-time.log

show-build-order 的输出就是当前配置下最准确的包级拓扑顺序。

---

# 8. 当前树的两个注意点

1. package/fakeroot 和 package/makedevs 目前缺失

 到 rootfs 阶段，rootfs-common 会依赖这两个 host 包，届时会出现 No rule to make target 'host-fakeroot' 或 host-makedevs。需要从参考 SDK 补