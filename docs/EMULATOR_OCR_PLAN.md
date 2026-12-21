# Plan: Simulated Android Phone + PaddleOCR for a Real MEL → SYD Route Screenshot

Audience: Codex (implementation agent). Status: **plan only** — do not implement, install, or
book anything from this document; execute step-by-step with the user's approval where noted.
Scope: one route, **Melbourne Airport (MEL) → Sydney Airport (SYD)**, captured on a local
Android emulator through the repository's supported app flow, with in-code OCR via
**PaddleOCR**. All commands below are reproducible and cite official sources.

---

## 1. Goal definition and evidence contract

**Goal.** Produce, locally and reproducibly:

1. A running Android emulator visible to `adb`.
2. One **real** screenshot of the Google Maps route MEL → SYD, named
   `MEL<date>001G.png`, captured by the repo's Google Maps driver
   (`src/appautomation/apps/google_maps.py`).
3. In-code OCR of that screenshot using **PaddleOCR** through the existing
   `PaddleOcrEngine` (`src/appautomation/analysis/engines.py:42`), producing
   `dist` (km) and `trip` (min) in `ZZ_MEL_<date>.csv`.

**Evidence contract** (what counts as "success"):

| Claim | Evidence that must exist |
|---|---|
| Emulator is a real, running device | `adb devices` lists `emulator-5554  device`; `adb shell getprop sys.boot_completed` prints `1` |
| Google Maps is really installed & used | `adb shell pm list packages \| grep com.google.android.apps.maps`; a `G` screenshot that *visually* shows the MEL→SYD route summary (a human/AI check of the PNG, not the mock) |
| OCR ran with PaddleOCR | run log line `Using OCR engine: paddleocr` (`engines.py:89`) AND the result CSV contains `dist`/`trip` values consistent with a ~880 km drive |
| Pipeline preserved existing behavior | full existing test suite + ruff pass with no code regressions; no edits to drivers beyond what §5 allows |

**Mock vs. real.** `examples/02_synthetic_analysis.py` draws a *fake* 720×1560 image and is
**only** used to verify that the PaddleOCR plumbing (engine → parser → CSV) works. It is
explicitly **not** evidence of the acceptance goal. The acceptance goal is met only by the
`MEL<date>001G.png` screenshot taken live from the emulator.

**App-flow choice — ambiguity resolved by assumption (verify with the user before coding).**
The repo's default task `BOLT_MEL` drives **Bolt → Google Maps**. Bolt requires a logged-in
account (the driver assumes an authenticated app session; `bolt.py:31-46` types into a
live app). Per the constraint "do not use credentials", **Bolt is out of scope**; the
supported, credential-free flow is **`GOOGLE_MEL`** (`TASK_APPS["GOOGLE"] = ["google"]`,
`constants.py:39`, OCR analysis enabled). This plan targets `GOOGLE_MEL`. If the user wants
Bolt fares too, that is a hard blocker without account credentials — record it, don't fake it.

---

## 2. Existing capabilities (inventory)

| Capability | Location | Status |
|---|---|---|
| CLI: `--phone/--city/--date/--start/--end`, `--analyse`, `--report` | `src/appautomation/cli.py` | ✅ works; no changes needed |
| Google Maps driver (search destination → directions → set start → screenshot `G`, optional `G0`/`G1`) | `src/appautomation/apps/google_maps.py` | ✅ supported flow; may need minor waits for the emulator |
| Device connect/unlock, atx-agent refresh, one retry | `src/appautomation/device.py` | ✅ works with any ADB serial incl. `emulator-5554` |
| `PaddleOcrEngine` (2.x-style API: `PaddleOCR(use_angle_cls=True, lang="en")`, `reader.ocr(image, cls=True)`, `ppocr.utils.logging.get_logger`) | `src/appautomation/analysis/engines.py:42-55` | ✅ in code; **not installed** (verified: `import paddleocr` fails on the available Pythons) |
| `create_engine("paddleocr")` + `ocr_engine: paddleocr` config | `engines.py:69`, `config.py` | ✅ exists; note `auto` prefers EasyOCR, so config **must** set `ocr_engine: paddleocr` |
| Parser: crops `G`/`G2` regions, `search_google_info` / `search_google_small` regexes ("Xhr Y min (Z km)") | `analysis/parser.py:71-80`, `text_utils.py` | ✅ tuned for a 720×1560 screen (`SCREEN_PROFILES["hd720"]`, `constants.py:56`) |
| Result CSV `ZZ_<CITY>_<date>.csv` incl. `dist`, `trip`, `valid` | `analysis/analyser.py` | ✅ |
| HTML report from result CSV | `cli.py --report`, `report.py` | ✅ |
| Screen profiles are resolution-scoped and extensible ("add your own profile", `constants.py:54`) | `constants.py:56` | ✅ extension point — use if emulator ≠ 720×1560 |
| City constants: `NYC/LAX/CHI/SFO/HOU/MIA` only; `address_adapt` is a **pass-through for unknown codes** (`naming.py:49-59`) | `constants.py:17-28` | ✅ no code change needed for `MEL`: addresses stay literal, so use unambiguous full names |
| Task parsing: `GOOGLE_MEL` → task key `GOOGLE`, city path `MEL`, screenshots under `screenshots/<date>_MEL_<phone>/` | `naming.py:32-46` | ✅ covered by `test_task_names` style; add a case for `MEL` |
| Unit tests (17 test functions, no device/OCR needed) + CI (ruff E9,F + pytest) | `tests/`, `.github/workflows/ci.yml` | ✅ baseline to preserve |

**Gaps (what this plan adds):**

- `G1`: No Android emulator installed (verified: no `emulator` binary, no AVDs, no SDK root;
  only `sdkmanager`/`avdmanager`/`adb` exist via Homebrew).
- `G2`: No Google Maps on any device; Play-free AOSP images lack the Play Services
  Maps depends on → need a Play-system image (or hand-installed APKs, higher risk).
- `G3`: No Python env with `paddleocr`/`paddlepaddle` installed (verified import failure).
- `G4`: `PaddleOcrEngine` is written against the PaddleOCR **2.x** API; PyPI now offers
  `paddleocr` 3.x where `ocr()` was replaced by `predict()` and the `ppocr` layout changed.
  Must pin 2.x-compatible versions (§4.3) and only touch `engines.py` if the smoke test fails.
- `G5`: No route file for `MEL`; `routes/` under the workspace doesn't exist yet
  (default `work_base: ./workspace`, git-ignored).
- `G6`: No `config.yaml` (git-ignored); the example config's `ocr_engine: auto` would pick
  EasyOCR if it were installed — must set `paddleocr`.

---

## 3. Local environment (verified 2026-12-21)

| Item | Finding |
|---|---|
| Host | macOS Apple Silicon (`arm64`), Rosetta 2 present |
| `adb` / `sdkmanager` / `avdmanager` | Installed via Homebrew (`android-platform-tools`, `android-commandlinetools`); no packages installed in any SDK root; no AVDs |
| Emulator | **Not installed** (`emulator` not on PATH, no `~/Library/Android/sdk`) |
| Java | Temurin 27 on PATH; Android tooling tolerates it for `sdkmanager`, but pin/verify JDK for the emulator (use Temurin 17 if anything misbehaves — `brew install --cask temurin@17` sets it via `/usr/libexec/java_home`) |
| Python | System 3.9.6 (too old for PaddlePaddle wheels) and `python3.11` (Homebrew) available; **use a 3.11 venv** (PaddlePaddle publishes CPython 3.9–3.12 wheels; 3.11 is safe and inside the project's `requires-python`) |
| OCR engines | None installed (`import paddleocr` → `ModuleNotFoundError`) |
| Git | worktree `android-emulator-ocr` off `main`, clean; keep all new untracked artifacts in git-ignored paths (§8) |

---

## 4. Required tools (official sources) and install commands

> All installs happen **after** the user approves execution. Record each command's exit
> status and first lines of output in `docs/EMULATOR_OCR_PLAN_LOG.md` (new, git-ignored
> via `docs/*_LOG.md`? — no: add `*.log`-style entries only; keep the log file as
> `logs/EMULATOR_OCR_SETUP.md` under the workspace so it stays out of the repo unless we
> decide to commit it).

### 4.1 Android emulator (official: d.android.com / developer.android.com)

```bash
export ANDROID_HOME="$HOME/Library/Android/sdk"
export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"

# 1) SDK packages — emulator + a system image. Prefer arm64-v8a native image;
#    fall back to x86_64 (Rosetta 2 is present) if not available.
sdkmanager --install \
  "emulator" \
  "platform-tools" \
  "platforms;android-34" \
  "system-images;android-34;google_apis_playstore;arm64-v8a"
#    (if arm64-v8a of google_apis_playstore is unavailable:
#     "system-images;android-34;google_apis_playstore;x86_64")

# 2) AVD. Target the existing hd720 screen profile first:
#    custom device 720x1560. `avdmanager create device` may not expose --resolution;
#    verify with `avdmanager create device --help`. Fallback: use a stock device
#    (e.g. --device "pixel_4a") and add a new SCREEN_PROFILES entry instead.
avdmanager create device --name mel_hd720 --vendor "Google Inc." \
  --product "Nexus 6P" --abi arm64 --resolution "720x1560"
avdmanager create avd -n mel -k "system-images;android-34;google_apis_playstore;arm64-v8a" \
  --device mel_hd720 --abi arm64 -b 32

# 3) Boot (windowed, so a human can verify real content; ~2-5 min on this Mac)
emulator -avd mel -no-snapshot -audio none
# readiness check:
adb wait-for-device shell 'while [ -z $(getprop sys.boot_completed) ]; do sleep 2; done'
adb shell wm size          # must print 720x1560 for hd720 profile to apply directly
```

Sources: https://developer.android.com/studio/run/emulator ,
https://developer.android.com/studio/command-line (sdkmanager/avdmanager),
https://developer.android.com/studio/command-line/emulator.

**On first boot**: complete Google Play onboarding, accept Google Maps terms, let Maps
open once to a map view. Note: Play image download is large; needs network.

### 4.2 Python environment (repo's own packaging)

```bash
cd <repo-root>
python3.11 -m venv .venv
. .venv/bin/activate
python -m pip install -U pip
pip install -e ".[dev]"          # core + pytest/ruff (repo extras, see pyproject.toml)
```

### 4.3 PaddleOCR + PaddlePaddle (official: `paddleocr`/`paddlepaddle` PyPI,
PaddlePaddle docs for macOS arm64)

The repo extra `paddle` only pins `paddleocr>=2.7` (`pyproject.toml:39`); PaddlePaddle
itself is not declared. The existing `PaddleOcrEngine` targets the 2.x API, so pin:

```bash
pip install "paddleocr==2.8.1" "paddlepaddle==3.0.0"
# Fallback combo (2.x native): pip install "paddleocr==2.7.3" "paddlepaddle==2.6.2"
```

**Smoke test before proceeding** (this decides whether `engines.py` needs touching):

```python
import numpy as np, cv2
from appautomation.analysis import create_engine
eng = create_engine("paddleocr", gpu=False)
img = np.full((100, 400, 3), 255, np.uint8)
cv2.putText(img, "9hr 30min (880.5 km)", (10, 60), cv2.FONT_HERSHEY_SIMPLEX, 1.0, (0,0,0), 2)
print(eng.read_text(img))   # expect it to contain "880.5" and "km"
```

- Pass → no code change to `engines.py` (preserves existing behavior).
- Fail on API (`AttributeError: 'PaddleOCR' has no attribute 'ocr'` or
  `ModuleNotFoundError: ppocr.utils.logging`) → **minimal** adaptation inside
  `PaddleOcrEngine` only (map `predict()` results to the same `List[str]` contract),
  keeping the class signature and `read_lines`/`read_text` semantics identical, and add a
  skip-guarded test `tests/test_paddle_engine.py`
  (`pytest.importorskip("paddleocr")`). This is the *only* permitted source edit in §5.
- First run downloads the en detection+recognition models (~10–20 MB, PaddlePaddle's
  official model hosts) — allow network, record the log.

### 4.4 uiautomator2 runtime (official: openatx/uiautomator2)

`u2` is already a core dependency. First `u2.connect("emulator-5554")` pushes the
`atx-agent` APK to the emulator (device needs network; `device.py:26` also pre-stops a
stale agent). No install on the host side. Verify:

```python
import uiautomator2 as u2
d = u2.connect("emulator-5554"); print(d.info)   # expect real device-info dict
```

---

## 5. Implementation steps (ordered)

**Constraint: preserve existing behavior** — steps 1–3 change *no* source files. Source
edits are permitted **only** in step 5 (fallback branch) and step 6 (new MEL route CSV
lives in the git-ignored workspace, not the repo).

1. **Baseline (no code):** run and record results in the setup log:
   ```bash
   .venv/bin/python -m pytest tests -q
   .venv/bin/ruff check --select E9,F src tests examples
   ```
   (This is the "before" snapshot every later step must not regress.)
2. **Emulator + apps (§4.1, §4.4)** — boot, onboarding, Maps verified, `adb shell wm size`
   printed, `u2.connect` verified.
3. **Route + config (no repo changes):**
   ```bash
   mkdir -p workspace/routes
   printf 'id,src,dst\n1,Melbourne Airport,Sydney Airport\n' > workspace/routes/MEL.csv
   cp config.example.yaml config.yaml
   ```
   Then edit `config.yaml`: `ocr_engine: paddleocr`, `ocr_gpu: false` (no GPU on this Mac;
   PaddleOcrEngine ignores the flag anyway), and
   ```yaml
   phones:
     emulator:
       serial: emulator-5554
       profile: hd720        # or the new profile name, if step 6 was needed
   ```
   Rationale: `GOOGLE_MEL` task key → apps `["google"]`, analysis enabled; `MEL` is not in
   `CITY_NAMES`, so `address_adapt` passes addresses through unchanged — keep them literal
   and unambiguous ("Melbourne Airport", "Sydney Airport").
4. **Capture (real evidence):** with the emulator open on Maps:
   ```bash
   appautomation --config config.yaml --phone emulator --city GOOGLE_MEL \
     --date 1221 --start 1 --end 1
   ```
   This drives `GoogleMaps.get_info()` (destination search → Directions → start point),
   saves `workspace/screenshots/1221_MEL_emulator/MEL1221001G.png` (plus `G0`/`G1` if
   alternative routes exist), then auto-runs `analyse()` because the `GOOGLE` task is not in
   `NO_ANALYSIS_TASKS` and PaddleOCR is configured.
   - If only `G0`/`G1` exist, `analyser.py:81` auto-promotes `G0` → `G`.
   - If `dist`/`trip` come out `0`/`0`: the `G` region crop (`constants.py:60`,
     `G:(1320,1450,10,710)`) doesn't match the live screen. Debug by viewing the PNG and
     the crop; add a **new** profile (e.g. `mel_hd720`) in `constants.py` (additive,
     existing `hd720` untouched) and point the config at it. Re-run the *analysis only*:
     `appautomation ... --analyse` (phone not touched, per README).
5. **PaddleOcrEngine fallback (only if §4.3 smoke test failed):** minimal API adaptation
   as described in §4.3 + `tests/test_paddle_engine.py`.
6. **Verify (§7) and write the setup/execution log** into `workspace/logs/EMULATOR_OCR_SETUP.md`
   (commands, outputs, screenshots inspected, decisions).

---

## 6. Screen profile note (why it may matter)

`SCREEN_PROFILES["hd720"]["G"] = (1320, 1450, 10, 710)` assumes exactly 720×1560. If step 2
couldn't produce a 720×1560 device, `adb shell wm size` reveals the actual resolution;
measure the compact route-summary strip (distance + duration, bottom of the results screen)
and add a new profile entry. The parser's Google regexes (`text_utils.py:8-10`) expect the
OCR line to look like `Xhr Y min (Z km)`; a crop that includes the strip satisfies that.
A 3000 km+ or ~880 km sanity band (§7 AC-4) tells you immediately whether the crop is sane.

---

## 7. Tests and acceptance criteria

### 7.1 Test matrix

| # | Test | Command / check | Level |
|---|---|---|---|
| T0 | Baseline suite | `.venv/bin/python -m pytest tests -q` → all 17 tests pass; `ruff check --select E9,F src tests examples` clean | regression guard |
| T1 | Emulator device visible | `adb devices` contains `emulator-5554  device`; `adb shell getprop sys.boot_completed` = `1` | device |
| T2 | Maps present | `adb shell pm list packages \| grep -x com.google.android.apps.maps` | device |
| T3 | uiautomator2 control works | §4.4 snippet prints device info without exception | integration |
| T4 | PaddleOCR plumbing (mock image, **not** acceptance) | §4.3 smoke test prints text containing `880.5` | OCR engine |
| T5 | Unit: task parsing for MEL | add case to `tests/test_helpers.py`: `get_task_key("GOOGLE_MEL") == "GOOGLE"`, `get_city_path("GOOGLE_MEL") == "MEL"` (mirrors `test_task_names`) | unit |
| T6 | Unit (skip-guarded): PaddleOcrEngine | `tests/test_paddle_engine.py` — only if step 5 was needed; skipped on CI without Paddle (like L5 in TEST_PLAN.md) | unit |
| T7 | Real capture | `MEL<date>001G.png` exists **and** visually shows the MEL→SYD route (inspect the PNG; record what you see) | acceptance |
| T8 | Real analysis | `ZZ_MEL_<date>.csv` row: `dist` in **[850, 950]** km and `trip` in **[540, 660]** min (Melbourne→Sydney drive ≈ 880 km / ≈ 9.5 h); log contains `Using OCR engine: paddleocr` | acceptance |
| T9 | Report renders | `appautomation --report workspace/screenshots/1221_MEL_emulator/ZZ_MEL_1221.csv` writes `report_ZZ_MEL_1221.html`; opens without console errors | acceptance |
| T10 | No regressions | T0 re-run after every code-touching step (5, 6) | regression guard |

**Golden-set follow-up (recommended, matches TEST_PLAN §3):** copy
`MEL<date>001G.png` into a small `workspace/golden/` set and add a parser test that asserts
the extracted `(dist, trip)` are stable across parser/profile changes — mark it
skip-guarded so CI stays green without Paddle.

### 7.2 Definition of done

All of T0–T3, T4, T7–T10 green, with outputs recorded in
`workspace/logs/EMULATOR_OCR_SETUP.md`. Explicitly state in the report: which parts are
real device evidence (T7/T8/T9) vs. mock evidence (T4). No success claims without the
listed artifacts. No purchases, no bookings, no credentials used, no system security
settings changed.

---

## 8. Artifact paths

| Artifact | Path | Git status |
|---|---|---|
| Plan (this file) | `docs/EMULATOR_OCR_PLAN.md` | commit (plan) |
| Execution log | `workspace/logs/EMULATOR_OCR_SETUP.md` | ignored (`workspace/`) |
| Route list | `workspace/routes/MEL.csv` | ignored |
| Local config | `config.yaml` | ignored |
| Virtualenv | `.venv/` | ignored |
| Screenshots (real evidence) | `workspace/screenshots/1221_MEL_emulator/MEL1221001G.png` (+`G0`/`G1`) | ignored |
| Result CSV | `workspace/screenshots/1221_MEL_emulator/ZZ_MEL_1221.csv` | ignored |
| Run log | `workspace/logs/1221_GOOGLE_MEL_emulator.log` | ignored |
| HTML report | `workspace/screenshots/1221_MEL_emulator/report_ZZ_MEL_1221.html` | ignored |
| Paddle models cache | `~/.paddlex/official_models/` | outside repo |

---

## 9. Likely blockers and risks (with mitigations)

1. **Bolt flow out of scope without an account.** If the user insists `BOLT_MEL` is
   required, the plan is blocked at `bolt.py` (login wall, ToS, credentials policy).
   Mitigation: proceed with `GOOGLE_MEL`; document that Bolt evidence was not produced.
2. **`avdmanager` custom-resolution device.** `--resolution` may be rejected for the
   chosen product/ABI. Mitigation: stock device + new `SCREEN_PROFILES` entry (additive,
   §6); or `hw.screen.size` in the AVD's `config.ini` (unsupported officially — prefer
   the profile route).
3. **No `google_apis_playstore` arm64 image at the chosen API level.** Mitigation:
   `x86_64` Play image under Rosetta 2 (present on this host), or hand-install
   Maps + `com.google.android.gms` APKs on a `google_apis` image (fragile, last resort).
4. **PaddlePaddle/PaddleOCR API drift (`engines.py:42-54`).** Mitigated by pinning 2.x-
   compatible versions (§4.3) and a pre-check smoke test; code touch only in the fallback
   branch, minimal and test-guarded.
5. **PaddlePaddle macOS arm64 wheel availability at the pinned version.** If `pip`
   resolves no wheel, fall back to `paddlepaddle==2.6.2` (historically ships macOS arm64)
   or `pip install paddlepaddle` latest + adapt in the fallback branch. Verify with the
   smoke test, not by guessing.
6. **Maps onboarding / "improve results" dialog / survey popup on emulator.** The driver
   already dismisses `survey_close_button` (`google_maps.py:60`) and a permissions popup;
   first boot must handle the Play-store sign-in manually (human step, recorded).
7. **uiautomator2 atx-agent push failing (no network / agent install error).** Symptom:
   `connect()` logs "Unable to connect, exit" (`device.py:42`). Mitigation: run
   `python -m uiautomator2 init`-equivalent flow, retry; check `adb shell pm list
   packages | grep uiautomator`.
8. **OCR crop mismatch (prices `0.0` pattern from README troubleshooting).** Mitigation:
   new profile (§6) + re-run `--analyse` only; sanity band T8 catches it.
9. **Emulator first-boot time (~2–5 min) + model download + Play image download.** Budget
   30–60 min total; run in the foreground with the user present for T1/T7 visual checks.
10. **Legal/ToS note (already in README):** automating Maps/Bolt UI may violate their ToS;
    this is a local, single-route, no-publication exercise. No changes; flag for the user.

---

## 10. Explicit out-of-scope

No implementation of any step now. No installs (emulator, packages). No purchases or
travel booking. No credentials, no sign-in automation beyond manual one-time onboarding.
No system security-setting changes. No e-mail notifications (`email:` block stays absent).
No new app drivers; no inDrive; no multi-device orchestration (MULTI_DEVICE_PLAN).

## 11. Open questions for the user before execution

1. Is `GOOGLE_MEL` (Maps-only flow, no credentials) an acceptable interpretation of "the
   repository's supported app flow", or is a Bolt fare screen required (→ blocker #1)?
2. API level / image: `android-34` Play image acceptable?
3. Is a *windowed* emulator boot (so T7 can be eyeballed) fine, or headless?
4. Should `docs/EMULATOR_OCR_PLAN.md` + any source edits land as a commit on
   `android-emulator-ocr`, or stay uncommitted until the user reviews?
