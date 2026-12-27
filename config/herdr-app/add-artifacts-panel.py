#!/usr/bin/env python3
"""Show the artifacts mod as a panel on the right of the Herdr app.

The layouts Herdr ships are read only, so "main" is cloned to "main-artifacts"
and the panel is added to the clone. A clone does not receive the changes Herdr
makes to "main"; `herdr-app do layout.switch --name main` goes back.

The app has to be running. Running this again changes nothing.
"""

import json
import os
import subprocess
from pathlib import Path

LAYOUT = "main-artifacts"
PANEL = "artifacts-panel"

home = Path(os.environ.get("HERDR_APP_HOME", "~/.config/herdr-app")).expanduser()
path = home / "layouts" / f"{LAYOUT}.json"


def find(node, node_id):
    if node.get("id") == node_id:
        return node
    for child in node.get("children", []):
        found = find(child, node_id)
        if found:
            return found
    return None


if not path.exists():
    args = json.dumps({"name": "main", "as": LAYOUT})
    subprocess.run(["herdr-app", "do", "layout.clone", args], check=True)

layout = json.loads(path.read_text())
if not find(layout, PANEL):
    find(layout, "sheet")["children"].append(
        {
            # A column, as only rows, columns and stacks can have corners.
            "id": PANEL,
            "type": "column",
            "size": {"px": 340},
            "min": 260,
            "max": 640,
            "children": [
                {
                    "id": f"{PANEL}-body",
                    "type": "block",
                    "content": {"mod": "artifacts", "props": {"part": "panel"}},
                }
            ],
        }
    )
    # Make the panel follow the "Pane gaps" option like the Files panel does.
    for option in layout.get("options", {}).values():
        for patch in option.get("set", {}).values():
            if "panel" in patch:
                patch[PANEL] = dict(patch["panel"])
    layout["title"] = "Herdr + Artifacts"
    path.write_text(json.dumps(layout, ensure_ascii=False, indent=2) + "\n")

subprocess.run(["herdr-app", "do", "layout.switch", "--name", LAYOUT], check=True)
