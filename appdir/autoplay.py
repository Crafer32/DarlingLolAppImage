#!/usr/bin/env python3
"""Open League as soon as the Riot Client is signed in, without pressing Play.

The launcher already starts the Riot Client with --launch-product=league_of_legends, but under
Darling it stops at the Play button. Once the client is up and signed in ("Stay signed in"),
this asks the client's own local API to launch League, which is the request the Play button
sends. It does it once per session: closing League and going back to the Riot Client leaves the
client alone.

While League runs, the Riot Client window is minimized and taken off the taskbar, and it comes
back when League closes (RCLOL_HIDE_RIOT_CLIENT=0 leaves it alone). Its sound is muted on the host
(PulseAudio/PipeWire, through pactl) while League runs, because the client keeps playing its music
behind the game and forgets its own mute setting (RCLOL_MUTE_RIOT_CLIENT=0 leaves it alone).

When League has been closed for RCLOL_QUIT_DELAY seconds (15) and was not opened again, the Riot
Client is closed too, so the whole session ends and launchers such as Heroic see the game as
closed (RCLOL_QUIT_WITH_LEAGUE=0 keeps the client open).

Disable the launch with RCLOL_AUTOPLAY=0. Log in ~/.darling-lol/autoplay.log.
"""
import base64
import ctypes
import ctypes.util
import glob
import http.client
import json
import os
import re
import signal
import ssl
import subprocess
import sys
import time

DPREFIX = os.environ["DPREFIX"]
MLDR = os.environ["DARLING_LOL_MLDR"]
PATCHLINE = os.environ.get("RCLOL_LAUNCH_PATCHLINE", "live")
GIVE_UP = 15 * 60       # the user may take a while to sign in or the client may be patching
POLL = 3
LEAGUE = re.compile(r"/MacOS/LeagueClient(Ux)?( |$)|LeagueofLegends\.app/Contents/MacOS/")
RIOT = re.compile(r"Riot Client|RiotClientServices|RiotClientCrashHandler")
RIOT_MAIN = re.compile(r"Riot Client\.app/Contents/MacOS/Riot Client( |$)")
QUIT_DELAY = int(os.environ.get("RCLOL_QUIT_DELAY", "15"))


def log(msg):
    print(f"{time.strftime('%H:%M:%S')} darling-lol autoplay: {msg}", file=sys.stderr, flush=True)


def league_running():
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        try:
            if os.readlink(f"/proc/{pid}/exe").replace(" (deleted)", "") != MLDR:
                continue
            with open(f"/proc/{pid}/cmdline", "rb") as f:
                if LEAGUE.search(f.read().replace(b"\0", b" ").decode(errors="replace")):
                    return True
        except OSError:
            continue
    return False


def lockfile():
    """(port, password) from the Riot Client's lockfile, or None while it isn't running."""
    for path in glob.glob(os.path.join(DPREFIX, "Users/*/Library/Application Support/Riot Games/Riot Client/Config/lockfile")):
        try:
            name, pid, port, password, proto = open(path).read().strip().split(":")
            return int(port), password
        except (OSError, ValueError):
            continue
    return None


def request(port, password, method, path):
    """(status, body) from the local API. http.client speaks HTTP/1.1, which the client needs."""
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE   # the client serves a self-signed certificate on 127.0.0.1
    conn = http.client.HTTPSConnection("127.0.0.1", port, context=ctx, timeout=10)
    auth = base64.b64encode(f"riot:{password}".encode()).decode()
    try:
        conn.request(method, path, headers={"Authorization": f"Basic {auth}", "Content-Length": "0"})
        r = conn.getresponse()
        return r.status, r.read().decode(errors="replace")
    finally:
        conn.close()


class Taskbar:
    """Hide or show the Riot Client's windows through the window manager (EWMH), with Xlib."""

    class ClientMessage(ctypes.Structure):
        _fields_ = [("type", ctypes.c_int), ("serial", ctypes.c_ulong), ("send_event", ctypes.c_int),
                    ("display", ctypes.c_void_p), ("window", ctypes.c_ulong), ("message_type", ctypes.c_ulong),
                    ("format", ctypes.c_int), ("data", ctypes.c_long * 5)]

    class XEvent(ctypes.Union):
        pass

    class ClassHint(ctypes.Structure):
        _fields_ = [("res_name", ctypes.c_void_p), ("res_class", ctypes.c_void_p)]

    XEvent._fields_ = [("xclient", ClientMessage), ("pad", ctypes.c_long * 24)]

    def __init__(self):
        self.x = ctypes.CDLL(ctypes.util.find_library("X11") or "libX11.so.6")
        x = self.x
        x.XOpenDisplay.restype = ctypes.c_void_p
        x.XOpenDisplay.argtypes = [ctypes.c_char_p]
        x.XDefaultRootWindow.restype = ctypes.c_ulong
        x.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
        x.XInternAtom.restype = ctypes.c_ulong
        x.XInternAtom.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
        x.XGetWindowProperty.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_long, ctypes.c_long,
                                         ctypes.c_int, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong),
                                         ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.c_ulong),
                                         ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_void_p)]
        x.XGetClassHint.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(self.ClassHint)]
        x.XSendEvent.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int, ctypes.c_long, ctypes.POINTER(self.XEvent)]
        x.XIconifyWindow.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int]
        x.XFree.argtypes = [ctypes.c_void_p]
        x.XFlush.argtypes = [ctypes.c_void_p]
        self.dpy = x.XOpenDisplay(None)
        if not self.dpy:
            raise OSError("cannot open the X display")
        self.root = x.XDefaultRootWindow(self.dpy)
        self.atom = lambda name: x.XInternAtom(self.dpy, name.encode(), 0)

    def riot_windows(self):
        x = self.x
        typ, fmt, n, after, data = ctypes.c_ulong(), ctypes.c_int(), ctypes.c_ulong(), ctypes.c_ulong(), ctypes.c_void_p()
        if x.XGetWindowProperty(self.dpy, self.root, self.atom("_NET_CLIENT_LIST"), 0, 4096, 0, 33,  # XA_WINDOW
                                ctypes.byref(typ), ctypes.byref(fmt), ctypes.byref(n), ctypes.byref(after),
                                ctypes.byref(data)) != 0 or not data:
            return []
        wins = list(ctypes.cast(data, ctypes.POINTER(ctypes.c_ulong))[:n.value])
        x.XFree(data)
        found = []
        for w in wins:
            hint = self.ClassHint()
            if x.XGetClassHint(self.dpy, w, ctypes.byref(hint)):
                names = [ctypes.string_at(v).decode(errors="replace") if v else "" for v in (hint.res_name, hint.res_class)]
                for v in (hint.res_name, hint.res_class):
                    if v:
                        x.XFree(v)
                if any(v.lower().startswith("riot client") or v == "RiotClientServices" for v in names):
                    found.append(w)
        return found

    def send(self, w, message, *data):
        ev = self.XEvent()
        ev.xclient.type = 33   # ClientMessage
        ev.xclient.send_event = 1
        ev.xclient.window = w
        ev.xclient.message_type = self.atom(message)
        ev.xclient.format = 32
        for i, v in enumerate(data):
            ev.xclient.data[i] = v
        self.x.XSendEvent(self.dpy, self.root, 0, (1 << 20) | (1 << 19), ctypes.byref(ev))  # SubstructureRedirect|Notify

    def set_hidden(self, hidden):
        wins = self.riot_windows()
        for w in wins:
            # _NET_WM_STATE: 1 = add, 0 = remove
            self.send(w, "_NET_WM_STATE", 1 if hidden else 0,
                      self.atom("_NET_WM_STATE_SKIP_TASKBAR"), self.atom("_NET_WM_STATE_SKIP_PAGER"), 1)
            if hidden:
                self.x.XIconifyWindow(self.dpy, w, 0)
        self.x.XFlush(self.dpy)
        return len(wins)


def guest_cmdlines():
    """(pid, cmdline) of every process running under this Darling runtime."""
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        try:
            if os.readlink(f"/proc/{pid}/exe").replace(" (deleted)", "") != MLDR:
                continue
            with open(f"/proc/{pid}/cmdline", "rb") as f:
                yield int(pid), f.read().replace(b"\0", b" ").decode(errors="replace")
        except OSError:
            continue


def riot_pids():
    return {pid for pid, cmd in guest_cmdlines() if RIOT.search(cmd) and not LEAGUE.search(cmd)}


class Mixer:
    """Mute the Riot Client's sound streams on the host with pactl (PulseAudio or PipeWire).

    Darling's guests are host processes, so a stream is the Riot Client's when its owner pid
    (pipewire.sec.pid, or the pid the client reports) is one of the Riot Client processes."""

    def __init__(self):
        self.muted = set()          # sink-input indexes we muted, to unmute only those
        self.warned = False

    def streams(self):
        try:
            out = subprocess.run(["pactl", "-f", "json", "list", "sink-inputs"], capture_output=True,
                                 text=True, timeout=10)
            if out.returncode == 0:
                return [(int(i["index"]), i.get("mute", False), i.get("properties", {})) for i in json.loads(out.stdout)]
            out = subprocess.run(["pactl", "list", "sink-inputs"], capture_output=True, text=True, timeout=10)
        except (OSError, subprocess.TimeoutExpired, ValueError, KeyError) as e:
            if not self.warned:
                log(f"cannot read the sound streams (pactl): {e}")
                self.warned = True
            return []
        found, cur = [], None
        for line in out.stdout.splitlines():      # older pactl without -f json
            line = line.strip()
            m = re.match(r"Sink Input #(\d+)", line)
            if m:
                cur = [int(m.group(1)), False, {}]
                found.append(cur)
            elif cur and line.startswith("Mute:"):
                cur[1] = line.split(":", 1)[1].strip() == "yes"
            elif cur and " = " in line:
                k, v = line.split(" = ", 1)
                cur[2][k.strip()] = v.strip().strip('"')
        return [tuple(f) for f in found]

    def set_mute(self, index, mute):
        try:
            subprocess.run(["pactl", "set-sink-input-mute", str(index), "1" if mute else "0"],
                           capture_output=True, timeout=10)
        except (OSError, subprocess.TimeoutExpired):
            pass

    def mute_riot(self):
        pids = riot_pids()
        for index, muted, props in self.streams():
            owner = props.get("pipewire.sec.pid") or props.get("application.process.id")
            try:
                ours = int(owner) in pids
            except (TypeError, ValueError):
                ours = False
            if ours and not muted and index not in self.muted:
                self.set_mute(index, True)
                self.muted.add(index)
                log(f"Riot Client sound muted while League runs (stream {index})")

    def restore(self):
        live = {index for index, _, _ in self.streams()}
        for index in self.muted & live:
            self.set_mute(index, False)
        if self.muted:
            log("League closed: Riot Client sound back")
        self.muted.clear()


def quit_riot_client():
    """Close the Riot Client once League is gone, so the session (and the launcher) ends."""
    lock = lockfile()
    if lock:
        port, password = lock
        for path in ("/riot-client-lifecycle/v1/quit", "/process-control/v1/process/quit"):
            try:
                status, _ = request(port, password, "POST", path)
            except (OSError, http.client.HTTPException):
                continue
            if status in (200, 201, 202, 204):
                log(f"League closed: asked the Riot Client to quit ({path})")
                break
    for _ in range(20):
        mains = [pid for pid, cmd in guest_cmdlines() if RIOT_MAIN.search(cmd)]
        if not mains:
            log("Riot Client closed")
            return
        time.sleep(1)
    for pid in mains:                      # the API didn't close it: end the client's main process
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            pass
    log("League closed: Riot Client stopped (SIGTERM)")


def while_league_runs():
    """While League runs: keep the Riot Client off the taskbar and silent. When League has been
    closed for QUIT_DELAY seconds, close the Riot Client (or give it back, if that is turned off)."""
    bar = mixer = None
    if os.environ.get("RCLOL_HIDE_RIOT_CLIENT", "1") != "0":
        try:
            bar = Taskbar()
        except OSError as e:
            log(f"cannot hide the Riot Client: {e}")
    if os.environ.get("RCLOL_MUTE_RIOT_CLIENT", "1") != "0":
        mixer = Mixer()
    hidden = False
    while True:
        while league_running():
            if bar and not hidden and bar.set_hidden(True):
                log("Riot Client hidden from the taskbar while League runs")
                hidden = True
            if mixer:
                mixer.mute_riot()     # every round: the client may open new streams later
            time.sleep(POLL)
        gone = time.monotonic()       # League may be restarting (update, reconnect): wait a bit
        while not league_running() and time.monotonic() - gone < QUIT_DELAY:
            time.sleep(1)
        if not league_running():
            break
    if os.environ.get("RCLOL_QUIT_WITH_LEAGUE", "1") != "0":
        quit_riot_client()
        if not any(RIOT_MAIN.search(cmd) for _, cmd in guest_cmdlines()):
            return
    if hidden and bar.set_hidden(False):
        log("League closed: Riot Client back on the taskbar")
    if mixer:
        mixer.restore()


def guests_running():
    for pid in os.listdir("/proc"):
        try:
            if pid.isdigit() and os.readlink(f"/proc/{pid}/exe").replace(" (deleted)", "") == MLDR:
                return True
        except OSError:
            continue
    return False


def main():
    if os.environ.get("RCLOL_AUTOPLAY", "1") != "0":
        launch()
    # every time League runs (the first time or opened again from the Riot Client), hide and mute
    # the client, and close it when League closes
    idle = 0
    while idle < 60:
        if league_running():
            while_league_runs()
        idle = 0 if guests_running() else idle + POLL
        time.sleep(POLL)


def launch():
    started = time.monotonic()
    waiting_for = None
    while time.monotonic() - started < GIVE_UP:
        time.sleep(POLL)
        if league_running():
            return
        lock = lockfile()
        if not lock:
            continue
        port, password = lock
        if waiting_for is None:
            log("Riot Client is up (local API)")
            waiting_for = "api"
        try:
            status, _ = request(port, password, "GET", "/rso-auth/v1/authorization")
            if status != 200:
                if waiting_for != "login":
                    log("waiting for the Riot Client sign-in")
                    waiting_for = "login"
                continue
            status, body = request(port, password, "POST",
                                   f"/product-launcher/v1/products/league_of_legends/patchlines/{PATCHLINE}")
        except (OSError, http.client.HTTPException):
            continue            # the client is still starting (or restarting after an update)
        if status in (200, 201, 204) or "already_launched" in body:
            log(f"asked the Riot Client to launch League ({status})")
            # wait for it to show up; if it doesn't (the client was patching it), ask again
            for _ in range(60):
                time.sleep(2)
                if league_running():
                    log("League is running")
                    return
            continue
        if waiting_for != body:
            log(f"launch refused ({status}): {body[:200]}")
            waiting_for = body
    log("gave up: League did not start")


if __name__ == "__main__":
    main()
