#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Run on the server with the server-built lavd-fixture executable.
import os
import hashlib
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time

control = Path(__file__).parents[2] / "app/src/main/assets/lavd/control.sh"
fixture = Path(sys.argv[1]).resolve()
checks = 0

def check(value, label):
    global checks
    assert value, label
    checks += 1
    print("PASS", label, flush=True)

with tempfile.TemporaryDirectory(prefix="lavd-session-") as temp:
    base = Path(temp)
    root, scx, bore = base / "runtime", base / "scx", base / "bore"
    root.mkdir()
    scx.mkdir()
    (scx / "state").write_text("disabled\n")
    bore.write_text("1\n")
    binary = root / "scx_lavd"
    binary.write_bytes(fixture.read_bytes())
    binary.chmod(0o700)
    script = root / "control.sh"
    text = control.read_text().replace("PATH=/system/bin:/system/xbin", "PATH=/usr/bin:/bin")
    text = text.replace("ROOT=/data/adb/kazetune-lavd", f"ROOT={root}")
    text = text.replace("SCX=/sys/kernel/sched_ext", f"SCX={scx}")
    text = text.replace("BORE=/proc/sys/kernel/sched_bore", f"BORE={bore}")
    text = text.replace("/system/bin/sh", "/bin/sh").replace("/sys/kernel/btf/vmlinux", str(bore))
    script.write_text(text)
    env = dict(os.environ, LAVD_TEST_STATE=str(scx / "state"))
    def run(action, fail=False):
        use_env = dict(env)
        if fail:
            use_env["LAVD_TEST_FAIL"] = "1"
        return subprocess.run(["/bin/sh", str(script), action], env=use_env,
                              capture_output=True, text=True, timeout=20)
    def wait_clean():
        for _ in range(100):
            if not (root / "session").exists():
                return True
            time.sleep(.05)
        return False
    try:
        result = run("status")
        check(result.returncode == 0 and "supported" in result.stdout and "owned" not in result.stdout,
              "read-only initial status")
        check(bore.read_text().strip() == "1" and not (root / "session").exists(), "initial defaults untouched")
        for previous in ("1", "0"):
            bore.write_text(previous + "\n")
            check(run("start").returncode == 0, "manual start from BORE=" + previous)
            check("owned" in run("status").stdout and "active" in run("status").stdout, "owned active status")
            check(bore.read_text().strip() == "0", "BORE paused")
            check(run("start").returncode != 0, "duplicate start rejected")
            check(run("stop").returncode == 0 and wait_clean(), "manual stop completes")
            check(bore.read_text().strip() == previous, "previous BORE restored")
        check(run("start", fail=True).returncode != 0 and wait_clean(), "failed startup rolls back")
        check(bore.read_text().strip() == "0", "failure preserves BORE=0")
        bore.write_text("1\n")
        check(run("start").returncode == 0, "restart for crash test")
        pid = int((root / "session/child").read_text().split()[0])
        os.kill(pid, signal.SIGKILL)
        check(wait_clean() and bore.read_text().strip() == "1", "child crash restores BORE")
        (scx / "state").write_text("enabled\n")
        check(run("start").returncode != 0, "external scheduler blocks start")
        check(run("stop").returncode != 0, "external scheduler cannot be stopped")
        (scx / "state").write_text("disabled\n")
        # A stale/reused PID must never be signalled.
        session = root / "session"
        session.mkdir()
        (session / "child").write_text(f"{os.getpid()} 1\n")
        check(run("stop").returncode != 0, "reused unrelated PID rejected")
        birth = Path(f"/proc/{os.getpid()}/stat").read_text().split()[21]
        (session / "child").write_text(f"{os.getpid()} {birth}\n")
        check(run("stop").returncode != 0, "unrelated executable with valid PID birth rejected")
        check(run("start").returncode == 0, "stale session recovered")
        check(run("stop").returncode == 0 and wait_clean(), "recovered session stops")
        staged = base / "staged-control.sh"
        staged.write_text(text)
        def install(digest):
            return subprocess.run(["/bin/sh", str(staged), "start", str(fixture), digest],
                                  env=env, capture_output=True, text=True, timeout=20)
        check(install("0" * 64).returncode != 0, "invalid staged payload rejected")
        check(bore.read_text().strip() == "1", "invalid payload leaves BORE unchanged")
        digest = hashlib.sha256(fixture.read_bytes()).hexdigest()
        check(install(digest).returncode == 0, "verified payload installs and starts")
        check(binary.read_bytes() == fixture.read_bytes(), "installed payload matches source")
        check(run("stop").returncode == 0 and wait_clean(), "installed supervisor stops")
    finally:
        run("stop")
print(f"{checks} lifecycle checks passed")
