# Working on AnyScribble

Start with the [simulator walkthrough](README.md#try-it-in-the-simulator). The Mac and iPad apps build from the same checkout. Keep them on the same revision when testing changes to the wire format.

## Where to make a change

| Path | Owns |
| --- | --- |
| [Pad](Pad) | Pencil input, viewport, live video, local recording and the session picker |
| [Mac](Mac) | Screen capture, desktop ink, pointer control, live recording and Codex delivery |
| [Shared](Shared) | Pairing, message formats, ink coordinates, audio and keyframe selection |
| [Agent](Agent) | Optional Codex plugin and one-take MCP server |
| [Tests](Tests) and [UITests](UITests) | Standalone checks and simulator workflows |

The Xcode project is checked in. Edit [project.yml](project.yml) for build settings or target membership, then run `xcodegen generate` at the root and review the project, schemes and plist changes together. The project was generated with XcodeGen 2.46.0. Keep signing details in [Local.xcconfig](README.md#run-on-your-own-ipad).

## Choose checks for the change

Run `./build-target.sh mac`, `./build-target.sh pad`, and `./Tests/Smoke.sh` first. The smoke checks use a loopback connection and synthetic drawing data. A connection error followed by a pass for the wrong pairing code is expected.

- **iPad controls** — Select an iPad simulator in Xcode and press **⌘U** with the AnyScribble scheme. The tests use simulated touch and a generated tone. Record the simulator model and OS with any failure.
- **Streaming or recording** — Follow the [codec and zoom checks](GUIDE.md#streaming-checks) and the [desktop movie checks](GUIDE.md#engineering-notes). The hardware codec checks need a compatible Mac.
- **Plugin** — Run `python3 Tests/CodexPluginCheck.py` with a compatible Codex CLI on PATH. It unpacks and reinstalls the ZIP in a temporary profile and verifies the audio helpers.
- **Delivery** — Run `python3 Tests/BridgeCheck.py` with Codex CLI and `zstd` available. It uses a temporary profile, synthetic audio, and a local model fixture. The separate SessionCheck reads real chat metadata. Keep it out of unattended checks.

## Sending a change

Describe the problem, steps to reproduce it, and what you tested. Mention any new permissions, files retained, or data sent off-device. Use the practice canvas for screenshots. Keep recordings, transcripts, chat IDs, pairing codes, signing credentials and unrelated projects out of commits and issue reports.

Submit only work you have the right to share under the [project license](LICENSE). Identify third-party material and include its license and attribution. Contributors keep their copyright. Discuss any additional commercial permissions separately before merging code that needs them.
