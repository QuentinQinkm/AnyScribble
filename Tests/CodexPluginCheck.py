"""Exercise the actual distributable in a temporary Codex profile, without a model call."""
import base64
from io import BytesIO
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from uuid import uuid4
import wave


def main(root):
    env = dict(os.environ, HOME=str(root), CODEX_HOME=str(root / ".codex"))
    Path(env["CODEX_HOME"]).mkdir()
    archive = Path(subprocess.check_output(["Agent/package-codex.sh"], text=True).strip())
    download = root / "Unzipped download"
    subprocess.run(["/usr/bin/unzip", "-q", archive, "-d", download], check=True)
    license_text = Path("LICENSE").read_bytes()
    assert (download / "Codex/LICENSE").read_bytes() == license_text
    for _ in range(2):
        subprocess.run([download / "Codex/Install AnyScribble.command"], env=env, check=True)
    assert (root / "Library/Application Support/AnyScribble/CodexPlugin/LICENSE").read_bytes() == license_text
    shutil.rmtree(download)
    info = json.loads(subprocess.check_output(["codex", "plugin", "list", "--marketplace",
                                               "anyscribble-local", "--json"], env=env))
    installed, = info["installed"]
    assert installed["pluginId"] == "anyscribble@anyscribble-local" and installed["enabled"]
    assert Path(installed["source"]["path"]).is_dir()
    server = subprocess.Popen(["codex", "app-server", "--stdio"], env=env, text=True,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    def rpc(i, method, params):
        server.stdin.write(json.dumps(dict(id=i, method=method, params=params)) + "\n")
        server.stdin.flush()
        for line in server.stdout:
            reply = json.loads(line)
            if reply.get("id") == i:
                return reply["result"]
        raise RuntimeError("No response from Codex")
    try:
        rpc(1, "initialize", {"clientInfo": {"name": "anyscribble_check", "version": "1.0.0"}})
        skills = rpc(2, "skills/list", {"cwds": [str(root)], "forceReload": True})["data"][0]["skills"]
        skill, = [s for s in skills if s["name"] == "anyscribble:listen"]
        assert skill["enabled"] and skill["pluginId"] == installed["pluginId"]
    finally:
        server.terminate()
        server.wait(timeout=5)
    print("PASS extracted installer, reinstall, removal of download, plugin discovery")
    scripts = Path(skill["path"]).parent / "scripts"
    take = str(uuid4()).upper()
    folder = root / "Library/Application Support/AnyScribble/Takes" / take
    folder.mkdir(parents=True)
    pcm = bytes(range(256)) * 4801
    with wave.open(str(folder / "voice.wav"), "wb") as f:
        f.setparams((1, 2, 24000, 0, "NONE", ""))
        f.writeframes(pcm)
    def read(uid, t):
        return subprocess.run(["/usr/bin/python3", "-B", scripts / "audio.py", uid, str(t)],
                              env=env, capture_output=True, timeout=8)
    joined = bytearray()
    for start in (0, 12, 24):
        part = read(take, start)
        part.check_returncode()
        with wave.open(BytesIO(base64.b64decode(part.stdout))) as f:
            assert f.getnframes() <= 12*24000
            joined += f.readframes(f.getnframes())
    assert joined == pcm
    assert all(read(take, t).returncode for t in (-1, 26))
    assert read("../invalid", 0).returncode
    (folder / "voice.wav").rename(folder / "saved.wav")
    (folder / "voice.wav").symlink_to("saved.wav")
    assert read(take, 0).returncode
    print("PASS three lossless segments, short tail, range, ID and file checks")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="AnyScribble plugin ") as folder:
        main(Path(folder))
