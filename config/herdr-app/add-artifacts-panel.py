#!/usr/bin/env python3
"""Show the files, pull requests, artifacts and summaries of the threads in the Herdr app.

The layouts Herdr ships are read only, so "main" is cloned to "main-artifacts"
and panels are added to the clone: the edited files, the pull requests and the
artifacts on the right, the summaries at the bottom of the sidebar. A clone does not
receive the changes Herdr makes to "main"; `herdr-app do layout.switch --name main`
goes back.

The app has to be running. Running this again changes nothing.
"""

import json
import os
import subprocess
from pathlib import Path

LAYOUT = "main-artifacts"
# The column on the right. It keeps the id it had when it only held the artifacts,
# and with it the width the app has saved.
SIDE = "artifacts-panel"
PANELS = [
    ("edited-panel", 1.5, {"mod": "edited"}),
    ("pulls-panel", 0.8, {"mod": "edited", "props": {"part": "pulls"}}),
    ("artifacts-list", 1, {"mod": "artifacts", "props": {"part": "panel"}}),
]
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
if not find(lists, THREADS) or not all(find(sheet, panel) for panel, _, _ in PANELS):
    # Take out what an earlier version of this script added, then add it again.
    sheet["children"] = [c for c in sheet["children"] if c.get("id") != SIDE]
    lists["children"] = [c for c in lists["children"] if c.get("id") != THREADS]
    sheet["children"].append(
        {
            "id": SIDE,
            "type": "column",
            "size": {"px": 420},
            "min": 280,
            "max": 720,
            "divider": {"width": 1, "color": "border"},
            "children": [
                # Columns, as only rows, columns and stacks can have corners.
                {
                    "id": panel,
                    "type": "column",
                    "size": {"weight": weight},
                    "min": 110,
                    "children": [{"id": f"{panel}-body", "type": "block", "content": content}],
                }
                for panel, weight, content in PANELS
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
    # Make the panels follow the "Pane gaps" option like the Files panel does.
    for option in layout.get("options", {}).values():
        for patch in option.get("set", {}).values():
            for added in (SIDE, THREADS, *(panel for panel, _, _ in PANELS)):
                patch.pop(added, None)
            if "panel" not in patch:
                continue
            gap = patch.get("sheet", {}).get("gap")
            patch[SIDE] = {"background": "chrome", "gap": gap, "divider": None}
            for panel, _, _ in PANELS:
                patch[panel] = dict(patch["panel"])
    layout["title"] = "Herdr + Artifacts"
    path.write_text(json.dumps(layout, ensure_ascii=False, indent=2) + "\n")

subprocess.run(["herdr-app", "do", "layout.switch", "--name", LAYOUT], check=True)
