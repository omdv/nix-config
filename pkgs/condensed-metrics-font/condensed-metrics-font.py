#!/usr/bin/env python3
"""Expose Fira Sans Condensed's own tabular figures to Polybar's Xft renderer."""

import sys

from fontTools.ttLib import TTFont

font = TTFont(sys.argv[1])
tabular_digits = [
    "zero.tf", "one.tf", "two.tf", "three.tf", "four.tf",
    "five.tf", "six.tf", "seven.tf", "eight.tf", "nine.tf",
]

# Polybar pads tokens with ASCII spaces, so use the font's figure space.
for table in font["cmap"].tables:
    if table.isUnicode():
        table.cmap[ord(" ")] = "uni2007"
        for digit, glyph in enumerate(tabular_digits):
            table.cmap[ord("0") + digit] = glyph

# The original font reserves its family name for unmodified versions.
name_values = {
    1: "Condensed Metrics",
    3: "Condensed Metrics Regular",
    4: "Condensed Metrics Regular",
    6: "CondensedMetrics-Regular",
    16: "Condensed Metrics",
    21: "Condensed Metrics",
}
for record in font["name"].names:
    if record.nameID in name_values:
        record.string = name_values[record.nameID].encode(record.getEncoding())

font["CFF "].cff.fontNames[0] = "CondensedMetrics-Regular"
font.save(sys.argv[2])
