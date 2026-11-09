
# make menuconfig
1. **Kconfig**: 是菜单. 文件名并不一定非要叫Kconfig. Config.in也可作为输入文件

## make menuconfig的完整执行流程
1. **解析Makefile, 定位配置工具**: 会去调用 scripts/kconfig/ 目录下的相关代码
```Makefile
menuconfig: $(BUILD_DIR)/buildroot-config/mconf outputmakefile
	@$(COMMON_CONFIG_ENV) $< $(CONFIG_CONFIG_IN)
```
2. **编译并运行"mconf"程序**
    - 系统会编译并运行一个名为 mconf 的宿主程序（Host Program）
    - 这个程序是基于 Ncurses 库开发的，专门负责绘制你在终端看到的那个蓝底色的文本图形界面
    - 作为一个解释器，去读取 Kconfig 文件来构建界面
3. **解析Kconfig树, 构建菜单**
    - mconf 程序会从根目录的 Kconfig 开始，根据 source 指令递归地加载所有子目录中的 Kconfig 文件
    - 最终构建出一个完整的、有层级关系的配置菜单树
    - Kconfig 文件的核心作用就是描述这个菜单的结构、选项类型（bool/tristate/string等）以及选项间的依赖（depends on）和选择（select）关系
4. **加载.config或默认值, 初始化界面**
    - 菜单构建好后，mconf 会尝试读取当前目录下的 .config 文件，用其中已保存的值来初始化各个选项的选中状态
    - 如果 .config 不存在，它就会使用 Kconfig 中定义的 default 值
5. **交互与保存**
    - 在界面上的每一次操作（选中/取消），mconf 都会实时校验 Kconfig 中定义的依赖关系
    - 当你选择 “Save” 退出时，最终的选择结果会被写回 .config 文件
6. **生成头文件, 供源码使用**
    - 生成一个C语言头文件: include/generated/autoconf.h
    - 文件中充满了#define CONFIG_XXX 1这样的给宏定义


