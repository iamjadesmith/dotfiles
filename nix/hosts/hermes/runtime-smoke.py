"""Exercise real Hermes discovery without production scripts, profiles or deliveries."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import urllib.request


def check():
    from browser.launcher import launch_chromium, stop_browser
    from cron.scheduler_script import _run_job_script
    from hermes_cli.browser_runtime import chromium_executable

    scripts = Path(os.environ["HERMES_HOME"]) / "scripts"
    scripts.mkdir(parents=True, exist_ok=True)
    probe = scripts / "probe.py"
    probe.write_text('import ssl, sqlite3; print("cron-ok")\n')
    ok, result = _run_job_script(probe.name)
    if not ok or result.strip() != "cron-ok":
        raise RuntimeError(f"Default cron failed: {result[:300]}")
    print("Default Python cron OK", flush=True)
    for tool in ("node", "python3", "curl"):
        subprocess.run([tool, "--version"], check=True, stdout=subprocess.DEVNULL, timeout=10)
    if not (chromium_executable() or "").startswith("/nix/store/"):
        raise RuntimeError("Expected a Nix-managed Chromium")
    key = "nixos-runtime-check"
    try:
        browser, error = launch_chromium(key, headed=False, timeout=20)
        if not browser or not browser.owned:
            raise RuntimeError(error or "No private browser")
        with urllib.request.urlopen(browser.http_url.rstrip("/") + "/json/version", timeout=5) as r:
            print("Hermes browser OK:", json.load(r)["Browser"])
    finally:
        stop_browser(key)


if __name__ == "__main__":
    # Keep normal tool discovery but never use the live profile for the probe.
    os.environ.setdefault("HERMES_RUNTIME_DIR", str(Path.home() / ".hermes/tools"))
    with tempfile.TemporaryDirectory() as tmp:
        os.environ.update(HOME=tmp, HERMES_HOME=tmp + "/.hermes", XDG_CACHE_HOME=tmp + "/cache",
                          XDG_CONFIG_HOME=tmp + "/config", XDG_DATA_HOME=tmp + "/data")
        check()
