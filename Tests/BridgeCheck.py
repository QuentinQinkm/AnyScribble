"""Exercise the installed Codex protocol with a temporary home and loopback-only model."""
import base64
import http.server
import json
import math
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import threading
import wave

requests = []


class Fixture(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.headers.get("Content-Encoding") == "zstd":
            body = subprocess.check_output(["zstd", "-d", "-c"], input=body)
        messages = [item for item in json.loads(body)["input"] if item.get("role") == "user"]
        requests.append(messages[-1]["content"])
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for event in ("response.created", "response.completed"):
            result = {"type": event, "response": {"id": "fixture", "status": "completed", "output": []}}
            if event == "response.completed":
                result["response"]["usage"] = {
                    "input_tokens": 123, "output_tokens": 7, "total_tokens": 130,
                    "input_tokens_details": {"cached_tokens": 23},
                    "output_tokens_details": {"reasoning_tokens": 3},
                }
            self.wfile.write(f"event: {event}\ndata: {json.dumps(result)}\n\n".encode())


def main(root):
    server = http.server.HTTPServer(("127.0.0.1", 0), Fixture)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    home = root / "codex"
    home.mkdir()
    (home / "config.toml").write_text(f"""model = "gpt-6.3-astra"
model_provider = "fixture"
sandbox_mode = "read-only"
[model_providers.fixture]
name = "local fixture"
base_url = "http://127.0.0.1:{server.server_port}/v1"
wire_api = "responses"
requires_openai_auth = false
""")
    env = dict(HOME=str(root), CODEX_HOME=str(home), PATH="/opt/homebrew/bin:/usr/bin:/bin",
               TMPDIR=str(root), NO_PROXY="127.0.0.1", no_proxy="127.0.0.1", ANYSCRIBBLE_FIXTURE="1")
    wav = root / "voice.wav"
    with wave.open(str(wav), "wb") as w:
        w.setparams((1, 2, 24000, 0, "NONE", "not compressed"))
        w.writeframes(b"".join(struct.pack("<h", int(6000 * math.sin(n / 9))) for n in range(24000 * 9)))
    jpg = root / "frame.jpg"
    subprocess.run(["sips", "-s", "format", "jpeg", "-Z", "128", "Notes/ZoomedWidths.png", "--out", jpg],
                   stdout=subprocess.DEVNULL, check=True)
    runner = root / "check"
    subprocess.run(["swiftc", "Shared/Ink.swift", "Shared/Link.swift", "Shared/AgentSignal.swift", "Shared/Moments.swift", "Mac/TakeReport.swift", "Mac/ChatQueue.swift",
                    "Tests/QueueCheck.swift", "-o", runner], check=True)
    cli = shutil.which("codex")
    process = subprocess.Popen([cli, "app-server", "--stdio"], cwd=root, env=env, text=True,
                               stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)

    def call(i, method, params):
        process.stdin.write(json.dumps(dict(id=i, method=method, params=params)) + "\n")
        process.stdin.flush()
        for line in process.stdout:
            event = json.loads(line)
            if event.get("id") == i:
                return event["result"]
        raise RuntimeError("Fixture stopped")

    try:
        call(1, "initialize", dict(clientInfo=dict(name="fixture", version="1")))
        thread = call(2, "thread/start", {"cwd": str(root)})["thread"]["id"]
        call(3, "turn/start", dict(threadId=thread, input=[dict(type="text", text="Seed message")]))
        for line in process.stdout:
            if json.loads(line).get("method") == "turn/completed":
                break
        # The first writer remains open. Exercise the same conflict as a desktop chat.
        subprocess.run([runner, thread, wav, jpg, cli, "queued"], cwd=root, env=env, timeout=25, check=True)
        queued = list((root / "reports").glob("*/voice.wav"))
        assert len(queued) == 1 and queued[0].read_bytes() == wav.read_bytes()
        print("PASS · active writer queued a local reference and preserved the original WAV")
    finally:
        process.terminate()
        process.wait(timeout=5)
    subprocess.run([runner, thread, wav, jpg, cli], cwd=root, env=env, timeout=25, check=True)
    server.shutdown()
    assert len(requests) >= 2
    parts = {item["type"]: item for item in requests[-1]}
    assert base64.b64decode(parts["input_audio"]["audio_url"].split(",", 1)[1]) == wav.read_bytes()
    assert parts["input_image"]["image_url"].startswith("data:image/")
    stats = [json.loads(f.read_text()) for f in (root / "reports").glob("*.json")]
    assert {x["phase"] for x in stats} == {"queued", "completed"}
    for result in stats:
        if result["phase"] == "completed":
            assert result["observedModelCalls"][-1]["totalTokens"] == 130, result
        else:
            assert "observedModelCalls" not in result
    print("PASS · per-take duration and model usage separated from queue receipts")
    print("PASS · resumed isolated chat, received byte-identical WAV and attached image in one turn")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        main(Path(tmp))
