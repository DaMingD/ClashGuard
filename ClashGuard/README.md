# ClashGuard standalone service

See the [Chinese](../README.md#独立网页面板) or [English](../README.en.md#standalone-web-dashboard) quick start for runtime requirements, settings, and troubleshooting. Run `sh start.sh` from this directory to start the service in the foreground.

The [optional LaunchAgent template](launchd/com.example.clashguard.plist) assumes the checkout is at `~/ClashGuard`, uses the agent's PATH to find Python, and restarts the service after exit. For a setup you manage, edit the path and environment in your copy before loading it. See the [uninstall steps](../README.en.md#uninstall) for removing an installed agent.
