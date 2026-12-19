# SPDX-License-Identifier: GPL-2.0-or-later
"""Finder icon positions are in points, measured from the top left."""

import os

stage = os.environ["TIDEPORT_DMG_STAGE"]
app = os.path.join(stage, "Tideport.app")
format = "UDZO"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents", "Resources", "Tideport.icns")
background = os.path.join(stage, "background.png")
window_rect = ((220, 160), (620, 360))
icon_size = 108
text_size = 14
icon_locations = {"Tideport.app": (155, 188), "Applications": (465, 188)}
