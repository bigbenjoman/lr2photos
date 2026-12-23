#!/usr/bin/env python3
"""usage: render-plan.py PLAN.json OUT_DIR [--limit N] [--batch N]

Renders every edited photo in a plan through render.sh, in batches of local copies, never the originals.
Skips finished renders, so it can be stopped and run again. Prints one line per batch.
"""
import argparse, json, os, shutil, subprocess, sys, tempfile, time

a = argparse.ArgumentParser()
a.add_argument("plan"); a.add_argument("out"); a.add_argument("--limit", type=int); a.add_argument("--batch", type=int, default=25)
a = a.parse_args()
os.makedirs(a.out, exist_ok=True)
here = os.path.dirname(os.path.abspath(__file__))
items = [i for i in json.load(open(a.plan)) if i["edited"]]
todo = [i["exported"] for i in items if i.get("exported")]


def current(p):
    """A render counts only if it is newer than the exported photo and its settings."""
    r = os.path.join(a.out, os.path.basename(p) + ".jpg")
    sources = [p] + [os.path.splitext(p)[0] + e for e in (".xmp", ".acr")]
    return os.path.exists(r) and os.path.getmtime(r) > max(os.path.getctime(s) for s in sources if os.path.exists(s))


todo = [p for p in todo if not current(p)]
print(f"edited {len(items)}; without an exported file {sum(not i.get('exported') for i in items)}; to render {len(todo)}", flush=True)
todo = todo[: a.limit]
done, failed, start = 0, [], time.time()
for n in range(0, len(todo), a.batch):
    if shutil.disk_usage(a.out).free < 80e9:
        sys.exit("STOPPED: less than 80 GB free")
    batch = todo[n : n + a.batch]
    with tempfile.TemporaryDirectory(prefix="lr2render") as tmp:
        src, part = os.path.join(tmp, "in"), os.path.join(tmp, "out")
        os.mkdir(src)
        for p in batch:
            shutil.copy2(p, src)
            for e in (".xmp", ".acr"):
                side = os.path.splitext(p)[0] + e
                if os.path.exists(side): shutil.copy2(side, src)
        r = subprocess.run([os.path.join(here, "render.sh"), part] + [os.path.join(src, os.path.basename(p)) for p in batch],
                           capture_output=True, text=True)
        log = open(os.path.join(part, "render.log"), encoding="utf-8").read() if os.path.exists(os.path.join(part, "render.log")) else ""
        for p in batch:
            f = os.path.join(part, os.path.basename(p) + ".jpg")
            # Photoshop reports OK only after the file is closed; anything else is treated as failed.
            if f"OK\t{os.path.basename(p)}\t" in log and os.path.exists(f):
                final = os.path.join(a.out, os.path.basename(f))
                shutil.move(f, final + ".partial"); os.rename(final + ".partial", final); done += 1
            else: failed.append(os.path.basename(p))
        with open(os.path.join(a.out, "render-log.txt"), "a", encoding="utf-8") as h: h.write(log + r.stderr)
    rate = (time.time() - start) / (n + len(batch))
    print(f"{time.strftime('%H:%M')} rendered {done}, failed {len(failed)}, left {len(todo)-n-len(batch)}, about {rate*(len(todo)-n-len(batch))/60:.0f} min to go", flush=True)
    if len(failed) >= 20 and len(failed) > done: sys.exit("STOPPED: most renders are failing: " + ", ".join(failed[:20]))
print("DONE", "failed: " + ", ".join(failed) if failed else "no failures")
