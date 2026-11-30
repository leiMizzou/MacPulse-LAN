"""Read-only companion for the M5 MacPulse agent. Run with the system Python 3."""
import datetime
import hmac
import json
import math
import os
import shutil
import signal
import sqlite3
import subprocess
import threading
import time
import urllib.request
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

MACMON = os.environ.get("MACMON_BIN") or shutil.which("macmon")
DATA = Path.home() / "Library/Application Support/M5PulseFloat"
SECRET = Path.home() / "Library/Application Support/MacPulse/access-code"
BOOT = subprocess.check_output(["/usr/sbin/sysctl", "-n", "kern.bootsessionuuid"], text=True).strip()
LOCAL = urllib.request.build_opener(urllib.request.ProxyHandler({}))
stop = threading.Event()
lock = threading.Lock()
snapshot = None

def value(x):
    return x if isinstance(x, (int, float)) and math.isfinite(x) and x >= 0 else None

def measured(row):
    now = time.time()
    stamp = datetime.datetime.fromisoformat(row["timestamp"]).timestamp()
    if abs(stamp - now) > 18:
        raise ValueError("stale instrument sample")
    temps = row.get("temp") or {}
    fans = [int(f["rpm"]) for f in row.get("fans", []) if value(f.get("rpm")) is not None]
    watts = {k: value(row.get(k)) for k in ("sys_power","chip_power","cpu_power","gpu_power","ram_power","ane_power")}
    # The sampler uses zero as a missing system power reading on some machines.
    if watts["sys_power"] == 0:
        watts["sys_power"] = None
    return dict(at=stamp * 1000, fans=fans, cpuTemp=value(temps.get("cpu_temp_avg")), gpuTemp=value(temps.get("gpu_temp_avg")), **watts)

def read_core():
    r = urllib.request.Request("http://127.0.0.1:8765/api/snapshot",
                               headers={"Authorization": "Bearer " + SECRET.read_text().strip()})
    with LOCAL.open(r, timeout=2) as response:
        d = json.load(response)
    s = d["sample"]
    if abs(time.time() - s["at"]/1000) > 20:
        raise ValueError("stale resource sample")
    top = sorted(d["processes"], key=lambda x:x["ram"], reverse=True)[:5]
    return {k:s.get(k) for k in ("memoryUsed","memoryTotal","pressure","thermal","cpu","gpu","swap","diskRead","diskWrite","netIn","netOut")}, [
        {"name":r["name"],"pid":r["pid"],"ram":r["ram"]} for r in top
    ]

def latest_rows(db):
    results = []
    # Last sample in each five-minute bucket, keeping the actual sample time.
    for raw, in db.execute("""SELECT content FROM samples WHERE ts IN
        (SELECT max(ts) FROM samples GROUP BY cast(ts/300 as integer) ORDER BY max(ts) DESC LIMIT 8)
        ORDER BY ts DESC"""):
        results.append(json.loads(raw))
    previous = db.execute("SELECT content FROM samples WHERE boot<>? ORDER BY ts DESC LIMIT 1", (BOOT,)).fetchone()
    return results, json.loads(previous[0]) if previous else None

def sample_loop():
    global snapshot
    db = sqlite3.connect(DATA / "telemetry.sqlite3")
    db.execute("PRAGMA journal_mode=WAL")
    db.execute("CREATE TABLE IF NOT EXISTS samples(ts INTEGER PRIMARY KEY,boot TEXT NOT NULL,content TEXT NOT NULL)")
    recent, previous = latest_rows(db)
    trend = deque(maxlen=30)
    last_store = 0
    while not stop.is_set():
        proc = None
        try:
            proc = subprocess.Popen([str(MACMON),"pipe","-i","4000"], stdout=subprocess.PIPE,
                                    stderr=subprocess.DEVNULL,text=True)
            for line in proc.stdout:
                if stop.is_set():
                    break
                hw = measured(json.loads(line))
                now = int(hw["at"] / 1000)
                trend.append({"at":hw["at"],"value":hw["sys_power"]})
                if now-last_store>=30 or now<last_store:
                    try:
                        core, top = read_core()
                    except (KeyError,ValueError,OSError):
                        core, top = {}, []
                    entry=dict(at=hw["at"], watts=hw["sys_power"],cpuTemp=hw["cpuTemp"],gpuTemp=hw["gpuTemp"],
                               fans=hw["fans"],top=top,**core)
                    with db:
                        db.execute("INSERT OR REPLACE INTO samples VALUES(?,?,?)",(now,BOOT,json.dumps(entry,ensure_ascii=False)))
                        db.execute("DELETE FROM samples WHERE ts<?",(now-48*3600,))
                    last_store=now
                    recent, previous=latest_rows(db)
                with lock:
                    snapshot=dict(**hw,trend=list(trend),recent=recent,previous=previous)
        except (OSError,ValueError,KeyError,sqlite3.Error):
            pass
        finally:
            if proc and proc.poll() is None:
                proc.terminate()
                try: proc.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    proc.kill();proc.wait()
        stop.wait(3)
    db.close()

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass
    def do_GET(self):
        if self.path not in ("/","/api/hardware","/api/hardware/"):
            self.send_error(404);return
        try:
            code = SECRET.read_bytes().strip()
        except OSError:
            self.send_error(503);return
        supplied = self.headers.get("Authorization","").encode("utf-8")
        if not code or not hmac.compare_digest(supplied, b"Bearer "+code):
            self.send_error(401);return
        with lock:
            data = snapshot
        if not data or abs(time.time()-data["at"]/1000)>18:
            self.send_error(503);return
        body=json.dumps(data,allow_nan=False,separators=(",",":")).encode()
        self.send_response(200);self.send_header("Content-Type","application/json")
        self.send_header("Content-Length",str(len(body)));self.send_header("Cache-Control","no-store")
        self.end_headers();self.wfile.write(body)

if __name__ == "__main__":
    if not MACMON:
        raise SystemExit("Set MACMON_BIN to the macmon executable or add macmon to PATH.")
    os.umask(0o077)
    DATA.mkdir(mode=0o700,parents=True,exist_ok=True)
    server=ThreadingHTTPServer(("127.0.0.1",18793),Handler)
    server.timeout=1
    signal.signal(signal.SIGTERM,lambda *_:stop.set())
    worker=threading.Thread(target=sample_loop,daemon=True);worker.start()
    while not stop.is_set():
        server.handle_request()
    server.server_close();worker.join(timeout=7)
