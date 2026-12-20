# Experiments and limitations

AnyScribble is a source prototype for macOS and iPadOS. The question I’m exploring is whether a spoken instruction and a few timed marks can explain an edit better than a screenshot alone.

## Try a small experiment

On the practice canvas, circle one card stack and say “move this”. Point at a different stack and say “over here”. Erase both marks before stopping. If you have a linked test chat, ask it to describe the source and destination without making changes. Repeat in the opposite direction. Correct answers in both directions help distinguish timing from a guess based on the final canvas.

## Current limits

- **Pairing** uses a 20-character one-time code. QR pairing is an idea for a future experiment. A scan should still leave the Mac user in control of when sharing starts.
- **Recording** can include other windows and earlier marks. Use a sample project first. A preview of the audio, selected frames, and destination could make sending easier to review.
- **Storage** is manual. See the [recording locations](README.md#mirror-and-record) and [queued media notes](GUIDE.md#agent-integration) before removing files.
- **Extend to iPad** uses a small bridge adapted from the local MacRemote project in [VirtualScreen.m](Mac/VirtualScreen.m). It depends on a private macOS API. Start with Mirror.

## Checks before distributing binaries

- [ ] Confirm the right to redistribute the MacRemote-derived bridge in [VirtualScreen.m](Mac/VirtualScreen.m) and its header under the project license. Keep a record of the source and required notices. Consider a Mirror-only build without private display APIs.
- [ ] Confirm the copyright credit, the [license](LICENSE) and how people should request commercial permission. Review the custom terms with counsel before relying on them for paid licensing. Check permissions for any outside contributions separately.
- [ ] Review release archives and their contents. Check author emails, screenshots, sample data, signing details, credentials and recorded media. Removing a file in a later commit leaves earlier versions in history.
- [ ] Have someone run the [quick start](README.md) from a fresh clone on another Mac with their own signing team. Try the first session without Codex installed.
- [ ] On a physical iPad and Mac, verify one-time pairing, permission denial and recovery, Mirror, Pencil alignment after zoom, audio sync, saved files, and disconnect during recording. Verify that Pencil clicks start off and turn off at session end.
- [ ] Check **Save only** and **Send All** separately with a disposable chat and synthetic content. Verify that retry cannot send twice, the destination stays fixed during a take, and queued files can be found and removed.
