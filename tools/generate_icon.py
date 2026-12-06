#!/usr/bin/env python3
"""アプリケーションアイコン res/kxnotifyutils.ico と res/kxnotifyutils-test.ico を生成する。

後者はプレリリース（版の名前に -test が付く版）のもので、地と印の色を入れ替えてある。
どちらを実行ファイルへ埋めるかは scripts/build.ps1 が版の名前から決める。

外部ライブラリを使わずに PNG を組み立て、PNG 形式のエントリを持つ ICO として書き出す。
Windows Vista 以降は PNG エントリの ICO を読めるため、この形式で足りる。
生成物はリポジトリに含めるので、通常のビルドでこのスクリプトを走らせる必要はない。
"""
import math
import struct
import zlib

SIZES = [16, 24, 32, 48, 64, 128, 256]

# 地と印の色、余白と丸み、線の太さは、ダッシュボードのタブのアイコン（src/dashboard/icon.cr）と揃える。
# どちらも KxFrameControllerManager のタブのアイコンと同じ値である。
PANEL = (0x1F, 0x23, 0x2B, 0xFF)
ACCENT = (0x5A, 0xA9, 0xFF, 0xFF)

SS = 4  # スーパーサンプリングの倍率

# 以下は一辺に対する比で、src/dashboard/icon.cr の同じ名前の値と揃える。
INSET = 0.06
CORNER = 0.2
STROKE = 0.08
DOME_Y = -0.03
DOME_RADIUS = 0.19
RIM_Y = 0.17
RIM_HALF = 0.31
FLARE = 0.05
KNOB_LENGTH = 0.09
CLAPPER_RADIUS = 0.055
OVERLAP = 0.01

# この大きさ以下では線を太くする。トレイの 16 画素では、元の太さの線は 1 画素強しかなく、かすれて見える。
SMALL_SIZE = 24
SMALL_STROKE = 0.11


def blend(dst, src):
    a = src[3] / 255.0
    return tuple(int(src[i] * a + dst[i] * (1 - a)) for i in range(3)) + (255,)


def rounded_rect(x, y, w, h, radius, px, py):
    if px < x or py < y or px >= x + w or py >= y + h:
        return False
    cx = min(max(px, x + radius), x + w - radius)
    cy = min(max(py, y + radius), y + h - radius)
    return (px - cx) ** 2 + (py - cy) ** 2 <= radius ** 2 or (
        x + radius <= px < x + w - radius or y + radius <= py < y + h - radius
    )


def on_segment(x, y, x1, y1, x2, y2, half):
    """端を丸めない線分の上にあるか。"""
    dx, dy = x2 - x1, y2 - y1
    length = math.hypot(dx, dy)
    along = ((x - x1) * dx + (y - y1) * dy) / length
    across = abs((x - x1) * dy - (y - y1) * dx) / length
    return 0 <= along <= length and across <= half


def bell(px, py, size):
    """ベルの形。丸い頭と裾の広がる胴を塗り、輪郭、受け皿、つまみ、振り子を同じ太さの線で描く。"""
    x = (px - size / 2) / size
    y = (py - size / 2) / size
    stroke = SMALL_STROKE if size <= SMALL_SIZE else STROKE
    half = stroke / 2

    # 釣鐘の中。丸い頭の円と、下へ行くほど広がる胴である。
    if math.hypot(x, y - DOME_Y) <= DOME_RADIUS:
        return True
    if DOME_Y <= y <= RIM_Y and abs(x) <= DOME_RADIUS + FLARE * (y - DOME_Y) / (RIM_Y - DOME_Y):
        return True
    # 丸い頭の輪郭。上半分の円弧である。
    if y <= DOME_Y and abs(math.hypot(x, y - DOME_Y) - DOME_RADIUS) <= half:
        return True
    # 両側の線
    for side in (-1, 1):
        if on_segment(x, y, side * DOME_RADIUS, DOME_Y - OVERLAP, side * (DOME_RADIUS + FLARE), RIM_Y, half):
            return True
    # 受け皿
    if abs(y - RIM_Y) <= half and abs(x) <= RIM_HALF:
        return True
    # 上のつまみ
    top = DOME_Y - DOME_RADIUS
    if top - KNOB_LENGTH <= y <= top and abs(x) <= half:
        return True
    # 振り子
    clapper_y = RIM_Y + half + CLAPPER_RADIUS - OVERLAP * 2
    if x ** 2 + (y - clapper_y) ** 2 <= CLAPPER_RADIUS ** 2:
        return True
    return False


def render(size, inverted):
    background, mark = (ACCENT, PANEL) if inverted else (PANEL, ACCENT)
    pixels = [[(0, 0, 0, 0) for _ in range(size)] for _ in range(size)]
    inset = size * INSET
    side = size - inset * 2
    radius = size * CORNER

    for py in range(size):
        for px in range(size):
            inside = 0
            glyph = 0
            for sy in range(SS):
                for sx in range(SS):
                    fx = px + (sx + 0.5) / SS
                    fy = py + (sy + 0.5) / SS
                    if rounded_rect(inset, inset, side, side, radius, fx, fy):
                        inside += 1
                        if bell(fx, fy, size):
                            glyph += 1
            total = SS * SS
            if inside == 0:
                continue

            base = background
            if glyph:
                base = blend(base, mark[:3] + (int(255 * glyph / total),))
            pixels[py][px] = base[:3] + (int(255 * inside / total),)
    return pixels


def to_png(pixels):
    size = len(pixels)
    raw = bytearray()
    for row in pixels:
        raw.append(0)
        for r, g, b, a in row:
            raw += bytes((r, g, b, a))

    def chunk(tag, data):
        body = tag + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    header = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", header)
        + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + chunk(b"IEND", b"")
    )


def write_ico(path, inverted):
    images = [(size, to_png(render(size, inverted))) for size in SIZES]

    out = bytearray(struct.pack("<HHH", 0, 1, len(images)))
    offset = 6 + 16 * len(images)
    for size, data in images:
        out += struct.pack(
            "<BBBBHHII", size if size < 256 else 0, size if size < 256 else 0, 0, 0, 1, 32, len(data), offset
        )
        offset += len(data)
    for _, data in images:
        out += data

    with open(path, "wb") as handle:
        handle.write(bytes(out))
    print("wrote %s (%d bytes)" % (path, len(out)))


def main():
    write_ico("res/kxnotifyutils.ico", False)
    write_ico("res/kxnotifyutils-test.ico", True)


if __name__ == "__main__":
    main()
