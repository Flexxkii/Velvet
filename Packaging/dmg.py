"""Build and check the drag-to-install window without launching Finder."""

import sys
from pathlib import Path

from dmgbuild import build_dmg
from ds_store import DSStore
from mac_alias import Alias

VOLUME = "Velvet"
# Finder includes the title bar and any user-enabled bottom bars in these bounds.
WINDOW = ((160, 120), (720, 524))
POSITIONS = {"Velvet.app": (174, 215), "Applications": (546, 215)}
ICON_SIZE = 124


def build(output, app, background):
    settings = {
        "format": "UDZO",
        "files": [app],
        "symlinks": {"Applications": "/Applications"},
        "icon": "Packaging/AppIcon.icns",
        "background": background,
        "window_rect": WINDOW,
        "icon_locations": POSITIONS,
        "icon_size": ICON_SIZE,
        "text_size": 14,
    }
    # Let Finder decide whether to show .app. Forcing it writes FinderInfo
    # to the signed bundle, which fails strict signature verification.
    # Background.tiff already contains both standard and Retina representations.
    build_dmg(output, VOLUME, settings=settings, lookForHiDPI=False)


def check(field, actual, expected):
    if actual != expected:
        sys.exit(f"Invalid DMG {field}: expected {expected!r}, got {actual!r}")


def verify(mount):
    with DSStore.open(f"{mount}/.DS_Store", "r") as store:
        check("view", store["."]["icvl"], (b"type", b"icnv"))
        window = store["."]["bwsp"]
        bounds = str(WINDOW).replace("(", "{").replace(")", "}")
        check("window bounds", window["WindowBounds"], bounds)
        for key in ("ShowSidebar", "ShowToolbar", "ShowStatusBar", "ShowPathbar"):
            check(key, window[key], False)
        for name, position in POSITIONS.items():
            check(name, store[name]["Iloc"], position)

        icons = store["."]["icvp"]
        check("arrangement", icons["arrangeBy"], "none")
        check("icon size", icons["iconSize"], ICON_SIZE)
        check("labels below icons", icons["labelOnBottom"], True)
        check("background type", icons["backgroundType"], 2)
        alias = Alias.from_bytes(icons["backgroundImageAlias"])
        background = Path(mount) / ".background.tiff"
        check("volume", alias.volume.name, VOLUME)
        check("background path", alias.target.posix_path, "/" + background.name)
        check("background file ID", alias.target.cnid, background.stat().st_ino)


if __name__ == "__main__":
    if sys.argv[1] == "build":
        build(*sys.argv[2:])
    elif sys.argv[1] == "verify":
        verify(*sys.argv[2:])
    else:
        sys.exit("Use build <output.dmg> <app> <background.tiff> or verify <mountpoint>")
