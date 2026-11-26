# Mythroad 新应用开发

## 项目和运行

按根目录 README 安装前置工具。在仓库根目录执行：

```powershell
.\dev.ps1 new MyApp
.\dev.ps1 run apps\MyApp
```

`run` 和 `test` 使用 SDK 内 `bin\mrpx-v0.0.1-windows-amd64` 的调试器，来自 [mrpx v0.0.1](https://github.com/mythroadx/mrpx/releases/tag/v0.0.1) Windows 发布版；无需联网。目录包含运行所需的程序、动态库、Guest、字库及发布包许可证；缺少文件时请恢复完整 SDK。SDK 不编译或包含虚拟机源码，也不需要 C 编译器。

编辑 `apps\MyApp\start.mr` 后再次执行 `run`。`new` 不覆盖现有项目，并创建 `start.mr` 和 `project.mpr`；源码和描述文件使用 UTF-8 无 BOM 保存。入口必须精确命名 `start.mr`；项目根目录不能使用打包工具保留的文件名 `mrp-manifest.json`。

### MPR 工程描述

`project.mpr` 使用历史工程文件的 INI 风格；当前 SDK 只支持以下子集，并不兼容历史 C 工程的编译配置：

```ini
[information]
projectname=MyApp
filename=app.mrp
appname=Mythroad App
appid=0
version=1
vendor=mrpx-dev
description=Mythroad application

[files]
file00=start.mr
```

`filename`、`appname`、`appid`、`version`、`vendor` 和 `description` 写入 MRP 头部；`projectname` 是工程名称。文件名、显示名、厂商、描述分别最多为 11、23、39、63 个 GBK 字节，ID 和版本是无符号 32 位十进制整数。示例 ID 仅供演示，新项目的默认 ID 为 0，发布前需自行确认和修改。

`[files]` 中使用 `file00`、`file01` 等列出要打包的项目内相对路径，必须包含 `start.mr`；增加资源时要在这里列出。描述文件本身不打入包。不存在 `project.mpr` 的旧项目仍会把项目目录中的所有文件原样打包。资源路径采用 GBK 编码，不要将私密文件或不需要的文件放入项目目录。

`pack` 和 `run` 每次在 `build\apps\app-<随机标识>\mythroad\app.mrp` 创建新包，终端输出完整路径。实际输出文件名固定为 `app.mrp`，与描述文件中的 MRP **头部文件名**相互独立。Unicorn 的运行目录也隔离在该目录：本次运行数据保留在那里，但**下次运行不会自动沿用**。需要长期保留的数据请自行备份；当前 SDK 没有稳定的存档管理，也不保证其他设备或历史菜单可识别。

## 示例

| 项目 | 操作 |
|---|---|
| `examples\sokoban` | 方向键移动和推箱子；完成一关后按 Enter 或左软键进入下一关；右软键重开当前关 |
| `examples\snake` | Enter 或左软键开始/暂停，方向键移动，右软键重开 |
| `examples\dino` | Enter 或上方向键开始和跳跃，左软键暂停/继续，右软键重开 |
| `examples\calculator` | 方向键选择按钮，Enter 或左软键按下，右软键清零 |
| `examples\stopwatch` | Enter 或左软键开始/暂停，右软键清零 |

在 Unicorn 中也可用 WASD 代替方向键，Q/E 对应左/右软键。每个示例均有自己的 `project.mpr`，例如 [推箱子工程描述](../examples/sokoban/project.mpr)。

计算器支持整数四则运算，按输入顺序计算，除法向零取整；结果范围为 -999999 至 999999，除零和超出范围会显示错误。秒表使用运行器提供的毫秒计时，显示百分之一秒，最多计至 99:59.99；定时器只负责刷新界面，实际精度受运行器和设备影响。

## 语言和入口

Mythroad 脚本基于 Lua 5.0，但不是标准 Lua。使用 `def ... end` 定义函数，`elif`、`!=`、`&&`、`||`、`!` 表示条件与逻辑运算，`//` 是单行注释。不要假定标准 Lua 语法、浮点数或全部标准库可用。完整例子见 [模板](../templates/app/start.mr)和[贪吃蛇](../examples/snake/start.mr)。

脚本入口从上到下执行，应用通过定义全局 `dealevent(code, key, extra)` 处理输入。常用按键按下的 `code` 为 0，释放为 1；方向键上、下、左、右分别是 12、13、14、15，左、右软键是 17、18。不同运行器的物理按键映射有所不同，使用前请测试。

## 基础绘图与定时器

以下是当前模拟器的示例已覆盖的接口，不是历史 API 的完整列表。画布按当前模拟器的 240×320 使用，颜色分量为 0–255：

| 接口 | 作用 |
|---|---|
| `_clearScr(r,g,b)` | 清屏 |
| `_drawText(text,x,y,r,g,b)` | 绘制文本 |
| `_drawRect(x,y,w,h,r,g,b)` | 绘制实心矩形 |
| `_drawLine(x1,y1,x2,y2,r,g,b)` | 绘制直线 |
| `_drawPoint(x,y,r,g,b)` | 绘制点 |
| `_dispUp(x,y,w,h)` | 更新屏幕 |
| `_timerStart(0,ms,"tick")` | 启动一次性定时器，到期调用名为 `tick` 的全局函数 |
| `_timerStop(0)`、`sys.getUptime()` | 停止定时器、读取设备运行时间（毫秒） |
| `_str(value)`、`print(...)` | 转换字符串、输出调试日志 |
| `_exit()` | 退出应用 |

周期任务在回调末尾再次调用 `_timerStart`。中文显示需要逐目标验证，字库和文本编码并非所有环境一致。历史 C SDK 的 `mrc_*` 函数不能直接当作这些脚本 API。

## 验证和限制

`.\dev.ps1 test` 使用已发布模拟器测试示例和 SDK 工作流。自动化无界面截图示例：

```powershell
.\dev.ps1 run examples\snake -Headless -Screenshot build\snake.bmp
```

截图文件不能已存在。模拟器使用发布包中的 `cfunction.ext` 和字库，但不代表所有平台 API 和历史 EXT 已兼容。它不是沙箱；历史素材的再分发许可尚需核实。

更深入的格式、方言、事件研究见 [mrpx 研究资料](https://github.com/mythroadx/mrpx/tree/main/docs/research)；其中标注的历史测试环境与当前 SDK 不完全相同。
