#!/usr/bin/env python3
"""Show the artifacts and the summaries of the threads in the Herdr app.

The layouts Herdr ships are read only, so "main" is cloned to "main-artifacts"
and two panels are added to the clone: the artifacts on the right, the summaries
at the bottom of the sidebar. A clone does not receive the changes Herdr makes to
"main"; `herdr-app do layout.switch --name main` goes back.

The app has to be running. Running this again changes nothing.
"""

import json
import os
import subprocess
from pathlib import Path

LAYOUT = "main-artifacts"
ARTIFACTS = "artifacts-panel"
THREADS = "threads-panel"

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
sheet = find(layout, "sheet")
lists = find(layout, "sidebar-lists")
if not find(lists, THREADS) or not find(sheet, ARTIFACTS):
    # Take out what an earlier version of this script added, then add it again.
    sheet["children"] = [c for c in sheet["children"] if c.get("id") != ARTIFACTS]
    lists["children"] = [c for c in lists["children"] if c.get("id") != THREADS]
    sheet["children"].append(
        # A column, as only rows, columns and stacks can have corners.
        {
            "id": ARTIFACTS,
            "type": "column",
            "size": {"px": 420},
            "min": 280,
            "max": 720,
            "children": [
                {
                    "id": f"{ARTIFACTS}-body",
                    "type": "block",
                    "content": {"mod": "artifacts", "props": {"part": "panel"}},
                }
            ],
        }
    )
    lists["children"].append(
        {
            "id": THREADS,
            "type": "block",
            "size": {"weight": 1.2},
            "min": 90,
            "content": {"mod": "threads"},
        }
    )
    # Make the artifacts follow the "Pane gaps" option like the Files panel does.
    for option in layout.get("options", {}).values():
        for patch in option.get("set", {}).values():
            for added in (ARTIFACTS, THREADS, "artifacts-list"):
                patch.pop(added, None)
            if "panel" in patch:
                patch[ARTIFACTS] = dict(patch["panel"])
    layout["title"] = "Herdr + Artifacts"
    path.write_text(json.dumps(layout, ensure_ascii=False, indent=2) + "\n")

subprocess.run(["herdr-app", "do", "layout.switch", "--name", LAYOUT], check=True)
