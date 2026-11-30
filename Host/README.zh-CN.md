# 可选的历史采集器

[English](README.md) · 简体中文

`hardware.py` 用于已有兼容 MacPulse 后端的 Mac。它定期读取 macmon 的 JSON 输出，将最多 48 小时的历史保存在当前用户的 SQLite 数据库中。基础浮窗和两台 Mac 之间的局域网共享可以直接从主目录构建。

需要 Python 3、兼容的 macmon，以及已有的本机 MacPulse 后端。该后端需在回环地址的 TCP 8765 上提供 `/api/snapshot`，并在 `~/Library/Application Support/MacPulse/access-code` 中保存访问码。本仓库提供浮窗与附加采集器；原管理服务由部署方另行提供。

```bash
python3 Host/hardware.py
```

默认从 PATH 查找 macmon，也可用 `MACMON_BIN` 指定可执行文件。采集器监听 `127.0.0.1:18793`，要求 Bearer 访问码，数据存放在 `~/Library/Application Support/M5PulseFloat/telemetry.sqlite3`。两台 Mac 之间的浮窗共享使用独立的设备证书。
