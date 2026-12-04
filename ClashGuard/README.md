# ClashGuard

前置订阅 → 住宅出口这条链的**本地只读监控面板**，把之前分散的几样东西收拢到一个能看的服务里：

- 看门狗 `~/.local/bin/clash-force-global.sh`（出口探测、链路修复、通知）— 仍是引擎，本服务只读它的日志和状态
- 事故诊断抓取 `~/.local/bin/clash-diag-capture.sh`（连续失败 ≥2 次自动分段抓证据）— 本服务展示它的记录
- 出口 / 链路 / 泄露自查 — 本服务实时读取

运行前请按[根目录配置说明](../README.md#配置)设置你的期望出口 IP。看门狗与诊断统计由用户已有的外部脚本提供数据。

## 面板功能

- **出口检测**：经本地代理实时探测出口 IP，与配置的期望 IP 对比（198.51.100.23 仅为示例），显示归属 ISP、地点、时区（结果缓存 45 秒）
- **链路状态**：模式、TUN 开关、GLOBAL 选择、前置组当前节点 + 延迟、住宅出口选择、住宅出口延迟（调 Clash 自带延迟测试）
- **看门狗**：当前连续失败次数、24 小时异常/恢复统计、最近恢复时间、日志最近 12 行
- **泄露自查（本机侧）**：到 1.1.1.1 的路由是否走 TUN、系统 DNS 服务器列表、en0 上是否有全局 IPv6 地址、PF 试运行脚本是否存在
- **事故诊断记录**：`~/.local/clash-diag/` 里的抓取文件，可直接点开看

## 边界（重要）

- 全部只读：只有 GET 接口，不改 Clash 配置、不切节点、不用备用出口、不提权
- 只监听 127.0.0.1:8787，局域网和外网都访问不到
- WebRTC 泄露只能在浏览器里测，面板里放了 BrowserLeaks 的链接
- PF 防火墙状态需要管理员权限读取，本服务不提权，所以不显示；PF 在 Clash 退出时是否真的拦截，仍以实测为准

## 运行

前台运行（关掉终端就停）：

```bash
bash start.sh
# 然后浏览器打开 http://127.0.0.1:8787
```

开机自启（可选，launchd）。模板默认仓库位于 `~/ClashGuard`，若仓库位置不同，请先编辑模板中的启动路径。

```bash
cp launchd/com.example.clashguard.plist ~/Library/LaunchAgents/
launchctl load ~/Library/LaunchAgents/com.example.clashguard.plist
# 停止自启：launchctl unload ~/Library/LaunchAgents/com.example.clashguard.plist
```

## 文件

- `server.py` — 服务本体（Python 标准库，零依赖）
- `dashboard.html` — 面板页面（server.py 启动时读取，改完重启服务生效）
- `start.sh` — 前台启动
- `launchd/com.example.clashguard.plist` — 可选的开机自启配置

## 后续可做（二期）

- 打包成 macOS 菜单栏 App（把本服务包进一个 Swift 壳里，点开即看）
- 面板里加“立即抓一次诊断”按钮（需要给服务加一个受控的触发接口，默认没开）
