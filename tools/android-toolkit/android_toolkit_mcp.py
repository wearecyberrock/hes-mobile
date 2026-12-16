#!/usr/bin/env python3
"""HES Android toolkit: one MCP server (stdio), two routes to the same phone.

* adb route (laptop on): the phone over ADB wireless debugging (LAN or Tailscale). Screen, taps and keys go through
  adb; whole tasks ("phone_task") go to ARTEMIS (github.com/wearecyberrock/artemis) when ARTEMIS_DIR is set.
* hes route (laptop off, or inside Termux on the phone): HES's own accessibility navigator, through the HES phone
  toolkit on http://127.0.0.1:8765 (or the phone's Tailscale address), with the token HES shows in Settings.

Same tools either way, so Claude Code, Gemini CLI, Codex, Antigravity and Assimilis use one toolkit.
Standard library only. Python 3.9+.

Env:
  PHONE_ROUTE     auto (default) | adb | hes
  ANDROID_SERIAL  which adb device (e.g. 100.101.102.103:5555); default: the only one connected
  HES_URL         default http://127.0.0.1:8765
  HES_TOKEN       or HES_TOKEN_FILE (default ~/.hes/token)
  ARTEMIS_DIR     the ARTEMIS checkout, for whole tasks on the adb route (runs `uv run artemis run ... --profile flash`)
"""
import base64
import json
import os
import re
import shlex
import subprocess
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET

PROTOCOL = "2025-06-18"
TOOLS = [
    {"name": "phone_route", "description": "Which route is driving the phone now (adb from the laptop, or HES on the phone), and whether each works.",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "phone_screen", "description": "The current screen: the foreground app and every visible element as '[index] \"label\" {flags} center:(x,y)'. Call it before tapping; indexes change on every screen.",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "phone_tap", "description": "Tap an element by its [index] from the last phone_screen (best), or by visible text, or at x,y.",
     "inputSchema": {"type": "object", "properties": {"index": {"type": "integer"}, "text": {"type": "string"}, "x": {"type": "number"}, "y": {"type": "number"}}}},
    {"name": "phone_type", "description": "Type text into the field with [index] (tapped first), or into the focused field.",
     "inputSchema": {"type": "object", "properties": {"text": {"type": "string"}, "index": {"type": "integer"}}, "required": ["text"]}},
    {"name": "phone_swipe", "description": "Scroll or swipe: direction up/down/left/right, or exact x1,y1,x2,y2.",
     "inputSchema": {"type": "object", "properties": {"direction": {"type": "string", "enum": ["up", "down", "left", "right"]}, "x1": {"type": "number"}, "y1": {"type": "number"}, "x2": {"type": "number"}, "y2": {"type": "number"}}}},
    {"name": "phone_key", "description": "Press a key: back, home, enter or recents.",
     "inputSchema": {"type": "object", "properties": {"key": {"type": "string", "enum": ["back", "home", "enter", "recents"]}}, "required": ["key"]}},
    {"name": "phone_open_app", "description": "Open an app by name (\"WhatsApp\") or package (com.whatsapp).",
     "inputSchema": {"type": "object", "properties": {"name": {"type": "string"}}, "required": ["name"]}},
    {"name": "phone_screenshot", "description": "A PNG screenshot of the phone.",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "phone_task", "description": "Hand a whole goal to the phone's navigator (ARTEMIS on the adb route, HES's agent on the hes route) and get its report. Use for multi-step work; use the other tools for single steps.",
     "inputSchema": {"type": "object", "properties": {"goal": {"type": "string"}}, "required": ["goal"]}},
    {"name": "hes_core_state", "description": "The HES core (the owner's Life OS on this phone): level, rank, stats, open quests, dailies, meals, memory, alarms, add-ons and settings, as text. Read it before acting on the core.",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "hes_core_action", "description": "Run ONE HES core action, exactly the JSON HES's own brain answers in, e.g. {\"type\":\"quest\",\"title\":\"Walk 8k steps\",\"stat\":\"vit\",\"target\":8000,\"unit\":\"steps\"}, {\"type\":\"log\",\"summary\":\"Read 20 pages\",\"stat\":\"int\"}, {\"type\":\"remember\",\"fact\":\"...\"}, {\"type\":\"alarm\",...}, {\"type\":\"build\",\"name\":\"...\",\"brief\":\"...\"}. HES checks it like any brain action; anything outward (messages, posts, payments) still needs the owner's AUTO MODE allowance.",
     "inputSchema": {"type": "object", "properties": {"action": {"type": "object", "description": "One HES action: {\"type\": ..., ...fields}"}}, "required": ["action"]}},
    {"name": "artemis_ocr_screen", "description": "Capture the phone's live screen and run offline ML Kit OCR, returning full text and pixel bounding boxes for Artemis-grade visual fallback navigation.",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "hes_memory_query", "description": "Search HES's 3-tier Hermes/ICM memory (facts, episodes, events, screen memory) using BM25 ranked recall.",
     "inputSchema": {"type": "object", "properties": {"query": {"type": "string"}, "limit": {"type": "integer"}}, "required": ["query"]}},
    {"name": "hes_run_script", "description": "Run a saved HES Automation Script (including Follow-Me recorded macros) by name or id with optional {{variable}} parameters.",
     "inputSchema": {"type": "object", "properties": {"script": {"type": "string"}, "vars": {"type": "object"}}, "required": ["script"]}},
    {"name": "hes_show_overlay", "description": "Launch a saved or inline HTML/JS floating overlay / interactive popup-game over apps on the phone.",
     "inputSchema": {"type": "object", "properties": {"name": {"type": "string"}, "title": {"type": "string"}, "html": {"type": "string"}, "fullscreen": {"type": "boolean"}}}},
    {"name": "hes_diagnose", "description": "Collect redacted on-phone HES self-diagnostics (Error Vault, active Linux shells, Phone Toolkit status, and scrubbed process logcat).",
     "inputSchema": {"type": "object", "properties": {"logcat": {"type": "boolean", "description": "Include redacted process logcat tail (default true)"}}}},
    {"name": "composio_accounts", "description": "List all connected Composio apps on this phone (e.g. gmail, googlecalendar, googledrive, github, instagram, notion) and their ACTIVE status.",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "composio_search_tools", "description": "Search available Composio tools for connected apps by query and/or toolkit slug (e.g. toolkit='gmail', query='send email'). Returns exact tool slugs and required arguments.",
     "inputSchema": {"type": "object", "properties": {"query": {"type": "string"}, "toolkit": {"type": "string"}, "limit": {"type": "integer"}}}},
    {"name": "composio_execute", "description": "Execute a Composio tool by its exact slug (from composio_search_tools) with arguments JSON. Read-only tools run immediately; mutating tools obey HES Auto Mode and SafetyGate.",
     "inputSchema": {"type": "object", "properties": {"slug": {"type": "string"}, "args": {"type": "object"}}, "required": ["slug"]}},
    {"name": "serp_search", "description": "Live web, YouTube, Google News, and Google Maps search via HES's configured SerpApi key (cached 24h, news 3h; falls back to DuckDuckGo for plain Google search if no key).",
     "inputSchema": {"type": "object", "properties": {"query": {"type": "string"}, "engine": {"type": "string", "enum": ["google", "youtube", "news", "maps"]}, "location": {"type": "string"}, "limit": {"type": "integer"}}, "required": ["query"]}},
]


# ── hes route ────────────────────────────────────────────────

def hes_url():
    return os.environ.get("HES_URL", "http://127.0.0.1:8765").rstrip("/")


def hes_token():
    t = os.environ.get("HES_TOKEN", "").strip()
    if t:
        return t
    path = os.path.expanduser(os.environ.get("HES_TOKEN_FILE", "~/.hes/token"))
    try:
        with open(path, encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return ""


def hes_call(tool, args, timeout=60):
    req = urllib.request.Request(
        f"{hes_url()}/v1/{tool}",
        data=json.dumps(args).encode(),
        headers={"Content-Type": "application/json", "Authorization": f"Bearer {hes_token()}"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return json.loads(r.read().decode() or "{}")
    except urllib.error.HTTPError as e:
        try:
            return json.loads(e.read().decode() or "{}") | {"ok": False}
        except ValueError:
            return {"ok": False, "error": f"HES answered HTTP {e.code}"}
    except (urllib.error.URLError, OSError) as e:
        return {"ok": False, "error": f"HES phone toolkit not reachable at {hes_url()}: {e}. In HES: System → Agent CLIs → Phone toolkit ON."}


def hes_alive():
    try:
        with urllib.request.urlopen(f"{hes_url()}/v1/ping", timeout=3) as r:
            return r.status == 200
    except (urllib.error.URLError, OSError):
        return False


# ── adb route ────────────────────────────────────────────────

def adb(*args, timeout=30, binary=False):
    cmd = ["adb"]
    if os.environ.get("ANDROID_SERIAL"):
        cmd += ["-s", os.environ["ANDROID_SERIAL"]]
    p = subprocess.run(cmd + list(args), capture_output=True, timeout=timeout)
    if p.returncode != 0:
        raise RuntimeError((p.stderr or p.stdout).decode(errors="replace").strip() or f"adb {args[0]} failed")
    return p.stdout if binary else p.stdout.decode(errors="replace")


def adb_alive():
    try:
        return adb("get-state", timeout=4).strip() == "device"
    except Exception:
        return False


_last = []  # the elements of the last adb screen, so [index] taps work


def _bounds(s):
    m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", s or "")
    return tuple(int(v) for v in m.groups()) if m else (0, 0, 0, 0)


def adb_screen():
    global _last
    raw = adb("exec-out", "uiautomator", "dump", "/dev/tty", timeout=20)
    xml = raw[raw.find("<?xml"): raw.rfind(">") + 1] if "<?xml" in raw else raw[raw.find("<hierarchy"): raw.rfind(">") + 1]
    root = ET.fromstring(xml)
    els = []
    for n in root.iter("node"):
        label = n.get("text") or n.get("content-desc") or ""
        flags = [f for f, a in (("clickable", "clickable"), ("editable", "focusable"), ("scrollable", "scrollable")) if n.get(a) == "true"]
        if "editable" in flags and "EditText" not in (n.get("class") or ""):
            flags.remove("editable")
        if not label and not flags:
            continue
        l, t, r, b = _bounds(n.get("bounds"))
        if r <= l or b <= t:
            continue
        els.append({"index": len(els), "label": label[:200], "class": (n.get("class") or "").split(".")[-1], "id": n.get("resource-id") or "",
                    "flags": flags, "x": (l + r) // 2, "y": (t + b) // 2, "bounds": [l, t, r, b]})
    _last = els
    pkg = ""
    try:
        win_dump = adb("shell", "dumpsys", "window", "windows", timeout=10)
        for rx in (
            r"mCurrentFocus=.*\s([\w.]+)/",
            r"mFocusedApp=.*\s([\w.]+)/",
            r"mHoldScreenWindow=.*\s([\w.]+)/",
        ):
            m = re.search(rx, win_dump)
            if m and m.group(1) != "com.android.systemui":
                pkg = m.group(1)
                break
        if not pkg:
            act_dump = adb("shell", "dumpsys", "activity", "activities", timeout=10)
            for rx in (
                r"topResumedActivity=.*\s([\w.]+)/",
                r"mResumedActivity:.*\s([\w.]+)/",
                r"ResumedActivity:.*\s([\w.]+)/",
            ):
                m = re.search(rx, act_dump)
                if m:
                    pkg = m.group(1)
                    break
    except Exception:
        pass
    lines = [f"App: {pkg}"] + [f"[{e['index']}] {e['class']} \"{e['label']}\" {{{', '.join(e['flags'])}}} center:({e['x']},{e['y']})" for e in els]
    return {"ok": True, "app": pkg, "text": "\n".join(lines)}


def _find_text(text):
    want = text.strip().lower()
    exact = [e for e in _last if e["label"].lower() == want]
    part = [e for e in _last if want and want in e["label"].lower()]
    return (exact or part or [None])[0]


def adb_tap(a):
    if a.get("index") is not None:
        hit = next((e for e in _last if e["index"] == int(a["index"])), None)
        if not hit:
            return {"ok": False, "error": f"No element [{a['index']}] on the last screen: call phone_screen first"}
        x, y, what = hit["x"], hit["y"], f"[{hit['index']}] \"{hit['label']}\""
    elif a.get("text"):
        adb_screen()
        hit = _find_text(a["text"])
        if not hit:
            return {"ok": False, "error": f"Nothing labelled \"{a['text']}\" on screen"}
        x, y, what = hit["x"], hit["y"], f"\"{hit['label']}\""
    else:
        x, y, what = int(a.get("x", 0)), int(a.get("y", 0)), f"({a.get('x')},{a.get('y')})"
    adb("shell", "input", "tap", str(x), str(y))
    return {"ok": True, "result": f"Tapped {what}"}


def adb_type(a):
    if a.get("index") is not None:
        r = adb_tap({"index": a["index"]})
        if not r["ok"]:
            return r
    text = str(a.get("text", ""))
    if any(ord(c) > 127 for c in text):
        return {"ok": False, "error": "adb can only type plain ASCII; use the hes route (or phone_task) for other characters"}
    adb("shell", "input", "text", shlex.quote(text.replace(" ", "%s")))
    return {"ok": True, "result": f"Typed \"{text}\""}


def _size():
    m = re.search(r"(\d+)x(\d+)", adb("shell", "wm", "size", timeout=10))
    return (int(m.group(1)), int(m.group(2))) if m else (1080, 2400)


def adb_swipe(a):
    if all(k in a for k in ("x1", "y1", "x2", "y2")):
        pts = [int(a[k]) for k in ("x1", "y1", "x2", "y2")]
    else:
        w, h = _size()
        d = a.get("direction", "down")
        # "down" scrolls the content down: the finger moves up.
        pts = {"down": [w // 2, h * 3 // 4, w // 2, h // 4], "up": [w // 2, h // 4, w // 2, h * 3 // 4],
               "left": [w * 3 // 4, h // 2, w // 4, h // 2], "right": [w // 4, h // 2, w * 3 // 4, h // 2]}.get(d)
        if not pts:
            return {"ok": False, "error": "direction must be up, down, left or right"}
    adb("shell", "input", "swipe", *map(str, pts), "350")
    return {"ok": True, "result": f"Swiped {a.get('direction') or pts}"}


KEYS = {"back": "4", "home": "3", "enter": "66", "recents": "187"}


def adb_key(a):
    k = KEYS.get(str(a.get("key", "")).lower())
    if not k:
        return {"ok": False, "error": "key must be back, home, enter or recents"}
    adb("shell", "input", "keyevent", k)
    return {"ok": True, "result": f"Pressed {a['key']}"}


def adb_open(a):
    name = str(a.get("name", "")).strip()
    pkg = name if "." in name and " " not in name else ""
    if not pkg:
        want = re.sub(r"[^a-z0-9]", "", name.lower())
        pkgs = [l.split(":", 1)[1].strip() for l in adb("shell", "pm", "list", "packages", timeout=20).splitlines() if ":" in l]
        hits = sorted((p for p in pkgs if want and want in p.replace(".", "").replace("_", "")), key=len)
        pkg = hits[0] if hits else ""
    if not pkg:
        return {"ok": False, "error": f"No installed app matches \"{name}\""}
    adb("shell", "monkey", "-p", pkg, "-c", "android.intent.category.LAUNCHER", "1")
    return {"ok": True, "result": f"Opened {pkg}"}


def adb_screenshot(_a):
    png = adb("exec-out", "screencap", "-p", binary=True, timeout=30)
    return {"ok": True, "png": base64.b64encode(png).decode()}


def adb_task(a):
    d = os.environ.get("ARTEMIS_DIR", "")
    if not d:
        return {"ok": False, "error": "Set ARTEMIS_DIR to your ARTEMIS checkout for whole tasks over adb, or use the artemis MCP server directly."}
    p = subprocess.run(["uv", "run", "artemis", "run", str(a.get("goal", "")), "--profile", "flash"], cwd=d, capture_output=True, timeout=1800)
    out = (p.stdout or b"").decode(errors="replace")[-6000:]
    return {"ok": p.returncode == 0, "result": out or (p.stderr or b"").decode(errors="replace")[-2000:]}


ADB = {"phone_screen": lambda a: adb_screen(), "phone_tap": adb_tap, "phone_type": adb_type, "phone_swipe": adb_swipe,
       "phone_key": adb_key, "phone_open_app": adb_open, "phone_screenshot": adb_screenshot, "phone_task": adb_task}


# ── routing and MCP ──────────────────────────────────────────

def route():
    want = os.environ.get("PHONE_ROUTE", "auto").lower()
    if want in ("adb", "hes"):
        return want
    return "adb" if adb_alive() else "hes"


def call(name, args):
    if name == "phone_route":
        a, h = adb_alive(), hes_alive()
        return {"ok": True, "result": f"Route now: {route()}. adb: {'connected' if a else 'no device'}. HES toolkit at {hes_url()}: {'up' if h else 'down'}."}
    if name in ("hes_core_state", "hes_core_action", "hes_memory_query", "hes_run_script", "hes_show_overlay", "hes_diagnose"):
        return hes_call(name.removeprefix("hes_"), args, timeout=300)
    if name in ("composio_accounts", "composio_search_tools", "composio_execute", "serp_search"):
        return hes_call(name, args, timeout=120)
    if name == "artemis_ocr_screen":
        return hes_call("ocr_screen", args, timeout=60)
    if name not in ADB:
        return {"ok": False, "error": f"Unknown tool {name}"}
    if route() == "adb":
        try:
            return ADB[name](args)
        except Exception as e:  # the laptop lost the phone mid-way: try HES
            if hes_alive():
                return hes_call(name.removeprefix("phone_"), args, timeout=900 if name == "phone_task" else 60)
            return {"ok": False, "error": f"adb: {e}"}
    return hes_call(name.removeprefix("phone_"), args, timeout=900 if name == "phone_task" else 60)


def content(res):
    if res.get("png"):
        return [{"type": "image", "data": res["png"], "mimeType": "image/png"}]
    text = res.get("text") or res.get("result") or res.get("error") or json.dumps(res)
    return [{"type": "text", "text": str(text)}]


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except ValueError:
            continue
        mid, method = msg.get("id"), msg.get("method", "")
        if mid is None:
            continue  # a notification
        if method == "initialize":
            result = {"protocolVersion": msg.get("params", {}).get("protocolVersion", PROTOCOL),
                      "capabilities": {"tools": {}}, "serverInfo": {"name": "hes-android", "version": "1.0.0"}}
        elif method == "tools/list":
            result = {"tools": TOOLS}
        elif method == "tools/call":
            p = msg.get("params", {})
            try:
                res = call(p.get("name", ""), p.get("arguments") or {})
            except Exception as e:
                res = {"ok": False, "error": str(e)}
            result = {"content": content(res), "isError": not res.get("ok", False)}
        elif method == "ping":
            result = {}
        else:
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": f"Unknown method {method}"}}) + "\n")
            sys.stdout.flush()
            continue
        sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": mid, "result": result}) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()
