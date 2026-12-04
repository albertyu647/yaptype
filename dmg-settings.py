# The yaptype disk image's window, for dmgbuild (make-dmg.sh runs it): yaptype on the left, an arrow
# drawn in the background, the Applications folder on the right. Positions are icon centres in points
# and match art/dmg-background.svg.
import os.path

app = defines.get("app", "dist/yaptype.app")  # noqa: F821 (dmgbuild provides `defines`)
name = os.path.basename(app)

format = "ULFO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
hide_extensions = [name]

icon = "art/yaptype.icns"  # the mounted disk's icon in Finder and on the desktop
background = "art/dmg-background.png"  # dmgbuild adds art/dmg-background@2x.png for Retina screens

# Finder counts the title bar (28 pt) in the window's height, so 428 leaves 400 for the 640x400 background.
window_rect = ((240, 280), (640, 428))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
icon_size = 128
text_size = 13
icon_locations = {name: (170, 200), "Applications": (470, 200)}
