# python3 -m venv .build/disk && .build/disk/bin/pip install ds_store mac_alias
# .build/disk/bin/python Support/Disk/layout.py
from pathlib import Path

from ds_store import DSStore
from mac_alias import (Alias, TargetInfo, VolumeInfo, ALIAS_FIXED_DISK,
                       ALIAS_HFS_VOLUME_SIGNATURE, ALIAS_KIND_FILE, ALIAS_NO_CNID)
from mac_alias.utils import mac_epoch

# Refer to the picture by name at the root of the disk. File IDs and dates change on every build.
volume = VolumeInfo("Verso", mac_epoch, ALIAS_HFS_VOLUME_SIGNATURE, ALIAS_FIXED_DISK,
                    0, bytes(2), posix_path="/Volumes/Verso")
picture = TargetInfo(ALIAS_KIND_FILE, ".background.tiff", 2, ALIAS_NO_CNID, mac_epoch,
                     bytes(4), b"TIFF", folder_name="Verso", carbon_path="Verso:.background.tiff",
                     posix_path="/.background.tiff")
with DSStore.open(str(Path(__file__).with_name("Layout")), "w+") as disk:
    disk["."]["vSrn"] = ("long", 1)
    disk["."]["vstl"] = ("type", b"icnv")
    disk["."]["bwsp"] = dict(WindowBounds="{{160, 140}, {640, 400}}", ShowSidebar=False,
                             ShowToolbar=False, ShowStatusBar=False, ShowPathbar=False,
                             ShowTabView=False, ContainerShowSidebar=False, SidebarWidth=0)
    disk["."]["icvp"] = dict(viewOptionsVersion=1, arrangeBy="none", iconSize=128.0,
                             textSize=13.0, labelOnBottom=True, showItemInfo=False,
                             showIconPreview=True, gridSpacing=100.0, gridOffsetX=0.0,
                             gridOffsetY=0.0, scrollPositionX=0.0, scrollPositionY=0.0,
                             backgroundType=2, backgroundImageAlias=Alias(volume=volume, target=picture).to_bytes())
    disk["Verso.app"]["Iloc"] = (160, 188)
    disk["Applications"]["Iloc"] = (480, 188)
