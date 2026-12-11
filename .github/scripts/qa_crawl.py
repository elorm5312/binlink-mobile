"""Press every button the app shows, screen by screen, and report what happens.

  python3 qa_crawl.py <package> <out-dir> [max-depth]

Expects the app to be installed and already signed in. Starting from the home
screen it finds the tabs, then on every screen it presses each button once:
  - a new screen      -> explored too (up to max-depth screens deep)
  - an error message  -> reported
  - a crash / ANR     -> reported (from logcat)
  - left the app      -> reported (expected for phone/maps/web links)
  - nothing visible   -> reported as "no visible change"
Every press is replayed from a fresh app start, so one bad button cannot spoil
the rest. Buttons that change real data (sign out, delete, pay, withdraw, book,
accept, go online...) are never pressed.
"""
import json, os, re, subprocess, sys, time, xml.etree.ElementTree as ET

PKG, OUT = sys.argv[1], sys.argv[2]
MAX_DEPTH = int(sys.argv[3]) if len(sys.argv) > 3 else 3
ACT = "com.binlink.binlink_mobile.MainActivity"
os.makedirs(OUT, exist_ok=True)
DANGER = re.compile(
    r"sign ?out|log ?out|delete|deactivate|withdraw|request withdrawal|\bpay\b|pay now|top ?up|"
    r"confirm|go online|go offline|cancel (booking|pickup|request)|book( now| pickup)?$|"
    r"request now|place (order|booking)|submit|accept|decline|reject|complete pickup|"
    r"mark .*(collected|complete)|start (trip|route)|arrived|sos|emergency|report|"
    r"save( settings| privacy settings| changes)?$|change photo|upload|send$", re.I)
ERR = re.compile(r"went wrong|error|failed|exception|denied|not found|\bnull\b|undefined|timed? ?out|"
                 r"could not|couldn't|unable|invalid|unauthori[sz]ed|forbidden|no internet", re.I)
results, seen_screens = [], set()


def adb(*a, timeout=40):
    try:
        return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=timeout).stdout
    except subprocess.TimeoutExpired:
        return ""


def dump():
    for _ in range(4):
        x = adb("exec-out", "uiautomator", "dump", "/dev/tty")
        i = x.find("<?xml")
        if i >= 0:
            try:
                return ET.fromstring(x[i:x.rfind(">") + 1])
            except ET.ParseError:
                pass
        time.sleep(1.5)
    return None


def top():
    m = re.search(r"topResumedActivity=.*? (\S+)/", adb("shell", "dumpsys", "activity", "activities"))
    return m.group(1) if m else "?"


def desc(n):
    return (n.get("content-desc") or n.get("text") or "").strip()


def label(n):
    t = desc(n)
    if not t:
        for c in n.iter():
            t = desc(c)
            if t:
                break
    return t


def texts(root):
    out = []
    if root is not None:
        for n in root.iter():
            t = desc(n)
            if t and t not in out:
                out.append(t)
    return out


def sig(root):
    # The screen's identity: its first few labels, minus live numbers (clock, speed, money)
    return "|".join(re.sub(r"[\d.,:]+", "#", t) for t in texts(root)[:8])


def clickables(root):
    items = []
    for n in root.iter():
        if n.get("clickable") == "true" and n.get("enabled") == "true":
            b = list(map(int, re.findall(r"\d+", n.get("bounds", ""))))
            if len(b) == 4 and b[2] - b[0] > 10 and b[3] - b[1] > 10:
                items.append({"label": label(n), "x": (b[0] + b[2]) // 2, "y": (b[1] + b[3]) // 2,
                              "edit": n.get("class", "").endswith("EditText")})
    return items


def shot(name):
    with open(os.path.join(OUT, name), "wb") as f:
        f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True).stdout)


def tap_step(step):
    """A path step is a label (tap the element with exactly that label) or [x, y]."""
    if isinstance(step, list):
        adb("shell", "input", "tap", str(step[0]), str(step[1]))
        time.sleep(3)
        return True
    for attempt in range(3):
        r = dump()
        if r is not None:
            for n in r.iter():
                if n.get("clickable") == "true" and label(n) == step:
                    b = list(map(int, re.findall(r"\d+", n.get("bounds"))))
                    adb("shell", "input", "tap", str((b[0] + b[2]) // 2), str((b[1] + b[3]) // 2))
                    time.sleep(3)
                    return True
        adb("shell", "input", "swipe", "540", "1500", "540", "700", "400")  # it may be further down
        time.sleep(1.5)
    return False


def dismiss_system_dialogs():
    """Close Android's own "X isn't responding" pop-ups (slow CI emulators)."""
    for _ in range(3):
        r = dump()
        if r is None or not any("isn't responding" in desc(n) for n in r.iter()):
            return
        for n in r.iter():
            if desc(n) == "Wait":
                b = list(map(int, re.findall(r"\d+", n.get("bounds"))))
                adb("shell", "input", "tap", str((b[0] + b[2]) // 2), str((b[1] + b[3]) // 2))
                time.sleep(3)
                break


def home():
    dismiss_system_dialogs()
    adb("shell", "am", "force-stop", PKG)
    adb("shell", "am", "start", "-n", f"{PKG}/{ACT}")
    for _ in range(20):
        time.sleep(2)
        r = dump()
        if r is not None and any(re.fullmatch(r"(\w+)\n\1", desc(n)) for n in r.iter()):
            time.sleep(2)  # let lists load
            return True
    return False


def goto(path):
    home()
    for s in path:
        if not tap_step(s):
            return False
    time.sleep(1)
    return True


def is_tab(lbl):
    return bool(re.fullmatch(r"(\w+)\n\1", lbl))


def explore(path, depth):
    if not goto(path):
        results.append({"path": path, "button": None, "status": "!!", "what": "could not open this screen"})
        return
    base = dump()
    key = sig(base)
    if key in seen_screens:
        return
    seen_screens.add(key)
    title = (texts(base) or ["?"])[0][:50]
    name = " > ".join(p if isinstance(p, str) else "icon@%d,%d" % tuple(p) for p in path) or "Home"
    print(f"\n### {name}  [{title}]", flush=True)
    base_texts = set(texts(base))
    children = []
    items = clickables(base)
    for idx, it in enumerate(items):
        lbl = it["label"]
        if is_tab(lbl) and path:          # tabs are explored from the home screen only
            continue
        if DANGER.search(lbl):
            print(f"  -- skipped (changes real data): {lbl[:60]}", flush=True)
            results.append({"path": name, "button": lbl, "status": "skip", "what": "changes real data"})
            continue
        if idx and not goto(path):
            break
        dismiss_system_dialogs()
        adb("logcat", "-c")
        adb("shell", "input", "tap", str(it["x"]), str(it["y"]))
        time.sleep(4)
        now, t = dump(), top()
        log = adb("logcat", "-d", "AndroidRuntime:E", "flutter:E", "ActivityManager:E", "*:S")
        new_texts = texts(now)
        issues = []
        if any(k in log for k in ("FATAL EXCEPTION", "Unhandled Exception", "ANR in")) and PKG in log + t:
            issues.append("CRASH: " + " / ".join(l.strip() for l in log.splitlines()
                                                 if "Exception" in l or "ANR" in l)[:200])
        errs = [w for w in new_texts if ERR.search(w) and w not in base_texts]
        if errs:
            issues.append("ERROR TEXT: " + " / ".join(errs)[:200])
        if t != PKG:
            what = f"opened another app ({t})"
        elif sig(now) != key:
            what = "-> " + ((new_texts or ["?"])[0][:60]).replace("\n", " ")
            step = lbl if lbl and not it["edit"] else [it["x"], it["y"]]
            if not it["edit"] and ((is_tab(lbl) and not path) or (not is_tab(lbl) and depth < MAX_DEPTH)):
                children.append(path + [step])
        else:
            what = "no visible change"
        pic = f"{len(results):04d}.png"
        shot(pic)
        status = "!!" if issues else "ok"
        results.append({"path": name, "button": lbl or f"(icon at {it['x']},{it['y']})",
                        "status": status, "what": what, "issues": issues, "shot": pic})
        print(f"  {status} {(lbl or '(icon %d,%d)' % (it['x'], it['y']))[:55].replace(chr(10), ' '):55s} {what}"
              + ("   <<< " + "; ".join(issues) if issues else ""), flush=True)
    for c in children:
        explore(c, depth + 1)


if __name__ == "__main__":
    start = time.time()
    explore([], 0)
    json.dump(results, open(os.path.join(OUT, "results.json"), "w"), indent=1)
    bad = [r for r in results if r["status"] == "!!"]
    dead = [r for r in results if r.get("what") == "no visible change"]
    print(f"\n==== {PKG}: {len(results)} buttons, {len(seen_screens)} screens, "
          f"{len(bad)} problems, {len(dead)} with no visible change, {int(time.time() - start)}s")
    for r in bad:
        print(f"  PROBLEM  {r['path']} :: {r['button'][:60]} :: {'; '.join(r.get('issues', [])) or r['what']}")
