# Optional history collector

English · [简体中文](README.zh-CN.md)

`hardware.py` supports Macs that already run a compatible MacPulse backend. It periodically reads macmon's JSON output and stores up to 48 hours of history in the current user's SQLite database. Build the app in the repository root for basic monitoring and read-only LAN sharing.

The collector requires Python 3, compatible macmon, and an existing local MacPulse backend. That backend must serve `/api/snapshot` on loopback TCP port 8765 and store its access code at `~/Library/Application Support/MacPulse/access-code`. This repository provides the panel app and additional collector. The original management service must be supplied by the deployment.

```bash
python3 Host/hardware.py
```

macmon is found on PATH by default. Set `MACMON_BIN` to choose an executable explicitly. The collector listens on `127.0.0.1:18793`, requires the Bearer access code, and stores data at `~/Library/Application Support/M5PulseFloat/telemetry.sqlite3`. App-to-app LAN sharing uses independent device certificates.
