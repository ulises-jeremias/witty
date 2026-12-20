"""Exercise the Windows desktop build outside the checkout on an x64 CI runner."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile


with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"]) as temp:
    root = Path(temp)
    install = root.parent / "witty"
    if os.environ.get("RELEASE_TAG"):
        with zipfile.ZipFile(root.parent / "witty-windows-x86_64.zip") as archive:
            archive.extractall(root)
    else:
        shutil.copytree(install, root / "witty")
    exe = root / "witty/bin/witty.exe"
    # The hosted runner lacks hardware OpenGL. Keep Mesa out of the release.
    for dll in ("opengl32.dll", "libgallium_wgl.dll"):
        shutil.copy(root.parent / "witty-mesa/x64" / dll, exe.parent)
    env = dict(os.environ, GALLIUM_DRIVER="llvmpipe")
    env.pop("SHELL", None)
    work = root / "shell directory"
    work.mkdir()
    (work / "probe.cmd").write_text("@echo ready>started.txt\n", encoding="ascii")
    image = root / "terminal.png"
    result = subprocess.run(
        [exe, f"--screenshot={image}", f"--working-directory={work}",
         "-e", env["COMSPEC"], "/d", "/k", "probe.cmd"],
        cwd=root, env=env, capture_output=True, timeout=45,
    )
    if result.returncode:
        print(result.stderr.decode(errors="replace"))
        result.check_returncode()
    if (work / "started.txt").read_bytes().strip() != b"ready":
        raise RuntimeError("Shell did not start in the requested working directory")
    if not image.read_bytes().startswith(b"\x89PNG\r\n\x1a\n"):
        raise RuntimeError("Witty did not render a terminal screenshot")

    # Explorer starts the GUI without arguments or an attached console.
    with subprocess.Popen([exe], cwd=exe.parent, env=env,
                          creationflags=subprocess.DETACHED_PROCESS) as app:
        try:
            status = app.wait(timeout=5)
        except subprocess.TimeoutExpired:
            # The child shell can keep the extracted bin directory open.
            subprocess.run(["taskkill", "/PID", str(app.pid), "/T", "/F"],
                           check=True, timeout=15)
        else:
            raise RuntimeError(f"Default terminal closed during startup ({status})")
