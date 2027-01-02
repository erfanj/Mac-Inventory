# Temporary. Shows why a program crashed. Usage: crash.py <reports…>
import json, sys
for path in sys.argv[1:]:
    text = open(path, errors="replace").read()
    head, _, body = text.partition("\n")
    try: r = json.loads(body)
    except Exception as e:
        print("===", path, e); print(text[:3000]); continue
    print("===", path)
    for key in ("procName", "captureTime", "exception", "termination", "asi", "asiBacktraces", "faultingThread", "lastExceptionBacktrace"):
        if key in r: print(key, json.dumps(r[key])[:1500])
    images = r.get("usedImages", [])
    for i, t in enumerate(r.get("threads", [])):
        if i != r.get("faultingThread") and len(sys.argv) < 99: continue
        print("thread", i, t.get("queue"), t.get("name"))
        for f in t.get("frames", [])[:70]:
            image = images[f["imageIndex"]].get("name", "?") if f.get("imageIndex", -1) < len(images) else "?"
            print("  ", image, f.get("symbol", hex(f.get("imageOffset", 0)))[:170], f.get("sourceFile", ""), f.get("sourceLine", ""))
