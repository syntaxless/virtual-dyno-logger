"""Checks that RunCheck (Core/Sources/DynoLoggerCore/RunCheck.swift) still finds the coasts and pulls the Virtual Dyno finds.

RunCheck is a Swift port of the dyno's findCoasts() (virtual-dyno/index.html), because the app has to judge a coast while
the car is still moving, with the phone locked and no web page running. Nothing used to check that the two stayed alike.
Now both sides are tested against one shared run, tools/data/runcheck.sample.json:

- this script runs the dyno's own findCoasts() on the sample, and loads the sample as a log to read the pulls the dyno
  finds, and fails if either differs from what the sample file records (the dyno changed);
- RunCheckDynoTests (Core tests) runs RunCheck on the same sample and fails if it does not give those same coasts, and
  if a pull RunCheck calls good is not one the dyno finds (RunCheck changed, or the sample was updated for a dyno change).

So a change to findCoasts() fails here first. Then run with --update to record the dyno's new answer, and change
RunCheck.swift until the Core tests pass again.

    pip install playwright
    python tools/check_runcheck.py /path/to/virtual-dyno             # check
    python tools/check_runcheck.py /path/to/virtual-dyno --update    # record the dyno's answer in the sample
    python tools/check_runcheck.py /path/to/virtual-dyno --generate  # make a new sample run, then record

The sample has whole-km/h speed (as OBD-II gives it), pedal in % already scaled (0 to 100) and never within a rounding
error of the 1.5% coast threshold, and the dyno's coasts as sample indices.
"""
import asyncio
import json
import math
import os
import pathlib
import random
import sys
import tempfile

from playwright.async_api import async_playwright

SAMPLE = pathlib.Path(__file__).resolve().parent / "data" / "runcheck.sample.json"
MPH = 0.44704
KAP = 0.5 * 1.2 * 0.32 * 2.2 / 1600     # RunCheck.coasts' default


def generate():
    """One run that touches every branch of the coast search, plus two pulls. 20 Hz with jitter, like OBD-II."""
    rnd = random.Random(11)
    k = 2400 / (50 * MPH)                 # RPM per m/s in the cruising gear
    t, v = 0.0, 75 * MPH
    T, KMH, RPM, PED = [], [], [], []

    def add(rpm, ped):
        nonlocal t
        T.append(round(t, 3)); KMH.append(round(v * 3.6)); RPM.append(round(rpm + rnd.uniform(-15, 15))); PED.append(ped)
        t += rnd.uniform(0.04, 0.06)

    def drag():
        return 0.000264 * v * v + 0.012 * 9.81

    def cruise(sec, to=None, ped=20.0):
        nonlocal v
        t0 = t
        while t - t0 < sec:
            add(k * v, ped)
            if to is not None:
                v = min(to * MPH, v + 0.05 * 2.0)

    def coast(to, clutch=True, brake_at=None, clutch_out_at=None):
        nonlocal v
        lift, r0 = t, k * v
        while v > to * MPH:
            el = t - lift
            if not clutch:
                rpm = k * v
            elif clutch_out_at is not None and v < clutch_out_at * MPH:
                rpm = k * v               # clutch let out: RPM jumps back up to road speed
            else:
                rpm = 850 + (r0 - 850) * math.exp(-max(0, el - 0.15) / 0.8)
            add(rpm, 0.0)
            v -= 0.05 * (drag() + (0 if clutch else 0.35) + (3 if brake_at is not None and el > brake_at else 0))

    def pull(shift=False):
        nonlocal v
        ratio = k * 0.75
        v = 2500 / ratio
        shifted = False
        while v * ratio < 6800:
            if shift and not shifted and v * ratio > 4500:
                ratio *= 0.8; shifted = True
            add(v * ratio, 95.0)
            v += 0.05 * 2.5
        for _ in range(40):
            add(v * ratio, 20.0); v -= 0.05

    cruise(3)
    coast(30)                             # 1: a good clutch-in coast, 75 to 30 MPH
    cruise(14, to=75, ped=50.0)
    cruise(2)
    coast(72)                             # 2: a lift of under 5 s: a shift, not a coast
    cruise(4, to=75, ped=50.0)
    cruise(2)
    coast(55, clutch=False)               # 3: a long slow-down in gear (reported as in gear)
    cruise(10, to=72, ped=50.0)
    cruise(2)
    coast(30, brake_at=9)                 # 4: clutch in, then the brakes: cut short
    cruise(16, to=70, ped=50.0)
    cruise(2)
    coast(20, clutch_out_at=45)           # 5: clutch in, then out again at 45 MPH: ends there
    cruise(2)
    pull()                                # a 4th-gear pull
    cruise(3)
    pull(shift=True)                      # a pull with a shift in it
    cruise(3)
    return {"t": T, "kmh": KMH, "rpm": RPM, "ped": PED, "kap": KAP}


def csv(s):
    rows = ["Time (msec),Engine Speed (RPM),Vehicle Speed (km/h),Accel. Pedal Position (%)"]
    rows += [f"{round(t * 1000)},{r},{k},{p:.1f}" for t, k, r, p in zip(s["t"], s["kmh"], s["rpm"], s["ped"])]
    return "\n".join(rows) + "\n"


async def dyno(page_url, s):
    """(coasts, pulls) the dyno finds in the sample."""
    async with async_playwright() as pw:
        b = await pw.chromium.launch(executable_path=os.environ.get("CHROMIUM") or None)
        page = await (await b.new_context(reduced_motion="reduce")).new_page()
        errors = []
        page.on("pageerror", lambda e: errors.append(str(e)))
        await page.add_init_script("try{sessionStorage.setItem('dyno-boot','1')}catch(e){}")
        await page.goto(page_url)
        await page.wait_for_timeout(300)
        # v exactly as RunCheck makes it (speedKmh / 3.6), so the comparison is exact
        coasts = await page.evaluate("""s => findCoasts(s.t, s.kmh.map(k => k / 3.6), s.rpm, s.ped, s.kap)
            .map(c => ({a: c.a, b: c.b, gear: c.gear}))""", s)
        with tempfile.TemporaryDirectory() as d:
            f = pathlib.Path(d) / "runcheck.csv"
            f.write_text(csv(s))
            await page.set_input_files("#file", str(f))
            await page.wait_for_timeout(800)
        pulls = await page.evaluate("() => pulls.map(q => [D.t[q.a], D.t[q.b]])")
        await b.close()
    if errors:
        sys.exit(f"page errors: {errors}")
    return coasts, [[round(a, 3), round(b, 3)] for a, b in pulls]


async def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if not args:
        sys.exit(__doc__)
    page_url = (pathlib.Path(args[0]) / "index.html").resolve().as_uri()
    if "--generate" in sys.argv:
        s = generate()
    else:
        s = json.loads(SAMPLE.read_text())
    coasts, pulls = await dyno(page_url, s)
    print(f"{len(s['t'])} samples; the dyno finds {len(coasts)} coasts, {len(pulls)} pulls")
    for c in coasts:
        t0, t1 = s["t"][c["a"]], s["t"][c["b"]]
        print(f"  coast {t0:7.2f}-{t1:7.2f} s  {s['kmh'][c['a']] / 3.6 / MPH:4.0f} to {s['kmh'][c['b']] / 3.6 / MPH:3.0f} MPH"
              + ("  in gear" if c["gear"] else ""))
    for a, b in pulls:
        print(f"  pull  {a:7.2f}-{b:7.2f} s")
    if "--update" in sys.argv or "--generate" in sys.argv:
        s["coasts"], s["pulls"] = coasts, pulls
        SAMPLE.write_text(json.dumps(s, separators=(",", ":")) + "\n")
        print(f"wrote {SAMPLE}; now run the Core tests (swift test --package-path Core --filter RunCheckDyno)")
        return
    bad = []
    if coasts != s["coasts"]:
        bad.append(f"coasts: the dyno now finds {coasts}, the sample records {s['coasts']}")
    if pulls != s["pulls"]:
        bad.append(f"pulls: the dyno now finds {pulls}, the sample records {s['pulls']}")
    if bad:
        print("\n".join(bad))
        sys.exit("The dyno's coast or pull search changed. Run this with --update, then make RunCheck.swift match "
                 "(swift test --package-path Core --filter RunCheckDyno).")
    print("The dyno still finds the coasts and pulls the sample records.")


if __name__ == "__main__":
    asyncio.run(main())
