"""Deterministic ridgeline terrain for the landing page hero (inline SVG)."""
import math

W, H, N, STEP = 1600, 480, 26, 11


def terrain(x, z):
    peaks = ((0.63, 0.50, 1.00, 0.075, 0.20), (0.50, 0.42, 0.55, 0.10, 0.22),
             (0.77, 0.58, 0.62, 0.06, 0.18), (0.30, 0.55, 0.30, 0.12, 0.30),
             (0.90, 0.40, 0.28, 0.08, 0.25), (0.12, 0.62, 0.18, 0.10, 0.30))
    h = 0.0
    for px, pz, a, sx, sz in peaks:
        h += a * math.exp(-((x - px) ** 2 / (2 * sx * sx) + (z - pz) ** 2 / (2 * sz * sz)))
    h += 0.018 * math.sin(x * 61 + z * 9) + 0.012 * math.sin(x * 137 - z * 23)
    return max(h, 0.0)


def svg():
    paths = []
    for i in range(N):
        z = i / (N - 1)
        base = 210 + i * STEP
        pts = []
        for k in range(81):  # 20 px steps, whole pixels: the home page stays small
            x = k / 80
            pts.append(f"{x * W:.0f} {base - terrain(x, z) * 250:.0f}")
        d = "M" + " ".join(pts) + f" {W} {H} 0 {H}Z"
        paths.append(f'<path pathLength="1" d="{d}"/>')
    groups = (paths[:13], paths[13:20], paths[20:])
    body = "".join(f'<g class="r{i + 1}">' + "".join(g) + "</g>" for i, g in enumerate(groups))
    return (f'<svg class="ridges" viewBox="0 0 {W} {H}" preserveAspectRatio="none" '
            f'aria-hidden="true" focusable="false">' + body + "</svg>")


if __name__ == "__main__":
    print(svg())
