# /// script
# requires-python = ">=3.10"
# dependencies = ["ds-store==1.3.1", "mac-alias==2.2.2"]
# ///
"""Set Finder's icon view on the disk image without automating Finder."""

import argparse
from pathlib import Path

import mac_alias
from ds_store import DSStore

MOUNT = "/Volumes/Mysterium"
BACKGROUND = ".background/installer.tiff"
IMAGE_PATH = list(Path(MOUNT, BACKGROUND).parts[1:])
POSITIONS = {"Mysterium.app": (166, 220), "Applications": (514, 220)}
WINDOW = {
    "WindowBounds": "{{160, 120}, {680, 416}}",
    "ShowToolbar": False,
    "ShowSidebar": False,
    "ContainerShowSidebar": False,
    "ShowPathbar": False,
    "ShowStatusBar": False,
    "ShowTabView": False,
    "ShowPreviewPane": False,
    "SidebarWidth": 0,
}
VIEW = {
    "viewOptionsVersion": 1,
    "backgroundType": 2,
    "arrangeBy": "none",
    "gridOffsetX": 0.0,
    "gridOffsetY": 0.0,
    "gridSpacing": 100.0,
    "iconSize": 112.0,
    "textSize": 13.0,
    "labelOnBottom": True,
    "showIconPreview": True,
    "showItemInfo": False,
    "scrollPositionX": 0.0,
    "scrollPositionY": 0.0,
}


def write(volume):
    # Record the volume and file IDs on the assembled filesystem. Replace
    # the private build mount point in both forms of Finder's image reference.
    image = str(volume / BACKGROUND)
    alias = mac_alias.Alias.for_file(image)
    alias.volume.posix_path = MOUNT
    bookmark = mac_alias.Bookmark.for_file(image)
    bookmark[mac_alias.kBookmarkVolumePath] = MOUNT
    bookmark[mac_alias.kBookmarkVolumeURL] = mac_alias.URL("file://" + MOUNT + "/")
    # Use an absolute Finder bookmark. The /Volumes directory belongs to
    # the destination Mac, so leave its file ID unspecified.
    bookmark[mac_alias.kBookmarkPath] = IMAGE_PATH
    bookmark[mac_alias.kBookmarkCNIDPath] = [0, volume.stat().st_ino] + bookmark[mac_alias.kBookmarkCNIDPath]
    del bookmark.tocs[0][1][mac_alias.kBookmarkContainingFolder]
    with DSStore.open(str(volume / ".DS_Store"), "w+") as store:
        store["."]["vSrn"] = ("long", 1)
        store["."]["icvl"] = ("type", b"icnv")
        store["."]["bwsp"] = WINDOW
        store["."]["icvp"] = dict(VIEW, backgroundImageAlias=alias.to_bytes())
        store["."]["pBBk"] = bookmark
        for name, point in POSITIONS.items():
            store[name]["Iloc"] = point


def check(volume):
    visible = {p.name for p in volume.iterdir() if not p.name.startswith(".")}
    if visible != POSITIONS.keys() or (volume / "Applications").readlink() != Path("/Applications"):
        raise ValueError("Expected just Mysterium.app and a shortcut to /Applications")
    with DSStore.open(str(volume / ".DS_Store"), "r") as store:
        root = store["."]
        view = root["icvp"]
        alias = mac_alias.Alias.from_bytes(view.pop("backgroundImageAlias"))
        bookmark = root["pBBk"]
        if root["bwsp"] != WINDOW or view != VIEW or root["icvl"] != (b"type", b"icnv"):
            raise ValueError("Unexpected Finder window or icon view")
        if (alias.volume.posix_path != MOUNT or alias.target.posix_path != "/" + BACKGROUND
                or bookmark[mac_alias.kBookmarkVolumePath] != MOUNT
                or bookmark[mac_alias.kBookmarkPath] != IMAGE_PATH
                or bookmark[mac_alias.kBookmarkCNIDPath][-1] != (volume / BACKGROUND).stat().st_ino):
            raise ValueError("Broken Finder background reference")
        for name, point in POSITIONS.items():
            if store[name]["Iloc"] != point:
                raise ValueError(f"Wrong Finder position for {name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["write", "check"])
    parser.add_argument("volume", type=Path)
    args = parser.parse_args()
    if not args.volume.is_mount() or not (args.volume / "Mysterium.app").is_dir():
        parser.error("Expected a mounted Mysterium disk image")
    (write if args.action == "write" else check)(args.volume)
