# MacPulse LAN

[English](README.md) · 简体中文

Mac 的菜单栏资源监控器。打开后先看本机；在同一个有线、Wi-Fi 或雷雳局域网中，每台 Mac 的主人可以单独授权其他设备查看本机。菜单栏可以直接显示整机估算功率、CPU/GPU 温度和风扇转速。点一下图标可查看趋势、内存压力和高占用进程，也可把面板固定在桌面。

## 构建与运行

需要 macOS 14 或更高版本，以及 Xcode Command Line Tools。构建脚本同时生成 Apple 芯片和 Intel 代码。基础 CPU、内存、存储和热状态由 macOS 提供。

Apple 芯片上，功率、温度、风扇等附加读数使用 macmon。如果已安装 Homebrew，可以先运行 `brew install macmon`；也可以在构建时设置 `MACMON_BIN`，指向自己的 arm64 macmon 可执行文件。构建脚本会把它复制进应用，实际指标取决于机型和传感器。项目集成使用过 macmon 0.12.2。[macmon 上游项目](https://github.com/vladkens/macmon)

```bash
git clone https://github.com/leiMizzou/MacPulse-LAN.git
cd MacPulse-LAN
bash build.sh
open "build/M5 资源浮窗.app"
```

要长期使用，可退出应用，把生成的 `M5 资源浮窗.app` 拖进个人「应用程序」文件夹，再从那里打开。右键菜单栏图标可以开关登录时启动、菜单栏读数和浮窗外观。默认按本地时间切换浅色和深色。

## 界面语言

默认跟随 macOS 的首选应用语言，支持简体中文和 English，其他语言回退到 English。右键菜单栏图标，选择「语言 → 简体中文 / English / 跟随系统」可即时切换。面板、菜单、状态、告警和日期格式随选择更新。

## 在另一台 Mac 上查看

1. 在两台 Mac 上打开应用。系统询问本地网络权限时点「允许」。
2. 在提供数据的 Mac 上右键菜单栏图标，打开「允许哪些 Mac 查看本机」。对照另一台 Mac 菜单中显示的本机指纹，勾选对应设备。
3. 在查看方点浮窗顶部的设备名，或右键选择「监控对象」，切换到已授权的 Mac。
4. Bonjour 找不到设备时，在查看方选择「通过局域网 IP 连接…」，输入提供数据那台 Mac 的局域网 IPv4 地址。两端需要能通过 TCP 18796 通信。

每台 Mac 使用自己的证书。局域网连接通过双向 TLS 1.3 验证设备，查看授权绑定证书指纹，默认关闭。共享数据包含资源用量、传感器读数，以及高占用进程的名称、PID 和用量。取消勾选即可撤销查看权限。选择「本机」可随时切回自己的读数。

## 验证

```bash
bash Tests/run.sh
```

测试使用临时设备证书和合成采样，在回环接口验证授权前后的数据访问、证书匹配和撤销授权，另验证双语资源、动态消息和语言回退。

## 可选的本机采集服务

独立运行的浮窗已包含本机采样和局域网只读共享。已有兼容 MacPulse 后端的 M5 Ultra 还能读取持久化历史，并在本机确认后请求进程退出或强制结束。仓库中的 Python 采集程序是这一可选集成的一部分。部署条件和接口见 [Host/README.md](Host/README.md)。[使用说明](使用说明.txt)

## 许可证

项目代码使用 MIT 许可证。可选传感器工具 macmon 的作者为 vladkens，保留其上游许可。[项目许可证](LICENSE) · [macmon 许可证](Host/LICENSE-macmon)
