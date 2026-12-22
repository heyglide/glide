# Layout of the installer window, read by dmgbuild (see scripts/dmg.sh). The picture is scripts/dmg-background.swift.
format = "ULFO"
filesystem = "APFS"
files = ["build/Glide.app"]
symlinks = {"Applications": "/Applications"}
icon = "build/Glide.app/Contents/Resources/Glide.icns"
background = "build/dmg-background.tiff"
window_rect = ((200, 200), (660, 452))  # the 420 pt picture plus the title bar
default_view = "icon-view"
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
icon_size = 128
text_size = 13
icon_locations = {"Glide.app": (180, 205), "Applications": (480, 205)}
hide_extensions = ["Glide.app"]
