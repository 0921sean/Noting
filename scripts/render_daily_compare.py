#!/usr/bin/env python3
"""두 그림을 픽셀 단위로 견준다 — 실기기 공유 이미지와 render_daily 결과를 대조할 때 쓴다.

    scripts/render_daily_compare.py 기기.png out/planner_20261213.png            # 숫자만
    scripts/render_daily_compare.py 기기.png out/planner_20261213.png 대조.png   # 나란히 놓은 그림도

결과 그림은 [첫째 | 둘째 | 다른 곳] 세 칸이다. 셋째 칸에서 진한 빨강은 눈에 띄게 다른 픽셀
(색 차이 32 초과), 옅은 분홍은 조금 다른 픽셀이다.

읽는 법: 기기와 맥은 글자 가장자리를 다듬는 방식이 달라서, 같은 글꼴·같은 배치여도 글자와
둥근 모서리의 **테두리**는 한두 픽셀 폭으로 다르게 나온다. 그건 정상이다. 글자나 막대가
통째로 빨갛게 나오거나 옆으로 밀려 겹쳐 보이면 글꼴이나 배치가 다른 것이다.

표준 라이브러리와 맥의 sips만 쓴다(PNG를 BMP로 바꿔서 읽는다).
"""
import os
import struct
import subprocess
import sys
import tempfile

VISIBLE = 32  # 이 값을 넘는 색 차이를 "눈에 띄게 다르다"로 센다 (0~255)


def die(msg):
    sys.exit(f"[render_daily_compare] {msg}")


def load(path, workdir, name):
    """PNG/JPEG → (폭, 높이, 위에서 아래로 줄 목록[RGB bytes])."""
    if not os.path.exists(path):
        die(f"파일이 없다: {path}")
    bmp = os.path.join(workdir, name + ".bmp")
    done = subprocess.run(["sips", "-s", "format", "bmp", path, "--out", bmp],
                          capture_output=True, text=True)
    if done.returncode != 0 or not os.path.exists(bmp):
        die(f"그림을 읽지 못했다: {path}\n{done.stderr.strip()}")
    data = open(bmp, "rb").read()
    offset = struct.unpack_from("<I", data, 10)[0]
    width, height = struct.unpack_from("<ii", data, 18)
    channels = struct.unpack_from("<H", data, 28)[0] // 8
    if channels not in (3, 4):
        die(f"지원하지 않는 색 깊이다: {path}")
    stride = (width * channels + 3) & ~3
    rows = []
    for y in range(abs(height)):
        row = data[offset + y * stride: offset + y * stride + width * channels]
        if channels == 4:  # BGRA → BGR
            row = bytes(b for i, b in enumerate(row) if i % 4 != 3)
        rows.append(row)
    if height > 0:  # BMP는 보통 아래 줄부터 적는다
        rows.reverse()
    return width, abs(height), rows


def main():
    if len(sys.argv) not in (3, 4):
        die("사용법: render_daily_compare.py 첫째.png 둘째.png [대조.png]")
    out = sys.argv[3] if len(sys.argv) == 4 else None

    with tempfile.TemporaryDirectory() as work:
        wa, ha, a = load(sys.argv[1], work, "a")
        wb, hb, b = load(sys.argv[2], work, "b")
        if (wa, ha) != (wb, hb):
            die(f"크기가 다르다: {wa}x{ha} 와 {wb}x{hb} — 픽셀 대조를 하지 않았다")

        total = wa * ha
        differing = visible = 0
        left, top, right, bottom = wa, ha, -1, -1
        white = b"\xff\xff\xff" * wa
        diff_rows = []
        for y in range(ha):
            ra, rb = a[y], b[y]
            if ra == rb:
                diff_rows.append(white)
                continue
            line = bytearray(white)
            for x in range(wa):
                i = x * 3
                if ra[i:i + 3] == rb[i:i + 3]:
                    continue
                d = max(abs(ra[i] - rb[i]), abs(ra[i + 1] - rb[i + 1]),
                        abs(ra[i + 2] - rb[i + 2]))
                differing += 1
                if d > VISIBLE:
                    visible += 1
                    line[i:i + 3] = b"\x00\x00\xff"  # BGR 빨강
                    left, right = min(left, x), max(right, x)
                    top, bottom = min(top, y), max(bottom, y)
                else:
                    line[i:i + 3] = b"\xd0\xd0\xff"  # 옅은 분홍
            diff_rows.append(bytes(line))

        print(f"크기 {wa}x{ha}")
        print(f"조금이라도 다른 픽셀: {differing} ({differing / total * 100:.3f}%)")
        print(f"눈에 띄게 다른 픽셀(차이 {VISIBLE} 초과): {visible} ({visible / total * 100:.3f}%)")
        if visible:
            print(f"눈에 띄게 다른 곳의 범위: x {left}~{right}, y {top}~{bottom}")
        else:
            print("눈에 띄게 다른 곳 없음")

        if out:
            # 세 칸을 옆으로 붙인 24비트 BMP를 만들고 sips로 PNG로 바꾼다.
            width = wa * 3
            pad = b"\x00" * ((4 - width * 3 % 4) % 4)
            body = b"".join(a[y] + b[y] + diff_rows[y] + pad for y in range(ha - 1, -1, -1))
            header = struct.pack("<2sIHHI", b"BM", 54 + len(body), 0, 0, 54)
            info = struct.pack("<IiiHHIIiiII", 40, width, ha, 1, 24, 0, len(body), 2835, 2835, 0, 0)
            sheet = os.path.join(work, "sheet.bmp")
            with open(sheet, "wb") as f:
                f.write(header + info + body)
            os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
            done = subprocess.run(["sips", "-s", "format", "png", sheet, "--out", out],
                                  capture_output=True, text=True)
            if done.returncode != 0:
                die(f"대조 그림을 쓰지 못했다: {done.stderr.strip()}")
            print(f"대조 그림: {out}")


if __name__ == "__main__":
    main()
