# ClashGuard

[简体中文](README.md) · [Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md)

ClashGuard is a macOS menu bar app and local web dashboard. It reads Mihomo controller status, checks the exit IP through a local HTTP proxy, and shows clues from the system's DNS, routing, and IPv6 configuration.

![Local web dashboard screenshot rendered with offline sample data](docs/dashboard-example.png)

## Install and run

### Menu bar app

1. Use macOS 14 or later. The built-in service needs Python 3.9+. Run `xcode-select --install` in Terminal to install [Apple's Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools), use the Python that ships with Xcode, or run the standalone service below for the app to reuse.
2. Download the universal ZIP and its SHA-256 file from [GitHub Releases](https://github.com/DaMingD/ClashGuard/releases/latest), or build it from source on a Mac with Xcode 16.4 or later.

   ```sh
   git clone https://github.com/DaMingD/ClashGuard.git
   cd ClashGuard
   python3 scripts/package.py
   cd dist
   shasum -a 256 -c ClashGuard-macOS-universal.zip.sha256
   ```

3. Unzip the archive, drag `ClashGuardApp.app` to Applications, then open it. Click the shield in the menu bar and enter your expected exit IP in Settings. A blank setting uses the connected service's expectation, if any.
4. Release packages and local builds use ad hoc signing. They lack Developer ID signing and Apple notarization. If macOS blocks a package from a source you trust and whose checksum you verified, see [Apple's instructions for allowing an individual app](https://support.apple.com/en-us/102445).

### Standalone web dashboard

The dashboard requires Python 3.9+ and uses only the standard library. Start it from the repository root, then visit [127.0.0.1:8787](http://127.0.0.1:8787/). Press Ctrl+C to stop.

```sh
sh ClashGuard/start.sh
```

The service also exposes [status as JSON](http://127.0.0.1:8787/api/status). The app reuses a compatible service on its configured port. For custom proxy or controller settings, start the standalone service first, then configure the app to use its port. If another process owns that port, pick a free one.

| Environment variable | Default and purpose |
| --- | --- |
| `CLASHGUARD_EXPECTED_IP` | Empty. Set an expected IPv4 or IPv6 address to enable comparison |
| `CLASHGUARD_PORT` | `8787`. Listens on IPv4 loopback only |
| `CLASHGUARD_PROXY_PORT` | `7897`. Local HTTP or mixed proxy port for the IP check |
| `CLASHGUARD_CONTROLLER_SOCKET` | `/var/run/clash-verge-service/users/<UID>/verge-mihomo.sock`. Set the Mihomo Unix socket accessible to the current user |
| `CLASHGUARD_FRONT_GROUP` / `CLASHGUARD_RESIDENTIAL_GROUP` | `前置节点` / `住宅出口`. Use your group names or leave each blank to skip |
| `CLASHGUARD_LOCAL_FILES` | Off. Set to `1` to read existing watchdog and diagnostic files |
| `CLASHGUARD_PYTHON` | The standalone launcher uses `python3` on PATH. Override it with an absolute path |

```sh
CLASHGUARD_PORT=8877 CLASHGUARD_PROXY_PORT=7890 sh ClashGuard/start.sh
```

If the exit check fails, confirm the local port accepts HTTP proxy traffic and can reach IPinfo. If the controller is unavailable, check that Mihomo is running and your user can open the configured Unix socket. TCP-only and secret-authenticated controller setups are unsupported. A missing optional group leaves the basic controller status available.

## Uninstall

Quit ClashGuard from the menu bar and move the app to Trash. Stop a standalone service with Ctrl+C before removing the checkout. If you installed the optional LaunchAgent template yourself, stop it with the following command and delete its installed copy. Remove any login item you added under System Settings → General → Login Items & Extensions.

```sh
launchctl bootout "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.example.clashguard.plist"
```

To also clear the app's saved IP and port, run `defaults delete com.example.ClashGuardApp` after quitting. Other tools manage the watchdog logs and diagnostic files.

## Privacy and limitations

- The exit check sends a request through the configured local proxy to `ipinfo.io`, which sees the measured exit IP. Mihomo latency checks for configured selections contact `www.gstatic.com/generate_204`. Clicking BrowserLeaks opens a third-party site in your browser.
- The local API and dashboard require no login. Other processes on the same Mac that can reach the loopback port can read the reported exit IP, node names, and DNS settings. With `CLASHGUARD_LOCAL_FILES=1`, the service also reads `~/.local/state-clash-force-global.log`, `~/.local/state-clash-ipcheck`, and `~/.local/clash-diag/diag-*.txt`. These files can contain sensitive details. Redact status data, logs, and screenshots before sharing.
- The exit IP describes the single proxied request to IPinfo. Configured DNS servers, the route toward `1.1.1.1`, and IPv6 on `en0` give partial visibility into traffic. Check WebRTC in the browser you intend to use and verify PF separately.
- ClashGuard reads status without selecting nodes or changing network settings. Watchdog and incident collection require external scripts that are outside this repository. The app and web dashboard currently use Chinese.

[MIT License](LICENSE)
