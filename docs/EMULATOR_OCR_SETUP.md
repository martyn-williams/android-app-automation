# Portable Android Emulator + PaddleOCR Setup Guide

This guide describes how to set up and run a local Android emulator with **Google Maps**
(`GOOGLE_MEL` task) and in-code **PaddleOCR** using the rerunnable helper script
[`scripts/setup_emulator_ocr.sh`](../scripts/setup_emulator_ocr.sh) and existing project
dependencies.

> [!NOTE]
> **Scope & safety boundaries.**
> - Targets the credential-free Google Maps flow (`GOOGLE_MEL`). Bolt is out of scope
>   without an authenticated account.
> - Android SDK licenses are always presented **interactively** on your terminal; the setup
>   script never pipes `yes`/`y` or pre-seeds license files.
> - No account sign-in, credentials, payments, bookings, `sudo`, host security changes, or
>   destructive cleanup occur. Emulator telemetry is disabled with `-no-metrics`.
> - All runtime outputs, virtualenvs, local config, and repo-local SDK files live in
>   git-ignored paths (`.venv/`, `.android-sdk/`, `config.yaml`, `workspace/`).

---

## 1. Platform Verification Matrix (Verified vs. Unverified)

| Host OS & Architecture | Status | System Image Target | Notes |
|---|---|---|---|
| **macOS Apple Silicon (`arm64`)** | **Partially verified** (Python 3.11 existing env) | `system-images;android-34;google_apis_playstore;arm64-v8a` | Existing Python `3.11.18` + PaddleOCR `2.8.1` + PaddlePaddle `3.0.0` + API 34 emulator and `--check`/`--dry-run` verified; fresh end-to-end install through this script and Python `3.10`/`3.12` wheels are **unverified**; requires preinstalled `sdkmanager` and JDK 17+. |
| **macOS Intel (`x86_64`)** | Best-effort / **unverified** | `system-images;android-34;google_apis_playstore;x86_64` | Uses `x86_64` Play Store image; fresh install and PaddlePaddle/Python wheel combinations are unverified; requires preinstalled `sdkmanager` and JDK 17+. |
| **Linux (`x86_64`)** | Best-effort / **unverified** | `system-images;android-34;google_apis_playstore;x86_64` | Requires readable/writable `/dev/kvm` for practical emulator performance (`--check` warns if absent); fresh install and wheel combinations are unverified; requires preinstalled `sdkmanager` and JDK 17+. |
| **Linux (`arm64`/`aarch64`) / Windows native** | **Unsupported** | Fails gracefully (exit code `2`) | Standard Android Emulator host builds target macOS and Linux `x86_64`. On Windows, use WSL2/Linux or manual Android Studio setup. |

---

## 2. Host Prerequisites

Install these from official sources before running the setup script (the script checks for
them and fails with guidance rather than silently running system package managers):

1. **Python 3.10–3.12** (Python 3.11 recommended).
   - `appautomation` declares `requires-python >= 3.9`, but PaddlePaddle `3.0.0` wheels
     and PaddleOCR `2.8.1` are verified on Python 3.11 (Python 3.9 and 3.13+ are rejected
     early by the script).
2. **Java (JDK 17+)** on `PATH` (required by Android `sdkmanager` / `avdmanager`).
3. **Android Command-Line Tools** (`sdkmanager` on `PATH` or already under your SDK root):
   - Official download: <https://developer.android.com/studio#command-line-tools-only>
   - On macOS with Homebrew: `brew install --cask android-commandlinetools` (and optionally
     `android-platform-tools`).
4. **Network access & disk space** for the first-time Android SDK / Play Store image
   download (~3–5 GB) and PaddleOCR English model download (~15 MB, cached under
   `~/.paddleocr/whl/`).

---

## 3. Running the Portable Setup Script

All commands work from any working directory; the script resolves the repository root from
its own path (or `--repo-root`).

### 3.1 Read-only verification first (no writes, no installs)

```bash
# Inspect platform, tools, Python/venv status, SDK packages, AVD, and config
bash scripts/setup_emulator_ocr.sh --check

# Preview every action ([KEEP] vs [WOULD RUN]) without changing anything
bash scripts/setup_emulator_ocr.sh --dry-run
```

### 3.2 Full rerunnable setup

```bash
bash scripts/setup_emulator_ocr.sh
```

Useful options and overrides:

| Flag / Env Var | Purpose | Default |
|---|---|---|
| `--check` | Read-only environment and artifact check | — |
| `--dry-run` | Read-only preview of planned steps | — |
| `--python-only` | Only set up/verify `.venv`, `config.yaml`, `workspace/routes/MEL.csv` | off |
| `--sdk-only` | Only set up/verify Android SDK packages and AVD | off |
| `--no-smoke-test` | Skip the synthetic in-memory PaddleOCR plumbing check | off |
| `--venv PATH` / `VENV_DIR` | Virtualenv path | `<repo>/.venv` |
| `--sdk-root PATH` / `ANDROID_HOME` | Android SDK root (reuses existing `$ANDROID_HOME` if set) | `<repo>/.android-sdk` |
| `--avd-home PATH` / `ANDROID_AVD_HOME` | AVD directory | `<sdk-root>/avd` (repo-local) or `~/.android/avd` (external SDK) |
| `--avd-name NAME` / `AVD_NAME` | AVD name | `mel` |
| `--device PROFILE` / `AVD_DEVICE` | `avdmanager` hardware profile | `pixel_4a` |
| `--python BIN` / `PYTHON_BIN` | Explicit Python 3.10–3.12 interpreter | auto-detected (`python3.11` → `3.12` → `3.10` → `3`) |
| `--config PATH` / `CONFIG_PATH` | Local config file | `<repo>/config.yaml` |
| `--work-base PATH` / `WORK_BASE` | Workspace root for routes/logs/screenshots | `<repo>/workspace` |

### 3.3 Preservation guarantees on reruns

Re-running `scripts/setup_emulator_ocr.sh` is non-destructive by default:

- **`.venv/`**: Preserved if present. If `appautomation`, `paddleocr==2.8.1`,
  `paddlepaddle==3.0.0`, `numpy<2`, `pandas<3`, and `pip check` are already satisfied,
  no packages are reinstalled.
- **Android SDK**: Preserved; only missing packages (`emulator`, `platform-tools`,
  `platforms;android-34`, `system-images;android-34;google_apis_playstore;<abi>`, and
  `cmdline-tools;latest` if `avdmanager` is absent) are requested.
- **AVD (`mel`)**: Preserved if `<avd-home>/<name>.ini` or `<avd-home>/<name>.avd` exists;
  the script never passes `--force` to `avdmanager create avd`.
- **`config.yaml` and `workspace/routes/MEL.csv`**: Never overwritten if already present.
  New files are written atomically via temp file + `mv`. Existing `workspace/` logs,
  routes, and screenshots are never deleted or modified.

### 3.4 Dependency compatibility note

The repository's `[paddle]` extra declares `paddleocr>=2.7` without pinning `paddlepaddle`
or constraining `pandas`. Because `PaddleOcrEngine` targets the PaddleOCR 2.x API and
PaddleOCR `2.8.1` requires `numpy<2` (whereas `pandas>=3` requires `numpy>=2`), the setup
script installs:

```text
-e ".[dev]"
paddleocr==2.8.1
paddlepaddle==3.0.0
numpy>=1.23,<2
pandas>=1.5,<3
```

and verifies consistency with `python -m pip check`.

### 3.5 Interactive Android SDK licenses

When SDK packages need to be installed, the script checks for an interactive terminal
(`-t 0 && -t 1`). If run non-interactively, it exits with instructions rather than
auto-accepting licenses. In an interactive terminal, the script runs
`sdkmanager --sdk_root=... --install <missing packages>` directly attached to your TTY so
only the license agreement(s) required for the requested packages are shown. If you
decline a required license (or `sdkmanager` exits non-zero / leaves required packages
uninstalled), the script explicitly reports that installation stopped and exits non-zero
without creating an AVD.

---

## 4. Running a Live MEL → SYD Capture & Analysis

The setup script intentionally stops before booting the emulator or touching ADB. Run the
live capture manually in a terminal:

### 4.1 Boot the emulator and apply the `hd720` display override

Using a repo-local SDK (adjust paths if using an external `$ANDROID_HOME`):

```bash
export ANDROID_HOME="$PWD/.android-sdk"
export ANDROID_USER_HOME="$PWD/.android-sdk/user"
export ANDROID_AVD_HOME="$PWD/.android-sdk/avd"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"

emulator -avd mel -no-snapshot -audio none -no-boot-anim -no-metrics
```

In a second terminal, wait for full boot, verify Maps is installed, and override the
`pixel_4a` display (`1080x2340` physical) to `720x1560` so the bundled `hd720` screen
profile applies directly:

```bash
adb wait-for-device shell 'while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done'
adb devices -l
adb shell pm list packages | grep -x package:com.google.android.apps.maps
adb shell wm size 720x1560
adb shell wm size
```

### 4.2 First-run Maps onboarding (no sign-in) & route disambiguation

1. Open Google Maps on the emulator once. If prompted with *"Make it your map"* / sign-in,
   tap **Skip** (do not sign in or enter credentials).
2. Ensure `workspace/routes/MEL.csv` uses unambiguous Australian airport strings (otherwise
   a generic `"Melbourne Airport"` query can resolve to Melbourne Orlando International
   Airport in Florida):

   ```csv
   id,src,dst
   1,"Melbourne Airport (MEL), Victoria, Australia","Sydney Airport (SYD), New South Wales, Australia"
   ```

3. **Troubleshooting `uiautomator2` 3.x:** If the first connection fails to push the
   `uiautomator2` helper APK automatically, push the bundled APK manually with the same
   `adb` binary:

   ```bash
   U2_APK="$(.venv/bin/python -c 'import pathlib, uiautomator2; print(pathlib.Path(uiautomator2.__file__).parent / "assets/u2.apk")')"
   adb -s emulator-5554 push "$U2_APK" /data/local/tmp/u2.apk
   ```

   Note: `atx agent command failed with return code 127` in `device.py` is benign on
   `uiautomator2` 3.x (which uses `u2.apk` instead of `/data/local/tmp/atx-agent`).

### 4.3 Run capture, OCR analysis, and HTML report

```bash
# Live capture + in-code PaddleOCR analysis (choose a unique --date label or 0000 for today)
.venv/bin/appautomation --config config.yaml --phone emulator \
  --city GOOGLE_MEL --date 0000 --start 1 --end 1

# Optional: re-run OCR analysis only without touching the emulator
.venv/bin/appautomation --config config.yaml --phone emulator \
  --city GOOGLE_MEL --date 0000 --start 1 --end 1 --analyse

# Render self-contained HTML report from the resulting CSV
.venv/bin/appautomation --report workspace/screenshots/<date>_MEL_emulator/ZZ_MEL_<date>.csv
```

### 4.4 Plumbing checks vs. real-device acceptance evidence

- **Plumbing / regression checks (not acceptance evidence):**
  - `bash -n scripts/setup_emulator_ocr.sh`
  - `bash scripts/setup_emulator_ocr.sh --check`
  - `.venv/bin/python -m pytest tests -q`
  - `.venv/bin/ruff check --select E9,F src tests examples`
  - `.venv/bin/python -m pip check`
  - Synthetic in-memory PaddleOCR smoke test
- **Real-device acceptance evidence:**
  - `adb devices` showing `emulator-5554 device` and `sys.boot_completed = 1`
  - Live `MEL<date>001G.png` visually inspected to verify real southeastern Australia /
    NSW map, Australian dollar toll callout, and route summary (distinguishing independent
    screen evidence from echoed input labels)
  - Native `appautomation` run log containing `Using OCR engine: paddleocr`,
    `EMULATOR analyse routes start/finish`, and `Successfully finished.`
  - `ZZ_MEL_<date>.csv` and `report_ZZ_MEL_<date>.html` matching the real screen

---

## 5. Historical Verification Record (`1221D` Run) and Known Gaps

This section records the verified live-emulator results obtained on macOS Apple Silicon
(`arm64`, Python `3.11.18`, PaddleOCR `2.8.1`, PaddlePaddle `3.0.0`, NumPy `1.26.4`,
pandas `2.2.3`, API 34 `google_apis_playstore;arm64-v8a`) against
[`docs/EMULATOR_OCR_PLAN.md`](EMULATOR_OCR_PLAN.md).

> [!IMPORTANT]
> **Artifact retention note.** The four generated screenshot/CSV/report folders under
> `workspace/screenshots/` (`1221_MEL_emulator/`, `1221B_MEL_emulator/`,
> `1221C_MEL_emulator/`, and `1221D_MEL_emulator/`) were moved to Trash during workspace
> cleanup and are **no longer present** in `workspace/screenshots/`. The historical run
> logs remain under `workspace/logs/` (git-ignored). No missing artifacts are claimed to
> remain on disk.

### 5.1 Verified `1221D` result (historical capture)

- **Native run log:** `workspace/logs/1221D_GOOGLE_MEL_emulator.log` (still present locally,
  git-ignored).
  - Connected to `emulator-5554` (`sdk_gphone64_arm64`, SDK 34, `720×1560`).
  - Hit one address-bar retry when the display started off (`screenOn: false`), then
    succeeded cleanly on retry:
    - `GOOGLE route: Driving mode: 8 hr 21`
    - `GOOGLE FINISH`
    - `Using OCR engine: paddleocr` (native log record from `engines.py`)
    - `EMULATOR analyse routes start`
    - `EMULATOR analyse finish, result: workspace/screenshots/1221D_MEL_emulator/ZZ_MEL_1221D.csv`
    - `Successfully finished. OK, 1221D, GOOGLE_MEL, emulator`
- **Historical screenshot & CSV (independently verified prior to cleanup):**
  - `MEL1221D001G.png` (`720×1560`, clock `11:24`, distinct live render with roadwork
    icons) showed southeastern Australia (`NEW SOUTH WALES`, `ACT`), the Hume corridor
    route to Sydney, toll bubble `8 hr 21 min / A$13.86`, and bottom summary
    `8 hr 21 min (851 km)`.
  - Independent read-only execution of `PaddleOcrEngine` + `ScreenshotParser(eng, "hd720")`
    on `MEL1221D001G.png` yielded `{'dist': 851.0, 'trip': 501}`, matching `ZZ_MEL_1221D.csv`
    (`dist=851.0`, `trip=501`).

### 5.2 Earlier runs (preserved as history, not treated as final success)

- **`1221` (failed selector + broken parse):** Failed twice on the legacy `Selected`
  selector (`FAILED AT google, skip this row`); because `screenshot("G")` ran before
  validation, analysis still wrote a broken `ZZ_MEL_1221.csv` (`trip=8` min) before the
  `google_maps.py` and `text_utils.py` fixes.
- **`1221B` (real capture + hierarchy + HTML report, pre-logging fix):** Captured a real
  `8 hr 21 min (851 km)` screenshot, UI hierarchy (`live_route_20261221_1111.xml`
  confirming `National Highway M31 and Hume Hwy/M31`), `ZZ_MEL_1221B.csv` (`851.0, 501`),
  and `report_ZZ_MEL_1221B.html`, but `1221B_GOOGLE_MEL_emulator.log` lacked post-capture
  `INFO` lines because PaddleOCR raised Python's root logger level from `INFO` to `WARNING`
  and explicit `create_engine("paddleocr")` did not log engine selection. Both defects were
  subsequently fixed in `src/appautomation/analysis/engines.py` and verified by `1221D`.
- **`1221C`:** Intermediate logging-fix capture prior to snapshotting root logger level
  before `import paddleocr`.

### 5.3 Known gaps and limitations

1. **Plan T8 duration band variance (`Partial`, band unchanged):**
   `docs/EMULATOR_OCR_PLAN.md` §7.1 T8 specifies `dist` in `[850, 950]` km and `trip` in
   `[540, 660]` min (assuming ~9.5 hours). Live Google Maps from Melbourne Airport
   (Tullamarine, north of CBD) to Sydney Airport consistently reported `8 hr 21 min`
   (`501 min`, `851 km`). The observed `501 min` value was preserved honestly without
   altering the plan's band.
2. **`1221D` report & hierarchy parity (prior to cleanup):**
   An HTML report (`report_ZZ_MEL_1221B.html`) and XML UI hierarchy
   (`live_route_20261221_1111.xml`) were captured for `1221B` (identical `851.0 / 501`
   values), not regenerated separately for `1221D`, and browser console validation was not
   run (the generated HTML is static HTML/CSS with zero `<script>` tags).
3. **Git-ignored local log drift:**
   The local git-ignored record `workspace/logs/EMULATOR_OCR_SETUP.md` retains earlier top
   sections referencing `1221B` / 22 tests alongside its appended `1221D` / 32-test
   follow-up, and `workspace/logs/1221B_PADDLE_OCR_RUN.log` predates removal of the literal
   engine line from `workspace/logs/run_real_capture_ocr.py` (disclaimed as non-provenance).
4. **Crop, selector, and parser caveats:**
   - On current Google Maps (`720×1560`), `hd720`'s primary `G` crop (`1320:1450`) hits the
     `Preview / Steps` buttons; extraction succeeds via the existing `G2` fallback crop
     (`1020:1370`).
   - `Google._selected_route` checks duration format on `Driving mode:` descriptions but
     does not assert `selected=True` on the mode tab.
   - `search_google_info` does not normalize no-space `"1hr O min"` (though
     `search_google_small` still recovers the duration and distance).
   - No skip-guarded real-PaddleOCR golden-image regression test (Plan §7.1 optional
     follow-up) is currently in `tests/`.
5. **Untested host platforms:**
   macOS Intel (`x86_64`) and Linux (`x86_64`) paths in `scripts/setup_emulator_ocr.sh` are
   implemented and tested via synthetic unit shims, not yet executed on physical Intel macOS
   or Linux hosts with a live emulator.

---

## 6. Manual Cleanup (Optional)

The setup script never deletes local environments or data. To remove local artifacts
manually later, delete only the git-ignored paths you no longer need:

```bash
# Example manual cleanup commands — review before running
# rm -rf .venv .android-sdk config.yaml workspace
# rm -rf ~/.paddleocr
```
