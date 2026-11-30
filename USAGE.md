# Using MacPulse LAN 3.1

[简体中文说明](使用说明.txt) · [Build instructions](README.md)

Open the app to monitor This Mac. Click the menu bar icon to open the panel, then use the device name at the top to choose another Mac. Right-click the icon for settings, desktop pinning, or sensor readings.

## Language and appearance

Choose **Language** in the menu bar settings to switch between English, 简体中文, and System Default. The default follows the macOS preferred app language and falls back to English. The selection updates panels, menus, status messages, alerts, and date formatting immediately.

Automatic Day & Night uses Porcelain from 07:00 to 19:00 local time and Graphite at other times. You can also follow the system appearance or choose Fjord or Pine. Pin the panel to keep it on the desktop. Press Escape to hide it.

## Share this Mac

Open version 3.1 on both Macs on the same wired, Thunderbolt, or Wi-Fi LAN. Allow local network access when macOS asks. Use the device name or the **Monitor** menu to view Bonjour-discovered Macs.

If the other Mac is missing, choose **Connect by LAN IP…** and enter its IPv4 address. On the Mac providing data, open **Allow Macs to View This Mac**, compare the other Mac's fingerprint with the fingerprint it displays, and select its entry. This grants read-only access to that Mac. Clear the entry to revoke access, or choose **Revoke All Viewing Access**.

Connections use TLS 1.3 and per-device certificates. Grants are bound to certificate fingerprints. The app communicates over TCP 18796 and advertises Bonjour service `_macpulse._tcp.local.`. Shared data includes local resource use, available hardware sensors, and high-usage process names, PIDs, and usage.

The optional standalone MacPulse management dashboard uses its own access code. On a compatible M5 host, its code can be copied from the menu. Local **Request Quit** and **Force Quit** actions require confirmation. Force Quit interrupts that process's active work.

## Readings and history

The menu bar shows the device, estimated system power in watts, CPU/GPU average temperatures in °C, and each fan's RPM. Readings continue to update while the panel is hidden. Toggle them with **Show Sensor Readings in Menu Bar**. Missing sensors display unavailable values. Fanless Macs do not supply fan RPM. Disconnecting or revoking sharing clears old readings. System power is a sensor estimate.

Expand **Resources & Processes** for hardware, processes, and history. An M5 with the optional compatible collector also provides disk/network rates, 48-hour sampling, and the last sample from a previous boot. Other Macs keep history for the current running session. On Apple silicon, bundled macmon provides supported sensors. Basic CPU, memory, storage, and thermal-state readings come directly from macOS.

## Alerts

Alerts apply to the Mac currently selected for monitoring. Critical memory pressure or thermal state triggers an immediate alert. Elevated memory pressure or a serious thermal state lasting 12 seconds also triggers an alert.

Other alerts cover a process using at least 25% of physical memory for 60 seconds, overall CPU/GPU usage at 95% or higher for 120 seconds, or startup disk free space below the smaller of 20 GiB and 5% of disk capacity. Disconnection lasting 30 seconds triggers an offline alert. macOS notification permissions and Focus settings affect notification delivery.
