"""Non-destructive tests for scripts/setup_emulator_ocr.sh (no installs, no emulator)."""

from __future__ import annotations

import os
import stat
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
SCRIPT = REPO_ROOT / "scripts" / "setup_emulator_ocr.sh"


def _write_executable(path: Path, content: str) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    return path


def _make_fake_bin(
    tmp_path: Path,
    fake_os: str,
    fake_arch: str,
    *,
    include_sdk: bool = True,
    java_script: str | None = None,
) -> Path:
    bin_dir = tmp_path / "fake_bin"
    _write_executable(
        bin_dir / "uname",
        f"#!/bin/sh\n"
        f"if [ \"$1\" = \"-s\" ]; then echo {fake_os}; exit 0; fi\n"
        f"if [ \"$1\" = \"-m\" ]; then echo {fake_arch}; exit 0; fi\n"
        f"echo {fake_os}\n",
    )
    if java_script is None:
        java_script = "#!/bin/sh\necho 'openjdk version \"17.0.12\" 2024-07-16' >&2\n"
    _write_executable(bin_dir / "java", java_script)
    if include_sdk:
        for tool in ("sdkmanager", "avdmanager", "adb", "emulator"):
            _write_executable(bin_dir / tool, f"#!/bin/sh\necho 'fake {tool}'\n")
    return bin_dir


def _run_script(args: list[str], *, cwd: Path, env: dict[str, str]) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["bash", str(SCRIPT), *args],
        cwd=str(cwd),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )


def _snapshot_tree(root: Path) -> set[Path]:
    return {p.relative_to(root) for p in root.rglob("*")}


def test_setup_script_bash_syntax():
    res = subprocess.run(["bash", "-n", str(SCRIPT)], capture_output=True, text=True, check=False)
    assert res.returncode == 0, res.stderr


def test_setup_script_help_works_from_any_cwd(tmp_path):
    res = _run_script(["--help"], cwd=tmp_path, env=os.environ.copy())
    assert res.returncode == 0
    for flag in ("--check", "--dry-run", "--python-only", "--sdk-only", "--sdk-root"):
        assert flag in res.stdout
    assert "Partially verified" in res.stdout
    assert "Best-effort / unverified" in res.stdout


def test_setup_script_rejects_unsupported_platform_gracefully(tmp_path):
    bin_dir = _make_fake_bin(tmp_path, "Linux", "aarch64")
    env = {"PATH": f"{bin_dir}:/usr/bin:/bin", "HOME": str(tmp_path)}
    res = _run_script(["--check", "--repo-root", str(tmp_path)], cwd=tmp_path, env=env)
    assert res.returncode == 2
    assert "Unsupported host platform: Linux aarch64" in res.stderr


def test_setup_script_selects_x86_64_on_linux_and_reports_jdk_version(tmp_path):
    bin_dir = _make_fake_bin(tmp_path, "Linux", "x86_64")
    if (3, 10) <= sys.version_info[:2] <= (3, 12):
        py_path = Path(sys.executable)
    else:
        py_path = _write_executable(
            bin_dir / "python3.11",
            "#!/bin/sh\n"
            "if printf '%s' \"$*\" | grep -q 'SystemExit'; then exit 0; fi\n"
            "echo '3.11.9'\n",
        )
    env = {"PATH": f"{bin_dir}:/usr/bin:/bin", "HOME": str(tmp_path)}
    res = _run_script(
        ["--check", "--repo-root", str(tmp_path), "--python", str(py_path)],
        cwd=tmp_path,
        env=env,
    )
    assert res.returncode == 0, res.stdout + res.stderr
    assert "best-effort / unverified (Linux x86_64" in res.stdout
    assert "system-images;android-34;google_apis_playstore;x86_64" in res.stdout
    assert "JDK 17, version 17.0.12" in res.stdout


def test_check_rejects_old_jdk_and_missing_runtime_stub(tmp_path):
    old_java = "#!/bin/sh\necho 'java version \"1.8.0_402\"' >&2\n"
    bin_dir = _make_fake_bin(tmp_path, "Darwin", "arm64", java_script=old_java)
    env = {"PATH": f"{bin_dir}:/usr/bin:/bin", "HOME": str(tmp_path)}
    res = _run_script(["--check", "--sdk-only", "--repo-root", str(tmp_path)], cwd=tmp_path, env=env)
    assert res.returncode == 1
    assert "JDK 8" in res.stderr and "JDK 17+ is required" in res.stderr

    stub_java = "#!/bin/sh\necho 'Unable to locate a Java Runtime.' >&2\nexit 1\n"
    bin_dir2 = _make_fake_bin(tmp_path / "stub", "Darwin", "arm64", java_script=stub_java)
    env2 = {"PATH": f"{bin_dir2}:/usr/bin:/bin", "HOME": str(tmp_path)}
    res2 = _run_script(["--check", "--sdk-only", "--repo-root", str(tmp_path)], cwd=tmp_path, env=env2)
    assert res2.returncode == 1
    assert "did not report a usable JDK 17+ version" in res2.stderr


def test_dry_run_preserves_existing_artifacts_and_writes_no_files(tmp_path):
    bin_dir = _make_fake_bin(tmp_path, "Darwin", "arm64")
    repo = tmp_path / "repo"
    repo.mkdir()
    sdk = repo / ".android-sdk"
    avd_home = sdk / "avd"
    config = repo / "config.yaml"
    route_csv = repo / "workspace" / "routes" / "MEL.csv"

    config_original = "work_base: ./custom_ws\nocr_engine: paddleocr\n"
    route_original = "id,src,dst\n1,Custom Start,Custom End\n"
    config.write_text(config_original, encoding="utf-8")
    route_csv.parent.mkdir(parents=True)
    route_csv.write_text(route_original, encoding="utf-8")

    _write_executable(sdk / "emulator" / "emulator", "#!/bin/sh\n")
    _write_executable(sdk / "platform-tools" / "adb", "#!/bin/sh\n")
    (sdk / "platforms" / "android-34").mkdir(parents=True)
    (sdk / "system-images" / "android-34" / "google_apis_playstore" / "arm64-v8a").mkdir(parents=True)
    (avd_home / "mel.avd").mkdir(parents=True)

    py_shim = _write_executable(
        bin_dir / "python3.11",
        "#!/bin/sh\n"
        "if printf '%s' \"$*\" | grep -q 'SystemExit'; then exit 0; fi\n"
        "echo '3.11.18'\n",
    )
    before = _snapshot_tree(repo)
    env = {"PATH": f"{bin_dir}:/usr/bin:/bin", "HOME": str(tmp_path)}
    res = _run_script(
        ["--dry-run", "--repo-root", str(repo), "--python", str(py_shim)],
        cwd=tmp_path,
        env=env,
    )
    assert res.returncode == 0, res.stdout + res.stderr
    assert "[KEEP] config.yaml already exists; preserving" in res.stdout
    assert "[KEEP] MEL route CSV already exists; preserving" in res.stdout
    assert "[KEEP] All required Android SDK packages already present" in res.stdout
    assert "[KEEP] AVD 'mel' already exists" in res.stdout
    assert config.read_text(encoding="utf-8") == config_original
    assert route_csv.read_text(encoding="utf-8") == route_original
    assert _snapshot_tree(repo) == before


def test_check_and_dry_run_suppress_bytecode_for_pip_check(tmp_path):
    bin_dir = _make_fake_bin(tmp_path, "Darwin", "arm64")
    repo = tmp_path / "repo"
    venv_py = repo / ".venv" / "bin" / "python"
    # Verify both -B and PYTHONDONTWRITEBYTECODE=1 are passed on every invocation including pip check
    _write_executable(
        venv_py,
        "#!/bin/sh\n"
        "if [ \"${PYTHONDONTWRITEBYTECODE:-}\" != \"1\" ]; then echo 'missing PYTHONDONTWRITEBYTECODE' >&2; exit 9; fi\n"
        "case \" $* \" in *' -B '*) ;; *) echo 'missing -B flag' >&2; exit 10 ;; esac\n"
        "if printf '%s' \"$*\" | grep -q 'SystemExit'; then exit 0; fi\n"
        "if printf '%s' \"$*\" | grep -q 'pip check'; then exit 0; fi\n"
        "if printf '%s' \"$*\" | grep -q 'importlib.metadata'; then exit 0; fi\n"
        "echo '3.11.18'\n",
    )
    before = _snapshot_tree(repo)
    env = {"PATH": f"{bin_dir}:/usr/bin:/bin", "HOME": str(tmp_path)}
    for mode in ("--check", "--dry-run"):
        res = _run_script([mode, "--python-only", "--repo-root", str(repo)], cwd=tmp_path, env=env)
        assert res.returncode == 0, f"{mode} failed:\n{res.stdout}\n{res.stderr}"
    assert _snapshot_tree(repo) == before


def test_sdk_setup_refuses_non_interactive_license_acceptance(tmp_path):
    bin_dir = _make_fake_bin(tmp_path, "Darwin", "arm64")
    repo = tmp_path / "repo"
    repo.mkdir()
    env = {"PATH": f"{bin_dir}:/usr/bin:/bin", "HOME": str(tmp_path)}
    res = _run_script(["--sdk-only", "--repo-root", str(repo)], cwd=tmp_path, env=env)
    assert res.returncode == 1
    assert "Interactive terminal (TTY) required" in res.stderr
    assert "refusing to auto-accept licenses" in res.stderr
    assert not (repo / ".android-sdk").exists()


def test_dry_run_safely_shell_quotes_metacharacter_paths(tmp_path):
    bin_dir = _make_fake_bin(tmp_path, "Darwin", "arm64")
    tricky = tmp_path / "dir with $var `id` \"q\" 's'"
    tricky.mkdir()
    py_shim = _write_executable(
        bin_dir / "python3.11",
        "#!/bin/sh\n"
        "if printf '%s' \"$*\" | grep -q 'SystemExit'; then exit 0; fi\n"
        "echo '3.11.18'\n",
    )
    env = {"PATH": f"{bin_dir}:/usr/bin:/bin", "HOME": str(tmp_path)}
    res = _run_script(
        ["--dry-run", "--repo-root", str(tricky), "--python", str(py_shim)],
        cwd=tmp_path,
        env=env,
    )
    assert res.returncode == 0, res.stdout + res.stderr
    # Single-quoted path must keep $var and `id` literal and escape internal single quotes as '\''
    assert "dir with $var `id` \"q\" '\\''s'\\''" in res.stdout


def test_print_next_steps_shell_quotes_metacharacter_paths(tmp_path):
    bin_dir = _make_fake_bin(tmp_path, "Darwin", "arm64")
    tricky = tmp_path / "dir with $var `id` \"q\" 's'"
    sdk = tricky / ".android-sdk"
    avd_home = sdk / "avd"
    config = tricky / "config.yaml"
    route_csv = tricky / "workspace" / "routes" / "MEL.csv"

    config.parent.mkdir(parents=True)
    config.write_text("work_base: ./workspace\n", encoding="utf-8")
    route_csv.parent.mkdir(parents=True)
    route_csv.write_text("id,src,dst\n1,a,b\n", encoding="utf-8")
    _write_executable(sdk / "emulator" / "emulator", "#!/bin/sh\n")
    _write_executable(sdk / "platform-tools" / "adb", "#!/bin/sh\n")
    (sdk / "platforms" / "android-34").mkdir(parents=True)
    (sdk / "system-images" / "android-34" / "google_apis_playstore" / "arm64-v8a").mkdir(parents=True)
    (avd_home / "mel.avd").mkdir(parents=True)
    _write_executable(
        tricky / ".venv" / "bin" / "python",
        "#!/bin/sh\n"
        "if printf '%s' \"$*\" | grep -q 'SystemExit'; then exit 0; fi\n"
        "if printf '%s' \"$*\" | grep -q 'pip check'; then exit 0; fi\n"
        "if printf '%s' \"$*\" | grep -q 'importlib.metadata'; then exit 0; fi\n"
        "echo '3.11.18'\n",
    )
    before = _snapshot_tree(tricky)
    env = {"PATH": f"{bin_dir}:/usr/bin:/bin", "HOME": str(tmp_path)}
    res = _run_script(["--no-smoke-test", "--repo-root", str(tricky)], cwd=tmp_path, env=env)
    assert res.returncode == 0, res.stdout + res.stderr
    assert "Next steps" in res.stdout
    expected_fragment = "dir with $var `id` \"q\" '\\''s'\\''"
    assert f"ANDROID_HOME='{tricky.parent}/{expected_fragment}/.android-sdk'" in res.stdout
    assert f"'{tricky.parent}/{expected_fragment}/.venv/bin/appautomation'" in res.stdout
    assert _snapshot_tree(tricky) == before


def test_declined_sdk_license_stops_installation_and_skips_avd(tmp_path):
    import pty

    bin_dir = _make_fake_bin(tmp_path, "Darwin", "arm64", include_sdk=False)
    avd_called = tmp_path / "avd_called"
    _write_executable(
        bin_dir / "sdkmanager",
        "#!/bin/sh\necho 'Accept? (y/N): Skipping following packages'\nexit 0\n",
    )
    _write_executable(
        bin_dir / "avdmanager",
        f"#!/bin/sh\ntouch '{avd_called}'\nexit 0\n",
    )
    repo = tmp_path / "repo"
    repo.mkdir()
    env = {"PATH": f"{bin_dir}:/usr/bin:/bin", "HOME": str(tmp_path)}

    master_fd, slave_fd = pty.openpty()
    try:
        proc = subprocess.Popen(
            ["bash", str(SCRIPT), "--sdk-only", "--repo-root", str(repo)],
            cwd=str(tmp_path),
            env=env,
            stdin=slave_fd,
            stdout=slave_fd,
            stderr=slave_fd,
            close_fds=True,
        )
        os.close(slave_fd)
        chunks = []
        while True:
            try:
                data = os.read(master_fd, 4096)
            except OSError:
                break
            if not data:
                break
            chunks.append(data)
        rc = proc.wait(timeout=15)
    finally:
        os.close(master_fd)

    output = b"".join(chunks).decode("utf-8", errors="replace")
    assert rc == 1, output
    assert "Android SDK license was not accepted (declined or aborted)" in output
    assert not avd_called.exists()
