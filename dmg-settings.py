# After build.sh: dmgbuild -s dmg-settings.py "Install Ink" dist/Ink.dmg
files = ["dist/Ink.app"]
symlinks = {"Applications": "/Applications"}
icon = "dist/Ink.app/Contents/Resources/InkBubble.icns"
window_rect = ((220, 160), (560, 284))
icon_size = 112
icon_locations = {"Ink.app": (138, 132), "Applications": (420, 132)}
background = "dist/installer.png"
