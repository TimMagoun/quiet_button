#!/usr/bin/env python3
"""Read-only AX probe for the Zoom toolbar/focus freeze investigation.

ISSUE.md experiments E1 (focus x hover factorial) and E2 (retained-vs-fresh
element comparison). Walks the ENTIRE Zoom application AX tree on every poll,
records every node with role/subrole/identifier/title/description/help/value/
enabled/focused/main/selected/position/size + path + element pointer, plus
per-snapshot frontmost app and mouse location. Optional --retain latches the
first-seen audio button + tab group (CFRetain) and re-reads those retained
refs every poll (the E2 zombie test).

READ-ONLY: only AXUIElementCopyAttributeValue / GetPid / SetMessagingTimeout
reads. Never AXPress, never keystrokes, never HID. User performs all Zoom UI
interaction. Same bounds as the A/B investigation (ISSUE.md section 6/7).

Privacy (ISSUE.md section 7): the tab-group description and any string equal
to the user's display name (self-view button) are REDACTED in stored output
to {len, tail classification} only. The name exists only in this process's
memory during a run; it is never written to disk or stdout.

Run:  uv run python capture/zoom-toolbar-focus-freeze-2026-12-25/axprobe.py \
          --seconds 240 --out capture/.../probe-e1.jsonl
One-shot: --seconds 0
"""
import argparse
import ctypes
import json
import os
import signal
import subprocess
import sys
import time
from datetime import datetime, timezone

AS = ctypes.CDLL("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")
CF = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
CG = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
OBJC = ctypes.CDLL("/usr/lib/libobjc.A.dylib")

KCF_STRING_ENCODING_UTF8 = 0x08000100


def now_iso():
    return datetime.now(timezone.utc).isoformat()


# ------------------------------------------------------------------ CF helpers
CF.CFStringCreateWithCString.restype = ctypes.c_void_p
CF.CFStringCreateWithCString.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_uint32]
CF.CFRelease.argtypes = [ctypes.c_void_p]
CF.CFRetain.restype = ctypes.c_void_p
CF.CFRetain.argtypes = [ctypes.c_void_p]
CF.CFStringGetLength.restype = ctypes.c_long
CF.CFStringGetLength.argtypes = [ctypes.c_void_p]
CF.CFStringGetMaximumSizeForEncoding.restype = ctypes.c_long
CF.CFStringGetMaximumSizeForEncoding.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
CF.CFStringGetCString.restype = ctypes.c_bool
CF.CFStringGetCString.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_long, ctypes.c_uint32]
CF.CFArrayGetCount.restype = ctypes.c_long
CF.CFArrayGetCount.argtypes = [ctypes.c_void_p]
CF.CFArrayGetValueAtIndex.restype = ctypes.c_void_p
CF.CFArrayGetValueAtIndex.argtypes = [ctypes.c_void_p, ctypes.c_long]
CF.CFGetTypeID.restype = ctypes.c_ulong
CF.CFGetTypeID.argtypes = [ctypes.c_void_p]
CF.CFBooleanGetValue.restype = ctypes.c_bool
CF.CFBooleanGetValue.argtypes = [ctypes.c_void_p]
CF.CFCopyDescription.restype = ctypes.c_void_p
CF.CFCopyDescription.argtypes = [ctypes.c_void_p]


def _cfstr(s):
    return CF.CFStringCreateWithCString(None, s.encode("utf-8"), KCF_STRING_ENCODING_UTF8)


def _cfstr_to_py(p):
    if not p:
        return None
    n = CF.CFStringGetLength(p)
    cap = CF.CFStringGetMaximumSizeForEncoding(n, KCF_STRING_ENCODING_UTF8) + 1
    if cap <= 1:
        return ""
    buf = ctypes.create_string_buffer(cap)
    if CF.CFStringGetCString(p, buf, cap, KCF_STRING_ENCODING_UTF8):
        return buf.value.decode("utf-8", "replace")
    return None


def _type_ids():
    return {
        "bool": CF.CFBooleanGetTypeID(),
        "str": CF.CFStringGetTypeID(),
        "num": CF.CFNumberGetTypeID(),
    }


CF.CFBooleanGetTypeID.restype = ctypes.c_ulong
CF.CFStringGetTypeID.restype = ctypes.c_ulong
CF.CFNumberGetTypeID.restype = ctypes.c_ulong
TYPES = _type_ids()


# --------------------------------------------------------------------- AX core
AS.AXIsProcessTrustedWithOptions.restype = ctypes.c_bool
AS.AXIsProcessTrustedWithOptions.argtypes = [ctypes.c_void_p]
AS.AXUIElementCreateApplication.restype = ctypes.c_void_p
AS.AXUIElementCreateApplication.argtypes = [ctypes.c_int]
AS.AXUIElementCopyAttributeValue.restype = ctypes.c_int32
AS.AXUIElementCopyAttributeValue.argtypes = [ctypes.c_void_p, ctypes.c_void_p,
                                             ctypes.POINTER(ctypes.c_void_p)]
AS.AXUIElementGetPid.restype = ctypes.c_int32
AS.AXUIElementGetPid.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_int)]
AS.AXUIElementSetMessagingTimeout.restype = ctypes.c_int32
AS.AXUIElementSetMessagingTimeout.argtypes = [ctypes.c_void_p, ctypes.c_float]
AS.AXValueGetType.restype = ctypes.c_int32
AS.AXValueGetType.argtypes = [ctypes.c_void_p]
AS.AXValueGetValue.restype = ctypes.c_bool
AS.AXValueGetValue.argtypes = [ctypes.c_void_p, ctypes.c_int32, ctypes.c_void_p]


class CGPoint(ctypes.Structure):
    _fields_ = [("x", ctypes.c_double), ("y", ctypes.c_double)]


class CGSize(ctypes.Structure):
    _fields_ = [("w", ctypes.c_double), ("h", ctypes.c_double)]


AXERR_OK = 0


def ax_copy(el, attr):
    name = _cfstr(attr)
    out = ctypes.c_void_p(None)
    err = AS.AXUIElementCopyAttributeValue(el, name, ctypes.byref(out))
    CF.CFRelease(name)
    return err, out.value


def ax_str(el, attr):
    err, v = ax_copy(el, attr)
    if err != AXERR_OK or not v:
        return None, err
    s = _cfstr_to_py(v)
    CF.CFRelease(v)
    return s, AXERR_OK


def ax_bool(el, attr):
    err, v = ax_copy(el, attr)
    if err != AXERR_OK or not v:
        return None, err
    val = bool(CF.CFBooleanGetValue(v)) if CF.CFGetTypeID(v) == TYPES["bool"] else None
    CF.CFRelease(v)
    return val, AXERR_OK


def ax_point(el, attr):
    err, v = ax_copy(el, attr)
    if err != AXERR_OK or not v:
        return None, err
    out = None
    t = AS.AXValueGetType(v)
    if t == 1:  # kAXValueCGPointType
        pt = CGPoint()
        if AS.AXValueGetValue(v, t, ctypes.byref(pt)):
            out = [round(pt.x, 1), round(pt.y, 1)]
    elif t == 2:  # kAXValueCGSizeType
        sz = CGSize()
        if AS.AXValueGetValue(v, t, ctypes.byref(sz)):
            out = [round(sz.w, 1), round(sz.h, 1)]
    else:
        d = CF.CFCopyDescription(v)
        out = {"axvalue_type": t, "desc": (_cfstr_to_py(d) or "")[:120] if d else None}
        if d:
            CF.CFRelease(d)
    CF.CFRelease(v)
    return out, AXERR_OK


def ax_value(el, attr):
    """Typed AXValue: bool / string / number-description / None."""
    err, v = ax_copy(el, attr)
    if err != AXERR_OK or not v:
        return None, err
    tid = CF.CFGetTypeID(v)
    if tid == TYPES["bool"]:
        val = bool(CF.CFBooleanGetValue(v))
    elif tid == TYPES["str"]:
        val = _cfstr_to_py(v)
    elif tid == TYPES["num"]:
        d = CF.CFCopyDescription(v)
        val = {"number": (_cfstr_to_py(d) or "")[:80] if d else None}
        if d:
            CF.CFRelease(d)
    else:
        d = CF.CFCopyDescription(v)
        val = {"cf_type": tid, "desc": (_cfstr_to_py(d) or "")[:160] if d else None}
        if d:
            CF.CFRelease(d)
    CF.CFRelease(v)
    return val, AXERR_OK


def ax_children_retained(el, attr="AXChildren"):
    err, v = ax_copy(el, attr)
    if err != AXERR_OK or not v:
        return [], err
    items = [CF.CFRetain(CF.CFArrayGetValueAtIndex(v, i)) for i in range(CF.CFArrayGetCount(v))]
    CF.CFRelease(v)
    return items, AXERR_OK


def ax_pid(el):
    pid = ctypes.c_int(0)
    err = AS.AXUIElementGetPid(el, ctypes.byref(pid))
    return (pid.value if err == AXERR_OK else None), err


# --------------------------------------------------------------- frontmost/mouse
OBJC.objc_getClass.restype = ctypes.c_void_p
OBJC.objc_getClass.argtypes = [ctypes.c_char_p]
OBJC.sel_registerName.restype = ctypes.c_void_p
OBJC.sel_registerName.argtypes = [ctypes.c_char_p]
OBJC.objc_msgSend.restype = ctypes.c_void_p
OBJC.objc_msgSend.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
_WS = None
_SELS = {}


def _objc_frontmost():
    global _WS
    try:
        if _WS is None:
            cls = OBJC.objc_getClass(b"NSWorkspace")
            for nm in (b"sharedWorkspace", b"frontmostApplication", b"localizedName", b"bundleIdentifier"):
                _SELS[nm] = OBJC.sel_registerName(nm)
            _WS = OBJC.objc_msgSend(cls, _SELS[b"sharedWorkspace"])
        app = OBJC.objc_msgSend(_WS, _SELS[b"frontmostApplication"])
        if not app:
            return None
        name = _cfstr_to_py(OBJC.objc_msgSend(app, _SELS[b"localizedName"]))
        bundle = _cfstr_to_py(OBJC.objc_msgSend(app, _SELS[b"bundleIdentifier"]))
        return {"name": name, "bundle": bundle}
    except Exception as e:
        return {"error": repr(e)}


CG.CGEventCreate.restype = ctypes.c_void_p
CG.CGEventCreate.argtypes = [ctypes.c_void_p]
CG.CGEventGetLocation.restype = CGPoint
CG.CGEventGetLocation.argtypes = [ctypes.c_void_p]


def _mouse_xy():
    try:
        ev = CG.CGEventCreate(None)
        if not ev:
            return None
        pt = CG.CGEventGetLocation(ev)
        CF.CFRelease(ev)
        return [round(pt.x, 1), round(pt.y, 1)]
    except Exception as e:
        return {"error": repr(e)}


def find_zoom_pid():
    r = subprocess.run(["pgrep", "-f", "zoom.us.app/Contents/MacOS/zoom"],
                       capture_output=True, text=True)
    for line in r.stdout.split():
        try:
            return int(line)
        except ValueError:
            continue
    return None


# ------------------------------------------------------------------ redaction
def tab_tail(desc):
    """Exact-segment classification of a tab-group description. Mirrors
    the daemon's ZoomSignals.tabGroupMuted: split on ",", trim+lowercase
    each segment, accept only segments EXACTLY equal to a known audio
    phrase. Position-independent (full window: phrase is the last segment;
    mini-player: `..., Computer audio muted, Video off` — phrase is
    second-to-last). All matching segments must agree; conflicts ⇒
    (None, None). Returns ('muted'|'unmuted'|None, name_prefix_or_None)
    where name_prefix is the first segment's text (for redaction only —
    never written to disk by callers)."""
    if not desc:
        return None, None
    segments = [s.strip() for s in desc.split(",")]
    found = None
    for seg in segments:
        phrase = seg.lower()
        if phrase == "computer audio muted":
            value = "muted"
        elif phrase == "computer audio unmuted":
            value = "unmuted"
        else:
            continue
        if found is not None and found != value:
            return None, None  # conflicting segments: fail closed
        found = value
    if found is None:
        return None, None
    name = segments[0].strip() or None if segments else None
    return found, name


def redact_value(v, self_name):
    if self_name and isinstance(v, str) and v == self_name:
        return "<self-name len=%d>" % len(v)
    return v


# ------------------------------------------------------------------------ walk
BUTTON_ROLES = {"AXButton", "AXCheckBox", "AXPopUpButton", "AXRadioButton", "AXMenuButton"}


def read_node(el):
    role, _ = ax_str(el, "AXRole")
    subrole, _ = ax_str(el, "AXSubrole")
    ident, _ = ax_str(el, "AXIdentifier")
    title, _ = ax_str(el, "AXTitle")
    desc, _ = ax_str(el, "AXDescription")
    help_, _ = ax_str(el, "AXHelp")
    value, _ = ax_value(el, "AXValue")
    enabled, _ = ax_bool(el, "AXEnabled")
    focused, _ = ax_bool(el, "AXFocused")
    main, _ = ax_bool(el, "AXMain")
    selected, _ = ax_bool(el, "AXSelected")
    pos, _ = ax_point(el, "AXPosition")
    size, _ = ax_point(el, "AXSize")
    return {
        "ptr": int(el), "role": role, "subrole": subrole, "identifier": ident,
        "title": title, "desc": desc, "help": help_, "value": value,
        "enabled": enabled, "focused": focused, "main": main, "selected": selected,
        "position": pos, "size": size,
    }


def walk_tree(root_el, max_nodes, max_depth):
    """DFS whole tree. Returns (nodes, n_truncated). Nodes are flat with
    depth/path; strings RAW in memory (redaction applied by caller)."""
    nodes = []
    state = {"truncated": 0}

    def rec(el, depth, path):
        if len(nodes) >= max_nodes:
            state["truncated"] += 1
            return
        node = read_node(el)
        node["depth"] = depth
        node["path"] = path
        kids, _ = ax_children_retained(el)
        node["n_children"] = len(kids)
        nodes.append(node)
        if depth < max_depth:
            for i, k in enumerate(kids):
                rec(k, depth + 1, path + [i])
        for k in kids:
            CF.CFRelease(k)

    rec(root_el, 0, [])
    return nodes, state["truncated"]


def sanitize_nodes(nodes):
    """Apply privacy redaction + find tab tail / self name. Mutates copies:
    returns (clean_nodes, self_name_len_or_None)."""
    self_name = None
    tab_tail_kind = None
    for n in nodes:
        if n["role"] == "AXTabGroup" and n.get("desc"):
            kind, name = tab_tail(n["desc"])
            if kind:
                tab_tail_kind = kind
                self_name = name
    clean = []
    for n in nodes:
        c = dict(n)
        for f in ("title", "help", "desc"):
            if isinstance(c.get(f), str):
                c[f] = redact_value(c[f], self_name)
        if isinstance(c.get("value"), str):
            c["value"] = redact_value(c["value"], self_name)
        if c["role"] == "AXTabGroup" and isinstance(c.get("desc"), str) and "Computer audio" in c["desc"]:
            kind, _ = tab_tail(c["desc"])
            c["desc"] = {"redacted_len": len(c["desc"]), "tail": kind}
        clean.append(c)
    return clean, (len(self_name) if self_name else None), tab_tail_kind


def is_audio_button(n):
    # n is post-redaction: tab-group desc is a dict; guard non-strings.
    d = n.get("desc")
    desc_l = d.lower() if isinstance(d, str) else ""
    return bool(n.get("identifier") == "audio" or
                (n["role"] in BUTTON_ROLES and "my audio" in desc_l))


def read_retained(el, self_name):
    """E2 read of a retained ref: attrs + parent chain + window. Errors are
    recorded verbatim (H2 teardown-style discriminator)."""
    out = {"ptr": int(el)}
    pid, perr = ax_pid(el)
    out["pid"], out["pid_err"] = pid, perr
    node = read_node(el)
    kind, _ = tab_tail(node.get("desc") or "")
    if kind and node["role"] == "AXTabGroup":
        node["desc"] = {"redacted_len": len(node["desc"]), "tail": kind}
    else:
        for f in ("title", "desc", "help"):
            if isinstance(node.get(f), str):
                node[f] = redact_value(node[f], self_name)
        if isinstance(node.get("value"), str):
            node["value"] = redact_value(node["value"], self_name)
    out.update({k: node[k] for k in ("role", "subrole", "identifier", "title", "desc",
                                     "help", "value", "enabled", "focused",
                                     "position", "size")})
    for attr, key in (("AXParent", "parent"), ("AXWindow", "window")):
        err, v = ax_copy(el, attr)
        if err != AXERR_OK or not v:
            out[key] = {"err": err}
            continue
        p_role, _ = ax_str(v, "AXRole")
        p_id, _ = ax_str(v, "AXIdentifier")
        p_title, _ = ax_str(v, "AXTitle")
        p_desc, _ = ax_str(v, "AXDescription")
        p_title = redact_value(p_title, self_name)
        p_desc = redact_value(p_desc, self_name)
        p_pos, _ = ax_point(v, "AXPosition")
        p_size, _ = ax_point(v, "AXSize")
        out[key] = {"ptr": int(v), "role": p_role, "identifier": p_id, "title": p_title,
                    "desc": ({"redacted_len": len(p_desc), "tail": tab_tail(p_desc)[0]}
                             if p_desc and "Computer audio" in p_desc else p_desc),
                    "position": p_pos, "size": p_size}
        CF.CFRelease(v)
    return out


def fingerprint(n):
    return [n.get("role"), n.get("identifier"), n.get("position"), n.get("size")]


# ------------------------------------------------------------------------ main
def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--seconds", type=float, default=240, help="0 = one snapshot")
    ap.add_argument("--interval", type=float, default=0.25)
    ap.add_argument("--out", required=True)
    ap.add_argument("--retain", action="store_true", help="E2: retain first audio button + tab")
    ap.add_argument("--max-nodes", type=int, default=4000)
    ap.add_argument("--max-depth", type=int, default=30)
    ap.add_argument("--marker-file")
    ap.add_argument("--stop-file")
    ap.add_argument("--zoom-pid", type=int, default=None)
    ap.add_argument("--daemon-log", default=os.path.expanduser("~/Library/Logs/MuteMeDaemon/daemon.jsonl"))
    args = ap.parse_args()

    trusted = bool(AS.AXIsProcessTrustedWithOptions(None))
    print(f"AX trusted={trusted}", flush=True)
    if not trusted:
        print("RESULT: Accessibility NOT granted to this Python. Grant in System "
              "Settings > Privacy & Security > Accessibility, then re-run.", flush=True)
        return 3

    zoom_pid = args.zoom_pid or find_zoom_pid()
    if zoom_pid is None:
        print("RESULT: Zoom main process not running.", flush=True)
        return 4

    stop = {"flag": False}

    def _sig(*_a):
        stop["flag"] = True

    signal.signal(signal.SIGINT, _sig)
    signal.signal(signal.SIGTERM, _sig)

    retained = {}  # kind -> el (owned)
    retained_at = {}
    marker_off = 0

    out_f = open(args.out, "a", buffering=1)

    def emit(obj):
        out_f.write(json.dumps(obj) + "\n")

    daemon_lines = None
    try:
        with open(args.daemon_log) as f:
            daemon_lines = sum(1 for _ in f)
    except OSError:
        pass

    emit({"kind": "header", "ts": now_iso(), "zoom_pid": zoom_pid,
          "daemon_log_lines_at_start": daemon_lines, "args": {
              "seconds": args.seconds, "interval": args.interval,
              "retain": args.retain, "max_nodes": args.max_nodes}})
    print(f"probe start zoom_pid={zoom_pid} daemon_log_lines={daemon_lines} "
          f"out={args.out}", flush=True)

    deadline = (time.monotonic() + args.seconds) if args.seconds > 0 else None
    seq = 0
    try:
        while not stop["flag"]:
            if args.stop_file and os.path.exists(args.stop_file):
                print("stop-file seen; exiting", flush=True)
                break
            if deadline is not None and time.monotonic() >= deadline:
                break
            t0 = time.monotonic()
            ts = now_iso()

            if args.marker_file and os.path.exists(args.marker_file):
                try:
                    with open(args.marker_file, "rb") as mf:
                        mf.seek(marker_off)
                        chunk = mf.read()
                        marker_off = mf.tell()
                    for line in chunk.decode("utf-8", "replace").splitlines():
                        if line.strip():
                            emit({"kind": "marker", "ts": ts, "text": line.strip()})
                            print(f"  MARKER: {line.strip()}", flush=True)
                except OSError:
                    pass

            root = AS.AXUIElementCreateApplication(zoom_pid)
            if not root:
                emit({"kind": "snapshot", "ts": ts, "seq": seq, "error": "no app element"})
                seq += 1
                time.sleep(args.interval)
                continue
            AS.AXUIElementSetMessagingTimeout(root, 1.0)
            walk_ms0 = time.monotonic()
            raw_nodes, truncated = walk_tree(root, args.max_nodes, args.max_depth)
            walk_ms = round((time.monotonic() - walk_ms0) * 1000, 1)
            CF.CFRelease(root)

            clean, self_name_len, tab_kind = sanitize_nodes(raw_nodes)
            # self name (memory only) needed for retained redaction
            self_name = None
            for n in raw_nodes:
                if n["role"] == "AXTabGroup" and n.get("desc"):
                    k, nm = tab_tail(n["desc"])
                    if k:
                        self_name = nm
                        break

            windows = [{"title": n["title"],
                        "main": n["main"], "focused": n["focused"],
                        "position": n["position"], "size": n["size"], "ptr": n["ptr"]}
                       for n in clean if n["role"] == "AXWindow"]
            buttons = [{"ptr": n["ptr"], "depth": n["depth"], "path": n["path"],
                        "role": n["role"], "identifier": n["identifier"],
                        "title": n["title"], "desc": n["desc"], "value": n["value"],
                        "enabled": n["enabled"], "focused": n["focused"],
                        "selected": n["selected"], "position": n["position"],
                        "size": n["size"]}
                       for n in clean if n["role"] in BUTTON_ROLES]
            audio_nodes = [n for n in clean if is_audio_button(n)]

            # E2: latch retained refs on first sight (fresh element objects
            # from THIS walk are re-owned here via CFRetain on pointer; the
            # walk already released its copies, so re-acquire via a fresh
            # targeted walk is complex -- instead retain during walk next
            # snapshot using stored pointers is unsafe. Correct approach:
            # if not yet retained and candidate exists in this snapshot, do
            # one immediate mini-walk to re-acquire + retain.)
            if args.retain:
                want_btn = ("button" not in retained) and bool(audio_nodes)
                want_tab = ("tab" not in retained) and tab_kind is not None
                if want_btn or want_tab:
                    root2 = AS.AXUIElementCreateApplication(zoom_pid)
                    if root2:
                        AS.AXUIElementSetMessagingTimeout(root2, 1.0)
                        nodes2, _ = walk_tree(root2, args.max_nodes, args.max_depth)
                        CF.CFRelease(root2)
                        # re-walk with retained acquisition: walk_tree released
                        # children; pointers in nodes2 are dead. So redo a
                        # retaining walk inline here:
                        root3 = AS.AXUIElementCreateApplication(zoom_pid)
                        if root3:
                            AS.AXUIElementSetMessagingTimeout(root3, 1.0)
                            got = {}

                            def rec3(el, depth):
                                if ("button" in got and "tab" in got) or depth > args.max_depth:
                                    return
                                r = read_node(el)
                                if want_btn and "button" not in got and (
                                        r["identifier"] == "audio" or
                                        (r["role"] in BUTTON_ROLES and
                                         "my audio" in (r["desc"] or "").lower())):
                                    got["button"] = CF.CFRetain(el)
                                if want_tab and "tab" not in got and r["role"] == "AXTabGroup":
                                    tk, _ = tab_tail(r["desc"] or "")
                                    if tk:
                                        got["tab"] = CF.CFRetain(el)
                                kids, _ = ax_children_retained(el)
                                for k in kids:
                                    rec3(k, depth + 1)
                                for k in kids:
                                    CF.CFRelease(k)

                            rec3(root3, 0)
                            CF.CFRelease(root3)
                            for kind in ("button", "tab"):
                                if kind in got and kind not in retained:
                                    retained[kind] = got[kind]
                                    retained_at[kind] = ts
                                    print(f"  RETAINED {kind} ptr={int(got[kind])} at {ts}", flush=True)
                                elif kind in got:
                                    CF.CFRelease(got[kind])

            retained_reads = {}
            for kind, el in retained.items():
                retained_reads[kind] = read_retained(el, self_name)
            # retained-vs-fresh: is retained fingerprint present in fresh tree?
            fresh_fps = [fingerprint(n) for n in clean]
            for kind, rr in retained_reads.items():
                fp = [rr.get("role"), rr.get("identifier"), rr.get("position"), rr.get("size")]
                rr["fingerprint_in_fresh_tree"] = fp in fresh_fps
                rr["retained_at"] = retained_at.get(kind)

            snap = {
                "kind": "snapshot", "ts": ts, "seq": seq,
                "frontmost": _objc_frontmost(), "mouse": _mouse_xy(),
                "zoom_pid": zoom_pid, "walk_ms": walk_ms,
                "n_nodes": len(clean), "n_truncated": truncated,
                "windows": windows,
                "summary": {
                    "tab_tail": tab_kind,
                    "self_name_len": self_name_len,
                    "n_buttons": len(buttons),
                    "buttons": buttons,
                    "audio_present": bool(audio_nodes),
                    "audio_nodes": [{"ptr": n["ptr"], "identifier": n["identifier"],
                                     "desc": n["desc"], "position": n["position"],
                                     "size": n["size"], "enabled": n["enabled"],
                                     "depth": n["depth"], "path": n["path"]}
                                    for n in audio_nodes],
                },
                "tree": clean,
                "retained": retained_reads or None,
            }
            emit(snap)

            audio_desc = "absent"
            if audio_nodes:
                a0 = audio_nodes[0]
                audio_desc = f"id={a0.get('identifier')!r} desc={a0.get('desc')!r}"
            ret_desc = "-"
            if "button" in retained_reads:
                rb = retained_reads["button"]
                ret_desc = f"desc={rb.get('desc')!r} inTree={rb.get('fingerprint_in_fresh_tree')}"
            fm = (snap["frontmost"] or {}).get("name") if isinstance(snap["frontmost"], dict) else "?"
            print(f"{ts[11:23]} seq={seq} tab={tab_kind} audio[{audio_desc}] "
                  f"retained[{ret_desc}] btn={len(buttons)} nodes={len(clean)} "
                  f"front={fm} mouse={snap['mouse']} walk={walk_ms}ms", flush=True)

            seq += 1
            if deadline is not None and time.monotonic() >= deadline:
                break
            if args.seconds == 0:
                break
            elapsed = time.monotonic() - t0
            time.sleep(max(0.02, args.interval - elapsed))
    finally:
        for el in retained.values():
            try:
                CF.CFRelease(el)
            except Exception:
                pass
        emit({"kind": "end", "ts": now_iso(), "snapshots": seq})
        out_f.close()
    print(f"probe done snapshots={seq}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
