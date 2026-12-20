# AnyScribble for Codex

## Install on Mac

From a source checkout, run `"./Agent/Codex/Install AnyScribble.command"` from the repository root. If you have **AnyScribble-Codex.zip**, unzip it and open **Install AnyScribble.command** inside the Codex folder. Keep the files together until installation finishes. The installer requires Python 3 at `/usr/bin/python3` and a Codex CLI with local plugin support. It saves a copy under `~/Library/Application Support/AnyScribble/CodexPlugin` and registers it through the Codex plugin commands. You can delete the extracted folder afterward.

Use [Link Chat and Send All](../GUIDE.md#agent-integration) as usual. The [listen skill](Codex/plugins/anyscribble/skills/listen/SKILL.md) helps the online session follow the original audio and timed Pencil marks. If a chat hasn't picked up the plugin, restart the desktop app and reopen the chat. Check installation with `codex plugin list --marketplace anyscribble-local`. The full skill name is `anyscribble:listen`.

The Mac app still pairs the iPad and delivers the selected take. This package adds no background process, hook, local speech model, or extra agent. It requires a session that can access the recording and process audio. The optional helpers read a selected WAV in lossless 12-second pieces and report pen geometry for a time window. The session may send that media to the online model. The separate MCP server below is optional.

## Build and verify

Run `Agent/package-codex.sh` for the ZIP including the project license under `build/`. Increase the plugin version in `Codex/plugins/anyscribble/plugin.json` when shipping changes. Use `python3 Tests/CodexPluginCheck.py` for installation and lossless audio tests in a temporary profile. `Tests/PluginTake.sh build/new-test` makes a randomized spoken request and two marked frames in a fresh test directory without recording or queueing anything. Listen and inspect the selected key before checking `answer.json`.

To remove the plugin, run `codex plugin remove anyscribble@anyscribble-local` followed by `codex plugin marketplace remove anyscribble-local`. Recordings stay in place.

## One-take agent bridge

This experimental local MCP server reads one completed MOV file and its matching JSONL. Select the file when launching the server. Agents cannot select a different path through any of its tools, list directories, operate the Mac or start a recording. Content returned to the client may be processed by that client's model provider.

Use the iPad share button to copy the pair of files to your Mac. Keep the same base name. The bridge requires macOS, Apple's Swift command-line tools and uv. Running it for the first time may download the Python MCP SDK and its dependencies.

For a local MCP client, use the full path to uv as the command and these arguments, substituting the two absolute paths.

```text
run
/path/to/AnyScribble/Agent/lecture.py
/path/to/Take.mov
```

The process speaks MCP over standard input/output. To switch takes, stop it, change the movie path and reconnect. Only enable it in a client you trust. AnyScribble does not install the server into your agent configuration.

| Tool | Evidence |
| --- | --- |
| take_overview | Initial state, action counts and first 300 significant events |
| stroke_paths | Ordered start/end points, bounds, and edit times in a window, 24 entries per page |
| events | Timestamped raw records for a time window, 150 per page |
| frame_at | JPEG of the canvas from the movie at a requested second |
| listen | WAV audio for 0.1 to 12 seconds where the client supports audio results |

Example request to a connected agent

> Inspect this take. Identify what I meant by “this” each time I said it. Match the audio to the strokes, look at the frame just before each erase or clear, and distinguish corrections from approvals. Give me a proposed edit list before changing anything.

For a protocol check with a simulator take that contains at least one second of test audio, run `uv run Tests/AgentCheck.py /path/to/Take.mov` from the project root. This launches a local test client. It does not test any specific desktop chat UI.

## Integration choices

[Codex MCP](https://learn.chatgpt.com/docs/extend/mcp?surface=cli) supports a local tool server. This lets an agent pull selected evidence into its conversation. It does not add a button to the desktop composer or silently submit a new message to a current thread. The bridge serves evidence on demand and starts a Swift process per media request. It is for review after recording.

The separate [Send All workflow](../GUIDE.md#agent-integration) uses the Codex app server directly for an existing chat. It sends microphone audio with timestamped keyframes or queues a local reference when the desktop owns the chat. This MCP bridge remains optional for inspecting a full movie and timed ink history.
