<p align="center">
  <img src="ClashGuard-logo.png" width="96" alt="ClashGuard">
</p>

# ClashGuard

[English](README.en.md) · [贡献指南](CONTRIBUTING.md) · [变更记录](CHANGELOG.md)

ClashGuard 是 macOS 菜单栏应用和本地网页面板。它读取 Mihomo 控制器状态，通过本地 HTTP 代理查询出口 IP，并显示系统 DNS、路由和 IPv6 的线索。

![本地网页面板截图，使用离线模拟数据](docs/dashboard-example.png)

## 安装和启动

### 菜单栏 App

1. 确认系统为 macOS 14 或更新版本。App 需要 Python 3.9+ 启动内置服务。可在终端运行 `xcode-select --install` 安装 [Apple 命令行工具](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools)，已有 Xcode 可使用其内置 Python。也可运行下方独立服务供 App 复用。
2. 从 [GitHub Releases](https://github.com/DaMingD/ClashGuard/releases/latest) 下载通用 ZIP 和对应的 SHA-256 文件。也可以在装有 Xcode 16.4 或更新版本的 Mac 上从源码生成 ZIP。

   ```sh
   git clone https://github.com/DaMingD/ClashGuard.git
   cd ClashGuard
   python3 scripts/package.py
   cd dist
   shasum -a 256 -c ClashGuard-macOS-universal.zip.sha256
   ```

3. 解压 ZIP，将 `ClashGuardApp.app` 拖入「应用程序」并打开。点击菜单栏盾牌，在「设置」中填写期望出口 IP。留空时使用已连接服务的设置，服务也未配置时只显示测得的出口。
4. 发布包和本地构建包均使用 ad hoc 签名，未做 Developer ID 签名或 Apple 公证。若 macOS 拦截可信来源且校验通过的包，参考 [Apple 的单个应用放行说明](https://support.apple.com/en-us/102445)。

### 独立网页面板

只需 Python 3.9+，无需第三方 Python 包。从仓库根目录启动，浏览器打开 [127.0.0.1:8787](http://127.0.0.1:8787/)。按 Ctrl+C 停止。

```sh
sh ClashGuard/start.sh
```

独立服务也可提供 [状态 JSON](http://127.0.0.1:8787/api/status)。菜单栏 App 会复用其设置端口上已运行的兼容服务。需要调整本地代理或控制器参数时，先按下表启动独立服务，再将 App 指向同一服务端口。如果原端口被其他进程占用，请选择一个空闲端口。

| 环境变量 | 默认值和用途 |
| --- | --- |
| `CLASHGUARD_EXPECTED_IP` | 留空。可指定期望 IPv4 或 IPv6 地址 |
| `CLASHGUARD_PORT` | `8787`。仅绑定 IPv4 回环地址 |
| `CLASHGUARD_PROXY_PORT` | `7897`。用于出口探测的本机 HTTP 或 mixed 代理端口 |
| `CLASHGUARD_CONTROLLER_SOCKET` | `/var/run/clash-verge-service/users/<UID>/verge-mihomo.sock`。请填写当前用户可以打开的 Mihomo Unix socket |
| `CLASHGUARD_FRONT_GROUP` / `CLASHGUARD_RESIDENTIAL_GROUP` | `前置节点` / `住宅出口`。可换成现有组名，留空跳过读取 |
| `CLASHGUARD_LOCAL_FILES` | 默认关闭。设为 `1` 后读取已有看门狗状态与本地诊断 |
| `CLASHGUARD_PYTHON` | 独立启动脚本使用 PATH 中的 `python3`。可指定绝对路径 |

```sh
CLASHGUARD_PORT=8877 CLASHGUARD_PROXY_PORT=7890 sh ClashGuard/start.sh
```

若出口探测失败，确认选择的是 HTTP 或 mixed 端口，且该代理能访问 IPinfo。若内核无响应，确认 Mihomo 正在运行、Unix socket 路径正确、当前用户有读取权限。仅使用 TCP 或需要密钥认证的控制器目前不受支持。自定义代理组缺失时仍可读取内核基本状态。

## 卸载

从菜单栏退出 ClashGuard，将 App 移到废纸篓。独立服务用 Ctrl+C 停止，随后可以删除源码目录。若自行安装过随仓库提供的可选 LaunchAgent，先运行以下命令，再删除模板副本。若自行添加过登录项，在「系统设置 → 通用 → 登录项与扩展」中移除。

```sh
launchctl bootout "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.example.clashguard.plist"
```

若要同时清除 App 保存的期望 IP 和端口，退出后运行 `defaults delete com.example.ClashGuardApp`。看门狗和诊断文件由其他工具生成，按各自工具管理。

## 隐私与局限

- 出口查询通过配置的本地代理发往 `ipinfo.io`，对方会看到被测出口 IP。配置了相关节点时，Mihomo 延迟测试访问 `www.gstatic.com/generate_204`。手动点击 BrowserLeaks 会打开浏览器并访问第三方站点。
- 本地网页和 API 没有登录认证。同一台 Mac 上能连接回环端口的进程可以读取状态。状态会包含出口 IP、节点名称及系统 DNS。开启 `CLASHGUARD_LOCAL_FILES=1` 后还会读取 `~/.local/state-clash-force-global.log`、`~/.local/state-clash-ipcheck` 和 `~/.local/clash-diag/diag-*.txt`，这些文件可能含敏感信息。分享状态、日志或截图前请脱敏。
- 出口 IP 仅反映这次经代理发往 IPinfo 的请求。系统 DNS 配置、到 `1.1.1.1` 的路由和 `en0` 的 IPv6 状态是局部线索，无法覆盖其他应用、接口或 DNS 请求的实际路径。浏览器 WebRTC 需在目标浏览器中验证，PF 状态需独立验证。
- 工具只读，不切换节点、不修改系统网络。看门狗和诊断采集需另行配置，公开仓库不包含这些脚本。当前 App 和网页界面使用中文。

[MIT 许可证](LICENSE)
