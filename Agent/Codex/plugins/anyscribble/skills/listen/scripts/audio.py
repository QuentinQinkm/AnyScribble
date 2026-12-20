"""Emit one lossless WAV segment for a Codex audio tool. No playback or network."""
import argparse
import base64
import io
import wave
from pathlib import Path
from uuid import UUID


def segment(folder, start):
    source = folder / "voice.wav"
    if folder.is_symlink() or source.is_symlink() or not source.is_file():
        raise ValueError("Missing original WAV or unexpected link")
    with wave.open(str(source), "rb") as recording:
        rate = recording.getframerate()
        if (rate, recording.getnchannels(), recording.getsampwidth()) != (24000, 1, 2):
            raise ValueError("Expected an AnyScribble 24 kHz mono PCM recording")
        if not 0 <= start * rate < recording.getnframes():
            raise ValueError("Start outside recording")
        recording.setpos(start * rate)
        count = min(12 * rate, recording.getnframes() - start * rate)
        pcm = recording.readframes(count)
        if len(pcm) != count * 2:
            raise ValueError("Incomplete recording")
    output = io.BytesIO()
    with wave.open(output, "wb") as chunk:
        chunk.setparams((1, 2, rate, count, "NONE", ""))
        chunk.writeframes(pcm)
    return output.getvalue()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("take", type=UUID)
    parser.add_argument("start", type=int)
    args = parser.parse_args()
    root = Path.home() / "Library/Application Support/AnyScribble/Takes"
    try:
        print(base64.b64encode(segment(root / str(args.take).upper(), args.start)).decode("ascii"))
    except (OSError, ValueError, wave.Error, EOFError) as error:
        parser.error(str(error))
