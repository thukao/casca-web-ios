"""Opens an app kept in a draft release in the iPhone simulator, and brings back what it reported.

The draft has `app.zip`: `Payload/<Name>.app` made for the simulator, and optionally `media/` with
files for the phone's gallery. The page writes a report through the shell; when the report names a
new `shot`, the screen is photographed (one called `away-...` also sends the phone to another app and
back; `lost-...` ends the process that plays the page's media, as a phone short of memory does) and
`ack/<shot>.txt` appears next to the page. Everything
goes to `out/`; nothing about the app is printed, because the log of a public repository is public.

SPDX-License-Identifier: MIT
"""
import json
import pathlib
import plistlib
import subprocess
import sys
import time

MEDIA = r"com\.apple\.WebKit\.GPU|GPUExtension"
# What the system was told about the page's sound.
SOUND = '(subsystem == "com.apple.WebKit" OR subsystem == "com.apple.avfaudio" OR subsystem == "com.apple.coreaudio" OR subsystem == "com.apple.coremedia") AND (eventMessage CONTAINS[c] "category" OR eventMessage CONTAINS "AudioSession")'
out = pathlib.Path("out")
out.mkdir(exist_ok=True)
log = (out / "log.txt").open("w", encoding="utf-8")


def sh(*args, check=True, **kw):
    log.write("$ " + " ".join(map(str, args)) + "\n")
    log.flush()
    r = subprocess.run([str(a) for a in args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, **kw)
    log.write(r.stdout + "\n")
    log.flush()
    if check and r.returncode:
        raise RuntimeError(f"{args[0]} {args[1]} failed")
    return r.stdout.strip()


def simctl(*args, **kw):
    return sh("xcrun", "simctl", *args, **kw)


def phone(model):
    runtimes = [r for r in json.loads(simctl("list", "runtimes", "-j"))["runtimes"] if r["isAvailable"] and r["platform"] == "iOS"]
    # Some versions of iOS are made for one phone only.
    runtimes = [r for r in runtimes if any(t["name"] == model for t in r["supportedDeviceTypes"])]
    runtime = max(runtimes, key=lambda r: [int(n) for n in r["version"].split(".")])
    return simctl("create", "try", model, runtime["identifier"])


def main(folder, model, limit):
    app = next(pathlib.Path(folder, "Payload").glob("*.app"))
    bundle = plistlib.loads((app / "Info.plist").read_bytes())["CFBundleIdentifier"]
    sh("codesign", "-f", "-s", "-", "--timestamp=none", app)
    udid = phone(model)
    simctl("boot", udid)
    simctl("bootstatus", udid, "-b")
    simctl("install", udid, app)
    for service in ("photos-add", "microphone", "camera"):
        simctl("privacy", udid, "grant", service, bundle, check=False)
    for f in sorted(pathlib.Path(folder, "media").glob("*")):
        simctl("addmedia", udid, f)
    www = pathlib.Path(simctl("get_app_container", udid, bundle, "app")) / "www"
    data = pathlib.Path(simctl("get_app_container", udid, bundle, "data"))
    (www / "ack").mkdir(exist_ok=True)
    simctl("launch", udid, bundle)
    seen, last, report = set(), 0, {}
    end = time.time() + limit
    while time.time() < end:
        try:
            report = json.loads((data / "Documents/report.json").read_text(encoding="utf-8"))
        except (OSError, ValueError):
            pass
        name = report.get("shot") or ""
        if name and name not in seen:
            seen.add(name)
            simctl("io", udid, "screenshot", out / f"{len(seen):02d}-{name}.png", check=False)
            if name.startswith("away"):
                simctl("launch", udid, "com.apple.Preferences")
                time.sleep(5)
                simctl("launch", udid, bundle)
            if name.startswith("lost"):
                sh("pgrep", "-fl", MEDIA, check=False)
                sh("pkill", "-9", "-f", MEDIA, check=False)
            (www / "ack" / f"{name}.txt").write_text("ok")
        if report.get("done"):
            break
        if time.time() - last > 20:
            last = time.time()
            simctl("io", udid, "screenshot", out / f"now-{int(limit - (end - last)):04d}.png", check=False)
        time.sleep(0.25)
    (out / "report.json").write_text(json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8")
    sh("xcrun", "simctl", "spawn", udid, "log", "show", "--last", "15m", "--style", "compact", "--predicate", 'process == "Shell" AND messageType >= 16', check=False)
    heard = subprocess.run(["xcrun", "simctl", "spawn", udid, "log", "show", "--last", "15m", "--info", "--style", "compact", "--predicate", SOUND], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    (out / "sound.txt").write_text(heard.stdout[-6_000_000:], encoding="utf-8")
    saved = pathlib.Path(simctl("getenv", udid, "HOME")) / "Media/DCIM"
    for f in saved.rglob("*"):
        log.write(f"gallery: {f.name} {f.stat().st_size if f.is_file() else ''}\n")
        if f.suffix.lower() == ".mp4":
            sh("cp", f, out / f"gallery-{f.name}")
    return bool(report.get("done")) and all(r["ok"] for r in report["results"])


if __name__ == "__main__":
    try:
        ok = main(sys.argv[1], sys.argv[2], int(sys.argv[3]))
    except Exception as e:  # the reason goes to the private log only
        log.write(f"stopped: {e!r}\n")
        ok = False
    log.close()
    sys.exit(0 if ok else 1)
