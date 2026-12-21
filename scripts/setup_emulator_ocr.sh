#!/usr/bin/env bash
# Portable, rerunnable setup helper for Android Emulator + PaddleOCR in AppAutomation.
#
# Design principles:
#   - Preserves existing SDK, AVD, .venv, config.yaml, and workspace/ data.
#   - Never auto-accepts SDK licenses or app terms; requires an interactive TTY
#     when SDK packages must be installed, and stops explicitly if licenses are declined.
#   - Never enters credentials, runs sudo, changes host security settings, or
#     performs destructive cleanup.
#   - Supports strictly read-only --check and --dry-run modes (no bytecode or file writes).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Pinned OCR stack verified with AppAutomation's PaddleOcrEngine (2.x API) on macOS arm64 + Python 3.11.
PADDLEOCR_SPEC="paddleocr==2.8.1"
PADDLEPADDLE_SPEC="paddlepaddle==3.0.0"
NUMPY_SPEC="numpy>=1.23,<2"
PANDAS_SPEC="pandas>=1.5,<3"
MIN_JDK_MAJOR=17

MODE="setup"          # setup | check | dry-run
RUN_PYTHON=1
RUN_SDK=1
RUN_SMOKE_TEST=1

VENV_DIR="${VENV_DIR:-}"
SDK_ROOT="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
AVD_HOME="${ANDROID_AVD_HOME:-}"
ANDROID_USER_HOME_DIR="${ANDROID_USER_HOME:-}"
AVD_NAME="${AVD_NAME:-mel}"
AVD_DEVICE="${AVD_DEVICE:-pixel_4a}"
API_LEVEL="${API_LEVEL:-34}"
PYTHON_BIN="${PYTHON_BIN:-}"
CONFIG_PATH="${CONFIG_PATH:-}"
WORK_BASE="${WORK_BASE:-}"

usage() {
    cat <<'EOF'
Usage: scripts/setup_emulator_ocr.sh [options]

Portable, rerunnable setup helper for a local Android emulator (API 34 Google Play
image) and Python virtualenv with AppAutomation + PaddleOCR.

Prerequisites (not installed automatically by this script):
  - Python 3.10-3.12 (3.11 verified; 3.10/3.12 wheel compatibility unverified)
  - Java JDK 17+ on PATH (validated via `java -version`)
  - Android command-line tools (`sdkmanager`) on PATH or in your SDK root

Modes:
  --check             Read-only environment and artifact check (no writes/installs).
  --dry-run           Read-only preview of actions ([KEEP] vs [WOULD RUN]).
  --python-only       Only prepare/check the Python venv, config.yaml, and MEL route.
  --sdk-only          Only prepare/check Android SDK packages and the AVD.
  --no-smoke-test     Skip the synthetic in-memory PaddleOCR plumbing check.
  -h, --help          Show this help message and exit.

Overrides (flags take precedence over environment variables):
  --repo-root PATH    Repository root (default: parent directory of scripts/).
  --venv PATH         Virtualenv directory (default: <repo>/.venv; env: VENV_DIR).
  --sdk-root PATH     Android SDK root (default: $ANDROID_HOME, $ANDROID_SDK_ROOT,
                      or <repo>/.android-sdk).
  --avd-home PATH     AVD directory (default: $ANDROID_AVD_HOME, <sdk-root>/avd for
                      repo-local SDK, or $HOME/.android/avd for external SDK).
  --avd-name NAME     AVD name (default: mel; env: AVD_NAME).
  --device PROFILE    avdmanager device profile (default: pixel_4a; env: AVD_DEVICE).
  --api-level NUM     Android API level (default: 34; env: API_LEVEL).
  --python BIN        Python interpreter to use (must be 3.10-3.12; env: PYTHON_BIN).
  --config PATH       Config file path (default: <repo>/config.yaml; env: CONFIG_PATH).
  --work-base PATH    Workspace directory (default: <repo>/workspace; env: WORK_BASE).

Platform verification matrix:
  - macOS arm64  (Apple Silicon): Partially verified on Python 3.11 (existing env &
                                  --check/--dry-run verified; fresh install via this
                                  script and Python 3.10/3.12 wheels unverified)
                                  -> google_apis_playstore;arm64-v8a
  - macOS x86_64 (Intel):         Best-effort / unverified -> google_apis_playstore;x86_64
  - Linux x86_64 (KVM recommended): Best-effort / unverified -> google_apis_playstore;x86_64
  - Other OS/arch (Windows, Linux arm64): Unsupported; exits gracefully with code 2.

Safety guarantees:
  - Existing SDK packages, AVD, .venv, config.yaml, and workspace/ files are preserved.
  - Android SDK licenses are always interactive; declining stops installation and AVD creation.
  - No sign-in, credentials, sudo, security setting changes, or destructive cleanup.
EOF
}

log_info()  { printf '[INFO] %s\n' "$*"; }
log_keep()  { printf '[KEEP] %s\n' "$*"; }
log_ok()    { printf '[ OK ] %s\n' "$*"; }
log_warn()  { printf '[WARN] %s\n' "$*" >&2; }
log_err()   { printf '[ERR ] %s\n' "$*" >&2; }
log_plan()  { printf '[WOULD RUN] %s\n' "$*"; }

# POSIX/Bash-3.2-safe single-quoting for shell copy/paste output.
shell_quote() {
    local s="$1"
    local sq="'"
    local esc="'\\''"
    printf "'%s'" "${s//$sq/$esc}"
}

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --check)
                MODE="check"
                shift
                ;;
            --dry-run)
                MODE="dry-run"
                shift
                ;;
            --python-only)
                RUN_PYTHON=1
                RUN_SDK=0
                shift
                ;;
            --sdk-only)
                RUN_PYTHON=0
                RUN_SDK=1
                shift
                ;;
            --no-smoke-test)
                RUN_SMOKE_TEST=0
                shift
                ;;
            --repo-root)
                [ "$#" -ge 2 ] || { log_err "--repo-root requires a value"; exit 1; }
                REPO_ROOT="$2"
                shift 2
                ;;
            --venv)
                [ "$#" -ge 2 ] || { log_err "--venv requires a value"; exit 1; }
                VENV_DIR="$2"
                shift 2
                ;;
            --sdk-root)
                [ "$#" -ge 2 ] || { log_err "--sdk-root requires a value"; exit 1; }
                SDK_ROOT="$2"
                shift 2
                ;;
            --avd-home)
                [ "$#" -ge 2 ] || { log_err "--avd-home requires a value"; exit 1; }
                AVD_HOME="$2"
                shift 2
                ;;
            --avd-name)
                [ "$#" -ge 2 ] || { log_err "--avd-name requires a value"; exit 1; }
                AVD_NAME="$2"
                shift 2
                ;;
            --device)
                [ "$#" -ge 2 ] || { log_err "--device requires a value"; exit 1; }
                AVD_DEVICE="$2"
                shift 2
                ;;
            --api-level)
                [ "$#" -ge 2 ] || { log_err "--api-level requires a value"; exit 1; }
                API_LEVEL="$2"
                shift 2
                ;;
            --python)
                [ "$#" -ge 2 ] || { log_err "--python requires a value"; exit 1; }
                PYTHON_BIN="$2"
                shift 2
                ;;
            --config)
                [ "$#" -ge 2 ] || { log_err "--config requires a value"; exit 1; }
                CONFIG_PATH="$2"
                shift 2
                ;;
            --work-base)
                [ "$#" -ge 2 ] || { log_err "--work-base requires a value"; exit 1; }
                WORK_BASE="$2"
                shift 2
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                log_err "Unknown option: $1 (see --help)"
                exit 1
                ;;
        esac
    done

    if [ "$RUN_PYTHON" -eq 0 ] && [ "$RUN_SDK" -eq 0 ]; then
        log_err "Cannot disable both Python and SDK steps."
        exit 1
    fi
}

finalize_paths() {
    if [ ! -d "$REPO_ROOT" ]; then
        log_err "Repository root does not exist: $REPO_ROOT"
        exit 1
    fi
    REPO_ROOT="$(cd "$REPO_ROOT" && pwd)"

    if [ -z "$VENV_DIR" ]; then
        VENV_DIR="$REPO_ROOT/.venv"
    fi
    if [ -z "$SDK_ROOT" ]; then
        SDK_ROOT="$REPO_ROOT/.android-sdk"
    fi
    if [ -z "$AVD_HOME" ]; then
        if [ "$SDK_ROOT" = "$REPO_ROOT/.android-sdk" ]; then
            AVD_HOME="$SDK_ROOT/avd"
        else
            AVD_HOME="${HOME}/.android/avd"
        fi
    fi
    if [ -z "$ANDROID_USER_HOME_DIR" ]; then
        if [ "$SDK_ROOT" = "$REPO_ROOT/.android-sdk" ]; then
            ANDROID_USER_HOME_DIR="$SDK_ROOT/user"
        else
            ANDROID_USER_HOME_DIR="${HOME}/.android"
        fi
    fi
    if [ -z "$CONFIG_PATH" ]; then
        CONFIG_PATH="$REPO_ROOT/config.yaml"
    fi
    if [ -z "$WORK_BASE" ]; then
        WORK_BASE="$REPO_ROOT/workspace"
    fi
    ROUTE_CSV="$WORK_BASE/routes/MEL.csv"
}

detect_platform() {
    HOST_OS="$(uname -s)"
    HOST_ARCH="$(uname -m)"

    case "${HOST_OS}:${HOST_ARCH}" in
        Darwin:arm64)
            SYSTEM_IMAGE_ABI="arm64-v8a"
            PLATFORM_STATUS="partially verified (macOS arm64 + Python 3.11 existing env; fresh script install & other Python wheels unverified; requires sdkmanager)"
            ;;
        Darwin:x86_64)
            SYSTEM_IMAGE_ABI="x86_64"
            PLATFORM_STATUS="best-effort / unverified (macOS Intel x86_64; fresh install & wheel combinations unverified; requires sdkmanager)"
            ;;
        Linux:x86_64)
            SYSTEM_IMAGE_ABI="x86_64"
            PLATFORM_STATUS="best-effort / unverified (Linux x86_64; KVM recommended; fresh install & wheel combinations unverified; requires sdkmanager)"
            ;;
        *)
            log_err "Unsupported host platform: ${HOST_OS} ${HOST_ARCH}."
            log_err "Targets: macOS arm64 (partially verified on Python 3.11), macOS x86_64 (unverified), Linux x86_64 (unverified)."
            log_err "On Windows, use WSL2/Linux or follow docs/EMULATOR_OCR_SETUP.md manually."
            exit 2
            ;;
    esac

    SYSTEM_IMAGE="system-images;android-${API_LEVEL};google_apis_playstore;${SYSTEM_IMAGE_ABI}"
}

python_version_string() {
    local py="$1"
    PYTHONDONTWRITEBYTECODE=1 "$py" -B -c 'import sys; print(f"{sys.version_info[0]}.{sys.version_info[1]}.{sys.version_info[2]}")' 2>/dev/null || true
}

python_is_supported() {
    local py="$1"
    PYTHONDONTWRITEBYTECODE=1 "$py" -B -c 'import sys; raise SystemExit(0 if (3, 10) <= sys.version_info[:2] <= (3, 12) else 1)' 2>/dev/null
}

discover_python() {
    FOUND_PYTHON=""
    FOUND_PYTHON_VER=""

    if [ -n "$PYTHON_BIN" ]; then
        if ! command -v "$PYTHON_BIN" >/dev/null 2>&1 && [ ! -x "$PYTHON_BIN" ]; then
            log_err "Specified --python not found or not executable: $PYTHON_BIN"
            return 1
        fi
        FOUND_PYTHON="$(command -v "$PYTHON_BIN" 2>/dev/null || printf '%s' "$PYTHON_BIN")"
        FOUND_PYTHON_VER="$(python_version_string "$FOUND_PYTHON")"
        if ! python_is_supported "$FOUND_PYTHON"; then
            log_err "Python ${FOUND_PYTHON_VER:-unknown} at $FOUND_PYTHON is outside supported 3.10-3.12 range for PaddlePaddle 3.0.0."
            return 1
        fi
        return 0
    fi

    # Prefer an existing compatible venv python if present.
    if [ -x "$VENV_DIR/bin/python" ] && python_is_supported "$VENV_DIR/bin/python"; then
        FOUND_PYTHON="$VENV_DIR/bin/python"
        FOUND_PYTHON_VER="$(python_version_string "$FOUND_PYTHON")"
        return 0
    fi

    local cand path
    for cand in python3.11 python3.12 python3.10 python3; do
        path="$(command -v "$cand" 2>/dev/null || true)"
        if [ -n "$path" ] && python_is_supported "$path"; then
            FOUND_PYTHON="$path"
            FOUND_PYTHON_VER="$(python_version_string "$path")"
            return 0
        fi
    done

    return 1
}

find_tool() {
    local name="$1"
    shift
    local candidate
    for candidate in "$@"; do
        if [ -n "$candidate" ] && [ -x "$candidate" ]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    command -v "$name" 2>/dev/null || true
}

check_java_version() {
    JAVA_VERSION_STR=""
    JAVA_MAJOR=""

    if [ -z "${JAVA_BIN:-}" ]; then
        return 1
    fi

    local out ver major
    if ! out="$("$JAVA_BIN" -version 2>&1)"; then
        return 1
    fi

    # Extract version token inside quotes, e.g. openjdk version "27.0.1" or java version "1.8.0_402"
    ver="$(printf '%s\n' "$out" | sed -n 's/.*version "\([^"]*\)".*/\1/p' | head -n 1)"
    if [ -z "$ver" ]; then
        return 1
    fi

    case "$ver" in
        1.*)
            major="$(printf '%s' "$ver" | cut -d. -f2 | sed 's/[^0-9].*//')"
            ;;
        *)
            major="$(printf '%s' "$ver" | sed 's/[^0-9].*//')"
            ;;
    esac

    case "$major" in
        ''|*[!0-9]*)
            return 1
            ;;
    esac

    JAVA_VERSION_STR="$ver"
    JAVA_MAJOR="$major"
    [ "$JAVA_MAJOR" -ge "$MIN_JDK_MAJOR" ]
}

discover_sdk_tools() {
    JAVA_BIN="$(find_tool java)"
    SDKMANAGER_BIN="$(find_tool sdkmanager "$SDK_ROOT/cmdline-tools/latest/bin/sdkmanager")"
    AVDMANAGER_BIN="$(find_tool avdmanager "$SDK_ROOT/cmdline-tools/latest/bin/avdmanager")"
    ADB_BIN="$(find_tool adb "$SDK_ROOT/platform-tools/adb")"
    EMULATOR_BIN="$(find_tool emulator "$SDK_ROOT/emulator/emulator")"
}

compute_missing_sdk_packages() {
    MISSING_SDK_PACKAGES=()
    [ -x "$SDK_ROOT/emulator/emulator" ] || MISSING_SDK_PACKAGES+=("emulator")
    [ -x "$SDK_ROOT/platform-tools/adb" ] || MISSING_SDK_PACKAGES+=("platform-tools")
    [ -d "$SDK_ROOT/platforms/android-${API_LEVEL}" ] || MISSING_SDK_PACKAGES+=("platforms;android-${API_LEVEL}")
    [ -d "$SDK_ROOT/system-images/android-${API_LEVEL}/google_apis_playstore/${SYSTEM_IMAGE_ABI}" ] || MISSING_SDK_PACKAGES+=("$SYSTEM_IMAGE")
    if [ -z "$AVDMANAGER_BIN" ] && [ ! -x "$SDK_ROOT/cmdline-tools/latest/bin/avdmanager" ]; then
        MISSING_SDK_PACKAGES+=("cmdline-tools;latest")
    fi
}

avd_exists() {
    [ -f "$AVD_HOME/${AVD_NAME}.ini" ] || [ -d "$AVD_HOME/${AVD_NAME}.avd" ]
}

venv_packages_ready() {
    local py="$VENV_DIR/bin/python"
    [ -x "$py" ] || return 1
    PYTHONDONTWRITEBYTECODE=1 "$py" -B -c '
import importlib.metadata as m
import appautomation, paddleocr, paddle, numpy, pandas
assert m.version("paddleocr") == "2.8.1"
assert m.version("paddlepaddle") == "3.0.0"
assert int(numpy.__version__.split(".")[0]) < 2
assert int(pandas.__version__.split(".")[0]) < 3
' >/dev/null 2>&1 || return 1
    PYTHONDONTWRITEBYTECODE=1 PIP_DISABLE_PIP_VERSION_CHECK=1 \
        "$py" -B -m pip check --disable-pip-version-check --no-input >/dev/null 2>&1
}

write_file_if_absent() {
    local target="$1"
    local label="$2"
    local content="$3"

    if [ -e "$target" ]; then
        log_keep "$label already exists; preserving: $target"
        return 0
    fi

    if [ "$MODE" = "dry-run" ]; then
        log_plan "Create $label at $(shell_quote "$target") (parent dir created if needed)"
        return 0
    fi

    local dir tmp
    dir="$(dirname "$target")"
    mkdir -p "$dir"
    tmp="$(mktemp "$dir/.tmp.XXXXXX")"
    printf '%s\n' "$content" > "$tmp"
    mv "$tmp" "$target"
    log_ok "Created $label at $target"
}

default_config_content() {
    local cfg_work_base="./workspace"
    if [ "$WORK_BASE" != "$REPO_ROOT/workspace" ]; then
        cfg_work_base="$WORK_BASE"
    fi
    cat <<EOF
# Local configuration for AppAutomation (git-ignored).
# Generated by scripts/setup_emulator_ocr.sh.

work_base: ${cfg_work_base}

# Path to adb. Use "adb" when it is on your PATH.
adb_path: adb

# OCR engine for the analysis step: auto | easyocr | paddleocr | tesseract
ocr_engine: paddleocr
ocr_gpu: false

# Phones: alias -> ADB serial (see \`adb devices\`) and screen profile.
phones:
  emulator:
    serial: emulator-5554
    profile: hd720

# Route ids recorded when --partial is given.
partial_routes: [1, 2, 3]

# E-mail notifications intentionally omitted (no credentials required).
EOF
}

default_route_csv_content() {
    cat <<'EOF'
id,src,dst
1,"Melbourne Airport (MEL), Victoria, Australia","Sydney Airport (SYD), New South Wales, Australia"
EOF
}

run_check() {
    local failures=0

    log_info "Mode: read-only check (no files modified, no bytecode written, no installs, no emulator launch)"
    log_info "Platform: ${HOST_OS} ${HOST_ARCH} — ${PLATFORM_STATUS}"
    log_info "System image target: ${SYSTEM_IMAGE}"
    log_info "Repo root: ${REPO_ROOT}"
    log_info "Paths: venv=${VENV_DIR} sdk=${SDK_ROOT} avd_home=${AVD_HOME} config=${CONFIG_PATH} routes=${ROUTE_CSV}"

    if [ "$HOST_OS" = "Linux" ]; then
        if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
            log_ok "Linux KVM acceleration available (/dev/kvm readable and writable)"
        else
            log_warn "Linux /dev/kvm is missing or not accessible; Android emulator may be slow or refuse to start without KVM."
        fi
    fi

    if [ "$RUN_PYTHON" -eq 1 ]; then
        if discover_python; then
            log_ok "Compatible Python found: ${FOUND_PYTHON} (${FOUND_PYTHON_VER})"
            case "$FOUND_PYTHON_VER" in
                3.11.*) ;;
                *)
                    log_warn "Python ${FOUND_PYTHON_VER} is within 3.10-3.12, but only Python 3.11 has been verified with ${PADDLEPADDLE_SPEC} + ${PADDLEOCR_SPEC} in this repo."
                    ;;
            esac
        else
            log_err "No compatible Python 3.10-3.12 found. Install Python 3.11 (verified) or pass --python."
            failures=$((failures + 1))
        fi

        if [ -x "$VENV_DIR/bin/python" ]; then
            local vver
            vver="$(python_version_string "$VENV_DIR/bin/python")"
            log_keep "Existing venv found: ${VENV_DIR} (Python ${vver:-unknown})"
            if venv_packages_ready; then
                log_ok "Venv packages verified (appautomation, ${PADDLEOCR_SPEC}, ${PADDLEPADDLE_SPEC}, ${NUMPY_SPEC}, ${PANDAS_SPEC}, pip check clean)"
            else
                log_warn "Venv exists but required OCR packages are missing or pip check failed."
                failures=$((failures + 1))
            fi
        else
            log_info "Venv not yet created: ${VENV_DIR} (will be created during setup)"
        fi

        if [ -e "$CONFIG_PATH" ]; then
            log_keep "Existing config preserved: ${CONFIG_PATH}"
        else
            log_info "Config not yet created: ${CONFIG_PATH}"
        fi

        if [ -e "$ROUTE_CSV" ]; then
            log_keep "Existing route file preserved: ${ROUTE_CSV}"
        else
            log_info "Route file not yet created: ${ROUTE_CSV}"
        fi
    fi

    if [ "$RUN_SDK" -eq 1 ]; then
        discover_sdk_tools
        if [ -z "$JAVA_BIN" ]; then
            log_err "Java (JDK ${MIN_JDK_MAJOR}+) not found on PATH; required by Android sdkmanager/avdmanager."
            failures=$((failures + 1))
        elif check_java_version; then
            log_ok "Java found: ${JAVA_BIN} (JDK ${JAVA_MAJOR}, version ${JAVA_VERSION_STR})"
        elif [ -n "$JAVA_MAJOR" ]; then
            log_err "Java at ${JAVA_BIN} is JDK ${JAVA_MAJOR} (version ${JAVA_VERSION_STR}); JDK ${MIN_JDK_MAJOR}+ is required by Android sdkmanager/avdmanager."
            failures=$((failures + 1))
        else
            log_err "Java binary at ${JAVA_BIN} did not report a usable JDK ${MIN_JDK_MAJOR}+ version (for example, macOS /usr/bin/java stub without an installed JDK)."
            failures=$((failures + 1))
        fi

        compute_missing_sdk_packages
        if [ "${#MISSING_SDK_PACKAGES[@]}" -eq 0 ]; then
            log_keep "All required Android SDK packages present in ${SDK_ROOT}"
        else
            log_info "Missing Android SDK packages in ${SDK_ROOT}: ${MISSING_SDK_PACKAGES[*]}"
            if [ -n "$SDKMANAGER_BIN" ]; then
                log_ok "sdkmanager found: ${SDKMANAGER_BIN}"
            else
                log_err "sdkmanager (prerequisite) not found on PATH or in ${SDK_ROOT}; install Android command-line tools first."
                failures=$((failures + 1))
            fi
        fi

        if [ -n "$AVDMANAGER_BIN" ]; then
            log_ok "avdmanager found: ${AVDMANAGER_BIN}"
        elif avd_exists; then
            log_info "avdmanager not on PATH, but AVD '${AVD_NAME}' already exists."
        else
            log_warn "avdmanager not yet found (will be installed via cmdline-tools;latest if sdkmanager is available)."
        fi

        if [ -n "$ADB_BIN" ]; then
            log_ok "adb found: ${ADB_BIN}"
        else
            log_info "adb not yet found (will be installed via platform-tools)."
        fi

        if [ -n "$EMULATOR_BIN" ]; then
            log_ok "emulator found: ${EMULATOR_BIN}"
        else
            log_info "emulator not yet found (will be installed via SDK emulator package)."
        fi

        if avd_exists; then
            log_keep "Existing AVD '${AVD_NAME}' found in ${AVD_HOME}"
        else
            log_info "AVD '${AVD_NAME}' not yet created in ${AVD_HOME}"
        fi
    fi

    if [ "$failures" -gt 0 ]; then
        log_err "Check finished with ${failures} prerequisite/health issue(s)."
        return 1
    fi

    log_ok "Read-only check passed."
    return 0
}

setup_python() {
    if ! discover_python; then
        log_err "No compatible Python 3.10-3.12 found. Install Python 3.11 (verified) or pass --python."
        exit 1
    fi
    log_info "Selected Python: ${FOUND_PYTHON} (${FOUND_PYTHON_VER})"

    if [ -x "$VENV_DIR/bin/python" ]; then
        log_keep "Existing virtualenv found; preserving: ${VENV_DIR}"
        if ! python_is_supported "$VENV_DIR/bin/python"; then
            log_err "Existing venv at ${VENV_DIR} uses unsupported Python $(python_version_string "$VENV_DIR/bin/python")."
            log_err "Pass --venv PATH to create a separate 3.10-3.12 venv without altering the existing one."
            exit 1
        fi
    else
        if [ "$MODE" = "dry-run" ]; then
            log_plan "$(shell_quote "$FOUND_PYTHON") -m venv $(shell_quote "$VENV_DIR")"
        else
            "$FOUND_PYTHON" -m venv "$VENV_DIR"
            log_ok "Created virtualenv at ${VENV_DIR}"
        fi
    fi

    local venv_py="$VENV_DIR/bin/python"
    if [ -x "$venv_py" ] && venv_packages_ready; then
        log_keep "Existing venv already satisfies appautomation + ${PADDLEOCR_SPEC} + ${PADDLEPADDLE_SPEC} (pip check clean)"
    else
        if [ "$MODE" = "dry-run" ]; then
            log_plan "$(shell_quote "$venv_py") -m pip install -U pip"
            log_plan "$(shell_quote "$venv_py") -m pip install -e $(shell_quote "${REPO_ROOT}[dev]")"
            log_plan "$(shell_quote "$venv_py") -m pip install $(shell_quote "$PADDLEOCR_SPEC") $(shell_quote "$PADDLEPADDLE_SPEC") $(shell_quote "$NUMPY_SPEC") $(shell_quote "$PANDAS_SPEC")"
            log_plan "$(shell_quote "$venv_py") -m pip check"
        else
            "$venv_py" -m pip install -U pip
            "$venv_py" -m pip install -e "${REPO_ROOT}[dev]"
            "$venv_py" -m pip install "$PADDLEOCR_SPEC" "$PADDLEPADDLE_SPEC" "$NUMPY_SPEC" "$PANDAS_SPEC"
            "$venv_py" -m pip check
            log_ok "Python packages installed and pip check passed"
        fi
    fi

    write_file_if_absent "$CONFIG_PATH" "config.yaml" "$(default_config_content)"
    write_file_if_absent "$ROUTE_CSV" "MEL route CSV" "$(default_route_csv_content)"

    if [ "$RUN_SMOKE_TEST" -eq 1 ]; then
        if [ "$MODE" = "dry-run" ]; then
            log_plan "Run synthetic in-memory PaddleOCR plumbing check (not real-device evidence)"
        else
            log_info "Running synthetic in-memory PaddleOCR plumbing check (plumbing only, not acceptance evidence)..."
            PYTHONDONTWRITEBYTECODE=1 "$venv_py" -B -c '
import cv2, numpy as np
from appautomation.analysis import create_engine
eng = create_engine("paddleocr", gpu=False)
img = np.full((100, 420, 3), 255, np.uint8)
cv2.putText(img, "8 hr 21 min (851 km)", (10, 65), cv2.FONT_HERSHEY_SIMPLEX, 1.0, (0, 0, 0), 2)
text = eng.read_text(img)
print("Synthetic OCR output:", text)
assert "851" in text and "km" in text.lower(), f"Unexpected OCR output: {text!r}"
'
            log_ok "Synthetic PaddleOCR plumbing check passed"
        fi
    fi
}

setup_sdk() {
    discover_sdk_tools
    compute_missing_sdk_packages

    if [ "${#MISSING_SDK_PACKAGES[@]}" -eq 0 ]; then
        log_keep "All required Android SDK packages already present in ${SDK_ROOT}"
    else
        if [ -z "$JAVA_BIN" ]; then
            log_err "Java (JDK ${MIN_JDK_MAJOR}+) is required by Android sdkmanager but was not found on PATH."
            exit 1
        fi
        if ! check_java_version; then
            if [ -n "$JAVA_MAJOR" ]; then
                log_err "Java at ${JAVA_BIN} is JDK ${JAVA_MAJOR} (version ${JAVA_VERSION_STR}); JDK ${MIN_JDK_MAJOR}+ is required."
            else
                log_err "Java binary at ${JAVA_BIN} did not report a usable JDK ${MIN_JDK_MAJOR}+ version."
            fi
            exit 1
        fi
        if [ -z "$SDKMANAGER_BIN" ]; then
            log_err "sdkmanager (prerequisite) not found on PATH or in ${SDK_ROOT}. Install Android command-line tools first (see docs/EMULATOR_OCR_SETUP.md)."
            exit 1
        fi

        local quoted_pkgs="" pkg
        for pkg in "${MISSING_SDK_PACKAGES[@]}"; do
            quoted_pkgs="${quoted_pkgs} $(shell_quote "$pkg")"
        done

        if [ "$MODE" = "dry-run" ]; then
            log_plan "mkdir -p $(shell_quote "$SDK_ROOT")"
            log_plan "ANDROID_HOME=$(shell_quote "$SDK_ROOT") $(shell_quote "$SDKMANAGER_BIN") --sdk_root=$(shell_quote "$SDK_ROOT") --install${quoted_pkgs}  # interactive TTY license prompt; declining stops setup"
        else
            if [ ! -t 0 ] || [ ! -t 1 ]; then
                log_err "Interactive terminal (TTY) required for Android SDK license review; refusing to auto-accept licenses."
                log_err "Run interactively in a terminal:"
                log_err "  ANDROID_HOME=$(shell_quote "$SDK_ROOT") $(shell_quote "$SDKMANAGER_BIN") --sdk_root=$(shell_quote "$SDK_ROOT") --install${quoted_pkgs}"
                log_err "Then re-run: scripts/setup_emulator_ocr.sh"
                exit 1
            fi

            mkdir -p "$SDK_ROOT"
            log_info "Launching interactive sdkmanager installation for: ${MISSING_SDK_PACKAGES[*]}"
            log_info "Review any Android SDK license prompt carefully. Declining a required license stops installation immediately without creating an AVD."
            local install_rc=0
            ANDROID_HOME="$SDK_ROOT" ANDROID_SDK_ROOT="$SDK_ROOT" \
                "$SDKMANAGER_BIN" --sdk_root="$SDK_ROOT" --install "${MISSING_SDK_PACKAGES[@]}" || install_rc=$?
            discover_sdk_tools
            compute_missing_sdk_packages
            if [ "$install_rc" -ne 0 ] || [ "${#MISSING_SDK_PACKAGES[@]}" -gt 0 ]; then
                if [ ! -f "$SDK_ROOT/licenses/android-sdk-license" ]; then
                    log_err "Android SDK license was not accepted (declined or aborted). Stopping installation without installing SDK packages or creating an AVD."
                else
                    log_err "Android SDK installation did not complete (sdkmanager exit ${install_rc}; still missing: ${MISSING_SDK_PACKAGES[*]}). Stopping without creating an AVD."
                fi
                exit 1
            fi
            log_ok "Installed missing Android SDK packages into ${SDK_ROOT}"
        fi
    fi

    if avd_exists; then
        log_keep "AVD '${AVD_NAME}' already exists in ${AVD_HOME}; preserving existing AVD state"
    else
        local avdm="${AVDMANAGER_BIN:-$SDK_ROOT/cmdline-tools/latest/bin/avdmanager}"
        if [ "$MODE" = "dry-run" ]; then
            log_plan "mkdir -p $(shell_quote "$AVD_HOME") $(shell_quote "$ANDROID_USER_HOME_DIR")"
            log_plan "ANDROID_HOME=$(shell_quote "$SDK_ROOT") ANDROID_USER_HOME=$(shell_quote "$ANDROID_USER_HOME_DIR") ANDROID_AVD_HOME=$(shell_quote "$AVD_HOME") $(shell_quote "$avdm") create avd -n $(shell_quote "$AVD_NAME") -k $(shell_quote "$SYSTEM_IMAGE") -d $(shell_quote "$AVD_DEVICE")"
        else
            if [ ! -x "$avdm" ] && ! command -v "$avdm" >/dev/null 2>&1; then
                log_err "avdmanager not found at ${avdm}. Install cmdline-tools;latest and retry."
                exit 1
            fi
            mkdir -p "$AVD_HOME" "$ANDROID_USER_HOME_DIR"
            ANDROID_HOME="$SDK_ROOT" ANDROID_SDK_ROOT="$SDK_ROOT" \
                ANDROID_USER_HOME="$ANDROID_USER_HOME_DIR" ANDROID_AVD_HOME="$AVD_HOME" \
                "$avdm" create avd -n "$AVD_NAME" -k "$SYSTEM_IMAGE" -d "$AVD_DEVICE"
            log_ok "Created AVD '${AVD_NAME}' in ${AVD_HOME}"
        fi
    fi
}

print_next_steps() {
    local q_sdk q_user q_avd_home q_avd_name q_pt q_emu q_app q_cfg
    q_sdk="$(shell_quote "$SDK_ROOT")"
    q_user="$(shell_quote "$ANDROID_USER_HOME_DIR")"
    q_avd_home="$(shell_quote "$AVD_HOME")"
    q_avd_name="$(shell_quote "$AVD_NAME")"
    q_pt="$(shell_quote "${SDK_ROOT}/platform-tools")"
    q_emu="$(shell_quote "${SDK_ROOT}/emulator")"
    q_app="$(shell_quote "${VENV_DIR}/bin/appautomation")"
    q_cfg="$(shell_quote "$CONFIG_PATH")"

    cat <<EOF

Next steps (manual — this script never launches the emulator or signs in):
  1. Boot the emulator (telemetry disabled):
     ANDROID_HOME=${q_sdk} ANDROID_USER_HOME=${q_user} ANDROID_AVD_HOME=${q_avd_home} \\
     PATH=${q_pt}:${q_emu}:"\$PATH" \\
     emulator -avd ${q_avd_name} -no-snapshot -audio none -no-boot-anim -no-metrics

  2. Wait for boot and apply the hd720 display override (720x1560):
     adb wait-for-device shell 'while [ "\$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done'
     adb shell wm size 720x1560

  3. Open Google Maps once and tap Skip if prompted to sign in (no credentials required).

  4. Run real capture + PaddleOCR analysis (adjust --date as needed):
     ${q_app} --config ${q_cfg} --phone emulator \\
       --city GOOGLE_MEL --date 0000 --start 1 --end 1
EOF
}

main() {
    parse_args "$@"
    finalize_paths
    detect_platform

    if [ "$MODE" = "check" ]; then
        run_check
        exit $?
    fi

    log_info "Mode: ${MODE} | Platform: ${HOST_OS} ${HOST_ARCH} (${PLATFORM_STATUS})"
    if [ "$HOST_OS" = "Linux" ] && { [ ! -r /dev/kvm ] || [ ! -w /dev/kvm ]; }; then
        log_warn "Linux /dev/kvm is not accessible; emulator startup may fail or run slowly without KVM."
    fi

    [ "$RUN_PYTHON" -eq 1 ] && setup_python
    [ "$RUN_SDK" -eq 1 ] && setup_sdk

    if [ "$MODE" = "dry-run" ]; then
        log_ok "Dry run complete (no files modified, no installs run)."
    else
        log_ok "Setup complete."
        print_next_steps
    fi
}

main "$@"
