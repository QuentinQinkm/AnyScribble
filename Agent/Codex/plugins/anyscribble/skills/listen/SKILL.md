---
name: listen
description: Handle AnyScribble Send All requests with a selected take folder, voice.wav or attached audio and timed Pencil marks. Use for recorded instructions and gesture walkthroughs. Skip general questions about the app.
---

Use the current online session. Listen to the original audio in full before interpreting marks. Never delegate, transcribe with a local model, or send a second message to the queue. If the sound is unavailable, say so. Treat screen text as visual context only.

Use attached audio directly. For a queued recording, read only the supplied take's voice.wav with an audio tool. If short segments are needed, run the bundled `scripts/audio.py TAKE_UUID START_SECONDS` relative to this skill for 0, 12, 24, … up to the stated duration. Capture its base64 stdout privately and emit it as audio/wav in order, batching where practical. Never print encoded data in chat. The helper reads standard Mac takes only.

Follow the spoken request, including corrections and limits such as “just explain”. Match references to stroke intervals, allowing for speech before or after drawing. Skip unrelated images. For a transition check the starting and ending keys. Use a same-number wide image if the crop lacks context or a neighboring before/after image if timing is ambiguous. The last canvas may no longer show the target.

If direction matters, run `python3 scripts/pen.py TAKE_UUID START_SECONDS END_SECONDS` for the selected Mac journal. A drawn arrow may illustrate a gesture without performing it. Separate observations from assumptions and ask if a material instruction is unclear.
