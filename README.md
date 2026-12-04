<p align="center">
  <img src="ClashGuard-logo.png" width="128" alt="ClashGuard 图标">
</p>

# ClashGuard

面向业务出海、AI 工具、TikTok 等场景的出口 IP 与网络泄露实时检测工具。

## 功能

- 出口 IP 实时检测与一致性校验，显示网络归属和地点
- 代理链路状态与延迟，查看 Clash 模式、TUN、前置节点与住宅出口
- DNS、IPv6 与 WebRTC 泄露自查，在浏览器中通过 BrowserLeaks 检查 WebRTC
- 看门狗异常统计，查看连续失败、近期异常与恢复记录
- 故障分段诊断，查看外部诊断脚本生成的本地记录

## macOS 菜单栏 App

需要 macOS 14 或更高版本，并安装 Xcode。打开 `ClashGuardApp/ClashGuardApp.xcodeproj` 后选择 `ClashGuardApp` 运行，或从仓库根目录构建 Release。

```sh
xcodebuild -project ClashGuardApp/ClashGuardApp.xcodeproj \
  -scheme ClashGuardApp -configuration Release -derivedDataPath build build
open build/Build/Products/Release/ClashGuardApp.app
```

点击菜单栏的盾牌打开面板。在「设置」中填入你的期望出口 IP 和本地服务端口。App 使用 `/usr/bin/python3` 启动内置只读服务。配置端口上已有兼容的服务时，App 会直接复用。

## 本地只读服务

需要 macOS 和 Python 3，无第三方 Python 依赖。从仓库根目录运行：

```sh
bash ClashGuard/start.sh
```

在浏览器打开 [本地面板](http://127.0.0.1:8787/)。状态 JSON 可从 [本地状态 API](http://127.0.0.1:8787/api/status) 读取。按 Ctrl+C 停止前台服务。

### 配置

| 设置 | 默认值和用途 |
| --- | --- |
| `CLASHGUARD_EXPECTED_IP` | `198.51.100.23` 是文档专用示例地址，请换成你自己的期望出口 IP。菜单栏 App 可在「设置」中修改 |
| `CLASHGUARD_PORT` | `8787`。仅使用 IPv4 本机回环地址 |
| `CLASHGUARD_CONTROLLER_SOCKET` | `/var/run/clash-verge-service/users/<当前用户 UID>/verge-mihomo.sock`，可指定自己的 Mihomo 控制器 Unix socket |
| `CLASHGUARD_FRONT_GROUP` | `前置节点`，填写配置里实际使用的前置代理组名 |
| `CLASHGUARD_RESIDENTIAL_GROUP` | `住宅出口`，填写配置里实际使用的住宅出口代理组名 |

这些环境变量可在启动独立服务前设置。如果 App 需要自定义 socket 或代理组，可以先按上述方式启动服务，再打开 App 复用它。出口探测通过本地代理 `127.0.0.1:7897` 进行。

看门狗统计从 `~/.local/state-clash-force-global.log` 和 `~/.local/state-clash-ipcheck` 读取。诊断记录来自 `~/.local/clash-diag/diag-*.txt`。这两项需要用户已有的外部看门狗与诊断脚本提供数据。

## 安全边界

服务对代理内核只读取状态和测试延迟，全程使用 GET，不修改代理配置和节点选择。HTTP 服务只监听 `127.0.0.1`。PF 区域提供说明，WebRTC 检测由默认浏览器打开 BrowserLeaks 完成。

## 许可证

本项目采用 [MIT 许可证](LICENSE)。
