"""Time the deployed scan path on the server CPU (run inside the backend container).

For each photo: decode + EXIF + crop to the leaf box + cap 1,280 px (load_image), the two-pass analysis
(analyse, with each model.predict timed), and overlay rendering + JPEG encoding, as in POST /scans.
Network, authentication and the Firestore write are not included."""
import io, json, os, statistics, sys, time
import numpy as np

sys.path.insert(0, "/srv")
os.chdir("/srv")
from app.config import settings
from app.inference import SegmentationModel
from app.overlay import render_overlay
from app.routes import scans

D = sys.argv[1]
crops = json.load(open(os.path.join(D, "crops.json")))
t0 = time.perf_counter()
model = SegmentationModel(settings.model_path, settings.class_names_list, settings.max_detections, settings.model_version)
load_s = time.perf_counter() - t0

calls = []
orig = model.predict
def timed(*a, **k):
    s = time.perf_counter(); r = orig(*a, **k); calls.append(time.perf_counter() - s); return r
model.predict = timed

rows = []
for i, (name, box) in enumerate(sorted(crops.items())):
    data = open(os.path.join(D, name), "rb").read()
    calls.clear()
    t = time.perf_counter()
    img = scans.load_image(data, tuple(box)); t1 = time.perf_counter()
    pixels = np.asarray(img)
    preds, result, shown = scans.analyse(model, pixels); t2 = time.perf_counter()
    ov = render_overlay(shown, preds)
    buf = io.BytesIO(); img.save(buf, format="JPEG", quality=90); t3 = time.perf_counter()
    rows.append(dict(name=name, size=img.size, prep=t1 - t, analyse=t2 - t1, pass1=calls[0] if calls else None,
                     pass2=calls[1] if len(calls) > 1 else None, overlay=t3 - t2, total=t3 - t, passes=len(calls)))
    print(name, img.size, f"total {t3 - t:.2f}s passes {len(calls)}", flush=True)

r = rows[1:]  # first photo = warm-up
def st(k):
    v = [x[k] for x in r if x[k] is not None]
    v.sort()
    return dict(median=round(statistics.median(v), 3), mean=round(statistics.mean(v), 3),
                p90=round(v[int(0.9 * (len(v) - 1))], 3), min=round(v[0], 3), max=round(v[-1], 3))
import onnxruntime as ort
summary = dict(n=len(r), model_load_s=round(load_s, 2), cpu=os.cpu_count(), ort=ort.__version__,
               providers=getattr(model, "session").get_providers() if hasattr(model, "session") else None,
               **{k: st(k) for k in ["prep", "pass1", "pass2", "analyse", "overlay", "total"]},
               two_pass_share=round(sum(1 for x in r if x["passes"] == 2) / len(r), 3))
print(json.dumps(summary, indent=1))
json.dump(dict(summary=summary, rows=rows), open(os.path.join(D, "bench_result.json"), "w"), default=str, indent=1)
