# /// script
# requires-python = ">=3.10"
# dependencies = ["mcp==1.30.0"]
# ///
"""End-to-end test using a simulator movie with generated audio."""
import asyncio
import base64
from pathlib import Path
import sys
from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client


async def check():
    script = Path(__file__).resolve().parents[1] / "Agent/lecture.py"
    server = StdioServerParameters(command=sys.executable, args=[str(script), sys.argv[1]])
    async with stdio_client(server) as streams, ClientSession(*streams) as session:
        await session.initialize()
        print([tool.name for tool in (await session.list_tools()).tools])
        data = await session.call_tool("take_overview", {})
        assert not data.isError, data.content
        print(data.content[0].text[:550])
        paths = await session.call_tool("stroke_paths", {"start": 0, "end": 1})
        assert not paths.isError and "entries" in paths.content[0].text
        assert (await session.call_tool("stroke_paths", {"start": -1, "end": 1})).isError
        raw = await session.call_tool("events", {"start": 0, "end": 1.0})
        assert not raw.isError and "start" in raw.content[0].text
        shot = await session.call_tool("frame_at", {"seconds": 0.2})
        assert not shot.isError, shot.content
        assert base64.b64decode(shot.content[0].data).startswith(b"\xff\xd8")
        sound = await session.call_tool("listen", {"start": 0.1, "length": 0.6})
        assert not sound.isError, sound.content
        audio = base64.b64decode(sound.content[0].data)
        assert audio.startswith(b"RIFF") and 56000 < len(audio) < 60000 and any(audio[256:])
        assert (await session.call_tool("frame_at", {"seconds": -1})).isError
        print("PASS • MCP timeline, stroke paths, events, JPEG, PCM audio, bounds")


asyncio.run(check())
