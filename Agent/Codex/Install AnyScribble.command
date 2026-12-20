#!/usr/bin/python3
"""Install this local marketplace with Codex's supported plugin commands."""
import json
from pathlib import Path
import shutil
import subprocess
import sys

SOURCE = Path(__file__).resolve().parent
DEST = Path.home() / "Library/Application Support/AnyScribble/CodexPlugin"
MARKET = "anyscribble-local"
ID = "anyscribble@" + MARKET
FILES = (
    "LICENSE",
    ".agents/plugins/marketplace.json",
    "plugins/anyscribble/plugin.json",
    "plugins/anyscribble/skills/listen/SKILL.md",
    "plugins/anyscribble/skills/listen/agents/openai.yaml",
    "plugins/anyscribble/skills/listen/scripts/audio.py",
    "plugins/anyscribble/skills/listen/scripts/pen.py",
)


def install():
    candidates = [Path.home() / ".local/bin/codex",
                  Path("/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"),
                  Path("/opt/homebrew/bin/codex"), Path("/usr/local/bin/codex")]
    codex = shutil.which("codex") or next((str(p) for p in candidates if p.is_file()), None)
    if not codex:
        raise SystemExit("Install the ChatGPT desktop app with Codex or Codex CLI, then run this installer again.")

    def plugin(*args):
        return json.loads(subprocess.check_output([codex, "plugin", *args, "--json"], text=True))

    for entry in plugin("marketplace", "list")["marketplaces"]:
        if entry["name"] == MARKET and Path(entry["root"]).resolve() != DEST.resolve():
            raise SystemExit(f"Another {MARKET} marketplace exists at {entry['root']}. No files changed.")
    for name in FILES:
        if not (SOURCE / name).is_file():
            raise SystemExit("Unzip the entire AnyScribble folder before running the installer.")
    for name in FILES:
        target = DEST / name
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.resolve() != (SOURCE / name).resolve():
            shutil.copyfile(SOURCE / name, target)
    plugin("marketplace", "add", str(DEST))
    result = plugin("add", ID)
    installed = Path(result["installedPath"])
    if not all((installed / Path(f).relative_to("plugins/anyscribble")).read_bytes() == (SOURCE / f).read_bytes()
               for f in FILES if f.startswith("plugins/")):
        raise SystemExit("The installed copy differs from this package. Check the Codex plugin version.")
    entries = plugin("list", "--marketplace", MARKET)["installed"]
    if not any(item["pluginId"] == ID and item["enabled"] for item in entries):
        raise SystemExit("Enable AnyScribble in Codex Plugins to finish setup.")
    print("AnyScribble installed and enabled in Codex.")
    print("Link your chat in AnyScribble on the Mac, then tap Send All on the iPad.")
    print("If your chat does not see the plugin yet, restart the desktop app.")


if __name__ == "__main__":
    try:
        install()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        sys.exit(f"Installation failed. Check that your Codex CLI supports local plugins. {error}")
