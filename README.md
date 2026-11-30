# MacPulse LAN

English · [简体中文](README.zh-CN.md)

A macOS menu bar resource monitor with local monitoring and encrypted sharing between Macs on the same wired, Wi-Fi, or Thunderbolt LAN. The menu bar can show estimated system power, CPU/GPU temperatures, and fan speeds. Open the panel for trends, memory pressure, and high-usage processes, or pin it to the desktop.

## Build and run

Requires macOS 14 or later and Xcode Command Line Tools. The build script creates a universal application for Apple silicon and Intel. Basic CPU, memory, storage, and thermal-state readings come from macOS.

Additional power, temperature, and fan readings on Apple silicon use macmon. With Homebrew installed, run `brew install macmon` before building, or set `MACMON_BIN` to your own arm64 macmon executable. The build script bundles that executable into the app. Available metrics depend on the hardware and its sensors. Integration has been tested with macmon 0.12.2. [macmon upstream](https://github.com/vladkens/macmon)

```bash
git clone https://github.com/leiMizzou/MacPulse-LAN.git
cd MacPulse-LAN
bash build.sh
open "build/M5 资源浮窗.app"
```

For daily use, quit the app, move the generated `M5 资源浮窗.app` into your personal Applications folder, and launch it there. Its display name is MacPulse LAN in English. Right-click the menu bar icon to configure Open at Login, sensor readings, and appearance. The default appearance switches between light and dark according to local time.

## Interface language

The app follows the macOS preferred app language by default. It supports Simplified Chinese and English, with English as the fallback. Right-click the menu bar icon and choose **Language → English / 简体中文 / System Default** to switch immediately. Panels, menus, status messages, alerts, and date formatting follow the selection.

## View another Mac

1. Launch the app on both Macs and allow local network access when macOS asks.
2. On the Mac providing data, right-click its menu bar icon and open **Allow Macs to View This Mac**. Compare the requesting Mac's fingerprint with the fingerprint displayed on that Mac, then enable its entry.
3. On the viewing Mac, use the device name at the top of the panel or **Monitor** in the menu to select the authorized Mac.
4. If Bonjour discovery is unavailable, choose **Connect by LAN IP…** on the viewing Mac and enter the other Mac's LAN IPv4 address. TCP port 18796 must be reachable between the devices.

Each Mac has its own certificate. Connections use mutual TLS 1.3, and viewing grants are bound to certificate fingerprints. Sharing is disabled by default. Shared data includes resource use, available sensors, and the names, PIDs, and usage of high-usage processes. Clear an entry to revoke access. Select **This Mac** to return to local monitoring.

## Verification

```bash
bash Tests/run.sh
```

The network test uses temporary device certificates and synthetic samples over loopback to check access before and after authorization, certificate matching, and revocation. Localization checks cover both catalogs, placeholders, live messages across language switches, and the system-language fallback.

## Optional local collection service

The standalone app includes local sampling and read-only LAN sharing. An existing compatible MacPulse backend on an M5 Ultra can additionally provide persistent history and confirmed local process-management actions. The Python collector in this repository supports that optional integration. See the deployment requirements and interfaces in [Host/README.md](Host/README.md). [Detailed usage](USAGE.md)

## License

Project code is licensed under MIT. The optional macmon sensor tool is by vladkens and retains its upstream license. [Project license](LICENSE) · [macmon license](Host/LICENSE-macmon)
