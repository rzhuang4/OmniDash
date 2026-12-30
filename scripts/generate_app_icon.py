#!/usr/bin/env python3
"""Generate a sleek 1024x1024 RGB PNG AppIcon for OmniDash using Python stdlib."""

import math
import os
import struct
import zlib


def clamp(v: float, lo: float = 0.0, hi: float = 1.0) -> float:
    return lo if v < lo else (hi if v > hi else v)


def smoothstep(edge0: float, edge1: float, x: float) -> float:
    t = clamp((x - edge0) / (edge1 - edge0))
    return t * t * (3.0 - 2.0 * t)


def make_png(width: int, height: int, rgb_bytes: bytes) -> bytes:
    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    raw_rows = bytearray()
    stride = width * 3
    for y in range(height):
        raw_rows.append(0)  # Filter type 0 (None)
        raw_rows.extend(rgb_bytes[y * stride : (y + 1) * stride])

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)  # 8-bit RGB
    idat = zlib.compress(bytes(raw_rows), level=6)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")


def render_icon(size: int = 1024) -> bytes:
    buf = bytearray(size * size * 3)
    inv_s = 1.0 / float(size)
    idx = 0

    for y in range(size):
        ny = (y + 0.5) * inv_s  # 0 top .. 1 bottom
        for x in range(size):
            nx = (x + 0.5) * inv_s  # 0 left .. 1 right
            dx = nx - 0.5
            dy = ny - 0.5
            r_center = math.sqrt(dx * dx + dy * dy)

            # Deep obsidian glass radial backdrop
            bg = smoothstep(0.75, 0.05, r_center)
            r = 8.0 + 14.0 * bg
            g = 12.0 + 26.0 * bg
            b = 22.0 + 46.0 * bg

            # Subtle horizon glow near ny = 0.52
            horizon_dist = abs(ny - 0.48)
            h_glow = math.exp(-(horizon_dist * horizon_dist) / 0.012) * smoothstep(0.56, 0.0, abs(dx))
            r += 16.0 * h_glow
            g += 110.0 * h_glow
            b += 155.0 * h_glow

            # Glass arc HUD gauge ring at top
            ring_r = math.sqrt(dx * dx + (ny - 0.50) ** 2)
            angle = math.atan2(ny - 0.50, dx)  # -pi..pi
            if angle < -0.15 and angle > -math.pi + 0.15:
                ring_alpha = math.exp(-((ring_r - 0.34) ** 2) / 0.00018)
                t_ang = clamp((angle + math.pi - 0.15) / (math.pi - 0.30))
                # Cyan -> Emerald -> Amber gradient along arc
                rr = 40.0 * (1.0 - t_ang) + 255.0 * t_ang
                gg = 220.0 * (1.0 - t_ang * 0.25) + 165.0 * t_ang * 0.25
                bb = 255.0 * (1.0 - t_ang) + 60.0 * t_ang
                r = r * (1.0 - 0.85 * ring_alpha) + rr * (0.85 * ring_alpha)
                g = g * (1.0 - 0.85 * ring_alpha) + gg * (0.85 * ring_alpha)
                b = b * (1.0 - 0.85 * ring_alpha) + bb * (0.85 * ring_alpha)

            # Perspective 3D road lane lines converging at (0.5, 0.40)
            if ny > 0.43:
                depth = (ny - 0.41) / 0.59
                road_half_w = 0.03 + 0.44 * (depth ** 1.15)
                adx = abs(dx)
                line_w = 0.006 + 0.018 * depth

                # Subtle lane asphalt tint
                if adx < road_half_w:
                    asphalt = 0.18 * smoothstep(0.0, 0.25, depth)
                    r = r * (1.0 - asphalt) + 22.0 * asphalt
                    g = g * (1.0 - asphalt) + 34.0 * asphalt
                    b = b * (1.0 - asphalt) + 52.0 * asphalt

                # Outer cyan lane rails
                rail_dist = abs(adx - road_half_w)
                rail_a = math.exp(-(rail_dist * rail_dist) / (line_w * line_w)) * smoothstep(0.0, 0.15, depth)
                r += 20.0 * rail_a
                g += 205.0 * rail_a
                b += 255.0 * rail_a

                # Center dashed divider (glowing white-cyan)
                dash_phase = math.sin(depth * 24.0)
                if dash_phase > 0.15:
                    center_w = 0.004 + 0.010 * depth
                    c_a = math.exp(-(adx * adx) / (center_w * center_w)) * smoothstep(0.05, 0.35, depth) * 0.7
                    r += 160.0 * c_a
                    g += 230.0 * c_a
                    b += 255.0 * c_a

            # Minimalist glowing navigation chevron (ego vehicle marker)
            cy = ny - 0.68
            if -0.14 < cy < 0.10:
                adx = abs(dx)
                # Outer chevron edges: slope adx ≈ (cy + 0.12) * 0.92
                upper_edge = abs(adx - (cy + 0.12) * 0.92)
                lower_edge = abs(adx - (cy + 0.03) * 0.85)
                in_wedge = (adx <= (cy + 0.12) * 0.92) and (adx >= (cy + 0.03) * 0.85) and (cy > -0.12) and (cy < 0.07)
                if in_wedge:
                    r = r * 0.15 + 56.0 * 0.85
                    g = g * 0.15 + 235.0 * 0.85
                    b = b * 0.15 + 255.0 * 0.85
                edge_glow = math.exp(-(upper_edge * upper_edge) / 0.00018) * (1.0 if -0.125 < cy < 0.075 else 0.0)
                edge_glow += math.exp(-(lower_edge * lower_edge) / 0.00018) * (1.0 if -0.03 < cy < 0.075 else 0.0)
                r += 40.0 * edge_glow * 0.5
                g += 190.0 * edge_glow * 0.5
                b += 255.0 * edge_glow * 0.5

            # Amber HUD accent dot at center-top (sensor eye)
            eye_r = math.sqrt(dx * dx + (ny - 0.31) ** 2)
            eye_a = math.exp(-(eye_r * eye_r) / 0.00045)
            r = r * (1.0 - eye_a) + 255.0 * eye_a
            g = g * (1.0 - eye_a) + 188.0 * eye_a
            b = b * (1.0 - eye_a) + 46.0 * eye_a

            buf[idx] = int(clamp(r / 255.0) * 255.0)
            buf[idx + 1] = int(clamp(g / 255.0) * 255.0)
            buf[idx + 2] = int(clamp(b / 255.0) * 255.0)
            idx += 3

    return make_png(size, size, bytes(buf))


def main() -> None:
    out_path = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "Apps",
        "OmniDashApp",
        "Assets.xcassets",
        "AppIcon.appiconset",
        "AppIcon.png",
    )
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    png_bytes = render_icon(1024)
    with open(out_path, "wb") as f:
        f.write(png_bytes)
    print(f"Generated {out_path} ({len(png_bytes)} bytes, 1024x1024 RGB PNG)")


if __name__ == "__main__":
    main()
