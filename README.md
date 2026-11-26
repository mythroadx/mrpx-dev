# Mythroad 开发 SDK

这是一个面向**新应用**的 Windows Mythroad 开发环境：编写 `start.mr`，打包为 MRP，并在 mrpx 模拟器中运行。SDK 包含开发指南、打包工具和示例，不包含虚拟机源码或研究资料。当前仍是实验性基础 SDK，不保证兼容所有历史设备或 MRP。

> mrpx 发布包中历史 Guest 二进制和字库的来源与再分发许可尚未完全确认。公开发布前必须逐项核实授权。运行器没有安全沙箱，不要运行不可信代码。

## 开始开发

需要 **Windows x64、PowerShell 7.3+ 和 Python 3.10+**，且 `pwsh` 和 `python` 在 PATH 中。SDK 的 `bin\mrpx-v0.0.1-windows-amd64` 内置来自 [mrpx v0.0.1 发布版](https://github.com/mythroadx/mrpx/releases/tag/v0.0.1)的 Unicorn 调试器及其许可证；运行无需联网或 C 编译器。

在仓库根目录打开 PowerShell 7：

```powershell
.\dev.ps1 run examples\snake
.\dev.ps1 run examples\sokoban
.\dev.ps1 run examples\dino
.\dev.ps1 run examples\calculator
.\dev.ps1 run examples\stopwatch
.\dev.ps1 new MyApp
.\dev.ps1 run apps\MyApp
```

`run` 每次先生成真实 MRP，然后以 Unicorn 加载该包。模拟器的方向键或 WASD 对应方向，Enter 是确认，Q/E 是左/右软键。示例的操作和项目描述文件说明见[开发指南](docs/SDK_GUIDE.md)。关闭模拟器窗口退出。VS Code 用户也可以运行任务 **Mythroad: run example**。

```powershell
.\dev.ps1 pack apps\MyApp
.\dev.ps1 test
```

`pack` 输出路径会显示在终端；每次生成独立目录，不覆盖已有包。SDK 使用已发布的 Unicorn 模拟器，不再提供原生源码 VM 选项。

## 文档

- [开发指南](docs/SDK_GUIDE.md)：项目结构、语言、绘图、事件、定时器及运行限制。
- 示例：[推箱子](examples/sokoban/start.mr)、[贪吃蛇](examples/snake/start.mr)、[小恐龙](examples/dino/start.mr)、[计算器](examples/calculator/start.mr)、[秒表](examples/stopwatch/start.mr)。
- [mrpx 研究资料](https://github.com/mythroadx/mrpx/tree/main/docs/research)：MRP 格式、历史 VM 和 EXT。

模拟器由 [mrpx](https://github.com/mythroadx/mrpx) 发布；mrpx 基于 [VMRP 原项目](https://github.com/vmrp/vmrp)，原项目说明记载作者为曾明。模拟器发布包中的许可证随 SDK 保留。
