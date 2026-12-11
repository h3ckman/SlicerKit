#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Writes the sample's bundled model, TwistedHexagon.stl: a hexagonal prism 30 mm across
corners and 30 mm tall, twisted 60 degrees from bottom to top. Millimeters, Z up, a binary
STL with outward-facing triangles (counter-clockwise seen from outside).

    python3 Scripts/make-sample-model.py SlicingModels/Resources/TwistedHexagon.stl
"""
import math
import struct
import sys

RADIUS = 15.0      # mm, center to corner
HEIGHT = 30.0      # mm
TWIST = math.radians(60)
SIDES = 6
RINGS = 30         # one ring of corners per millimeter of height


def corner(ring, side):
    angle = 2 * math.pi * side / SIDES + TWIST * ring / RINGS
    return (RADIUS * math.cos(angle), RADIUS * math.sin(angle), HEIGHT * ring / RINGS)


def triangles():
    for ring in range(RINGS):
        for side in range(SIDES):
            a, b = corner(ring, side), corner(ring, side + 1)
            c, d = corner(ring + 1, side + 1), corner(ring + 1, side)
            yield a, b, c
            yield a, c, d
    bottom, top = (0.0, 0.0, 0.0), (0.0, 0.0, HEIGHT)
    for side in range(SIDES):
        yield bottom, corner(0, side + 1), corner(0, side)
        yield top, corner(RINGS, side), corner(RINGS, side + 1)


def normal(a, b, c):
    u = [b[i] - a[i] for i in range(3)]
    v = [c[i] - a[i] for i in range(3)]
    n = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
    length = math.sqrt(sum(x * x for x in n)) or 1.0
    return tuple(x / length for x in n)


def signed_volume(faces):
    return sum(
        a[0] * (b[1] * c[2] - b[2] * c[1]) - a[1] * (b[0] * c[2] - b[2] * c[0]) + a[2] * (b[0] * c[1] - b[1] * c[0])
        for a, b, c in faces) / 6


def main(path):
    faces = list(triangles())
    assert signed_volume(faces) > 0, "triangles must face outward"
    with open(path, "wb") as out:
        out.write(b"SlicerKit sample: twisted hexagon, mm, Z up".ljust(80, b" "))
        out.write(struct.pack("<I", len(faces)))
        for a, b, c in faces:
            out.write(struct.pack("<12fH", *normal(a, b, c), *a, *b, *c, 0))
    print(f"{path}: {len(faces)} triangles, {signed_volume(faces) / 1000:.2f} cm3")


if __name__ == "__main__":
    main(sys.argv[1])
