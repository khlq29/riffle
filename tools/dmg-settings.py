# How Riffle's disk image looks, for dmgbuild (pip install dmgbuild), which ./build.sh release runs.
# The window shows the app and a link to Applications, with the arrow from
# tools/make-dmg-background.swift between them.
app = defines["app"]  # noqa: F821 (dmgbuild provides defines)

files = [app]
symlinks = {"Applications": "/Applications"}
icon = "Resources/Riffle.icns"
background = defines["background"]  # noqa: F821

format = "UDZO"
filesystem = "HFS+"
window_rect = ((200, 160), (640, 400))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
icon_size = 112
text_size = 13
icon_locations = {"Riffle.app": (170, 185), "Applications": (470, 185)}
