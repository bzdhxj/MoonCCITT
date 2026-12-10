"""Generate 24 deterministic ITU-T T.88 (JBIG2) test streams covering:
- Generic Region templates 0..3 (with and without TPGDON, custom AT pixels)
- Generic Region MMR (reusing MoonCCITT G4 encoding)
- Sequential and Random-access file organization
- Combination operators OR, AND, XOR, XNOR, REPLACE
- Symbol Dictionary + Text Region (all 4 reference corners, transposed, multi-strip, IAEX filtering, chained dictionaries)
- PDF embedded streams (separate JBIG2Globals + page stream)
"""

from pathlib import Path
import hashlib
import json
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CORPUS_DIR = ROOT / "tests" / "corpus" / "jbig2"

# ITU-T T.88 Table E.1
MQ_QE = [
    0x5601, 0x3401, 0x1801, 0x0AC1, 0x0521, 0x0221, 0x5601, 0x5401, 0x4801,
    0x3801, 0x3001, 0x2401, 0x1C01, 0x1601, 0x5601, 0x5401, 0x5101, 0x4801,
    0x3801, 0x3401, 0x3001, 0x2801, 0x2401, 0x2201, 0x1C01, 0x1801, 0x1601,
    0x1401, 0x1201, 0x1101, 0x0AC1, 0x09C1, 0x08A1, 0x0521, 0x0441, 0x02A1,
    0x0221, 0x0141, 0x0111, 0x0085, 0x0049, 0x0025, 0x0015, 0x0009, 0x0005,
    0x0001, 0x5601,
]
MQ_NMPS = [
    1, 2, 3, 4, 5, 38, 7, 8, 9, 10, 11, 12, 13, 29, 15, 16, 17, 18, 19, 20, 21, 22,
    23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42,
    43, 44, 45, 45, 46,
]
MQ_NLPS = [
    1, 6, 9, 12, 29, 33, 6, 14, 14, 14, 17, 18, 20, 21, 14, 14, 15, 16, 17, 18, 19,
    19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38,
    39, 40, 41, 42, 43, 46,
]
MQ_SWITCH = [
    1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
]


class MqEncoder:
    """Standard ITU-T T.88 Annex E MQ arithmetic encoder."""

    def __init__(self):
        self.a = 0x8000
        self.c = 0
        self.ct = 12
        self.buf = bytearray()
        self.bp = -1  # index of current byte in self.buf

    def _byteout(self):
        if self.bp >= 0 and self.buf[self.bp] == 0xFF:
            self.bp += 1
            self.buf.append((self.c >> 20) & 0xFF)
            self.c &= 0xFFFFF
            self.ct = 7
        else:
            if (self.c & 0x8000000) != 0:
                if self.bp >= 0:
                    self.buf[self.bp] = (self.buf[self.bp] + 1) & 0xFF
                    if self.buf[self.bp] == 0xFF:
                        self.c &= 0x7FFFFFF
                        self.bp += 1
                        self.buf.append((self.c >> 20) & 0xFF)
                        self.c &= 0xFFFFF
                        self.ct = 7
                        return
            self.bp += 1
            self.buf.append((self.c >> 19) & 0xFF)
            self.c &= 0x7FFFF
            self.ct = 8

    def _renorme(self):
        while (self.a & 0x8000) == 0:
            self.a <<= 1
            self.c <<= 1
            self.ct -= 1
            if self.ct == 0:
                self._byteout()

    def encode_bit(self, contexts, idx, bit):
        entry = contexts[idx]
        state = entry & 0x7F
        mps = (entry >> 7) & 1
        qe = MQ_QE[state]
        self.a -= qe
        if bit == mps:
            if (self.a & 0x8000) == 0:
                if self.a < qe:
                    self.a = qe
                else:
                    self.c += qe
                contexts[idx] = (mps << 7) | MQ_NMPS[state]
                self._renorme()
            else:
                self.c += qe
        else:
            if self.a < qe:
                self.c += qe
            else:
                self.a = qe
            next_mps = 1 - mps if MQ_SWITCH[state] else mps
            contexts[idx] = (next_mps << 7) | MQ_NLPS[state]
            self._renorme()

    def flush(self) -> bytes:
        tempc = self.c + self.a
        self.c |= 0xFFFF
        if self.c >= tempc:
            self.c -= 0x8000
        self.c <<= self.ct
        self._byteout()
        self.c <<= self.ct
        self._byteout()
        if self.bp >= 0 and self.buf[self.bp] != 0xFF:
            pass
        # Emit trailing 0xFF 0xAC marker so decoders never over-read
        self.buf.extend(b"\xFF\xAC")
        return bytes(self.buf)


class IntEncoder:
    def __init__(self):
        self.contexts = [0] * 512

    def _put_bits(self, mq, prev, val, count):
        p = prev
        for i in range(count - 1, -1, -1):
            bit = (val >> i) & 1
            mq.encode_bit(self.contexts, p, bit)
            if p < 256:
                p = (p << 1) | bit
            else:
                p = (((p << 1) | bit) & 511) | 256
        return p

    def encode(self, mq, val):
        prev = 1
        if val is None:
            # OOB: S=1, V=0
            mq.encode_bit(self.contexts, prev, 1)
            prev = (prev << 1) | 1
            mq.encode_bit(self.contexts, prev, 0)
            prev = (prev << 1) | 0
            self._put_bits(mq, prev, 0, 2)
            return
        s = 1 if val < 0 else 0
        v = -val if val < 0 else val
        mq.encode_bit(self.contexts, prev, s)
        prev = (prev << 1) | s
        if v < 4:
            mq.encode_bit(self.contexts, prev, 0)
            prev = (prev << 1) | 0
            self._put_bits(mq, prev, v, 2)
        elif v < 20:
            prev = self._put_bits(mq, prev, 0b10, 2)
            self._put_bits(mq, prev, v - 4, 4)
        elif v < 84:
            prev = self._put_bits(mq, prev, 0b110, 3)
            self._put_bits(mq, prev, v - 20, 6)
        elif v < 340:
            prev = self._put_bits(mq, prev, 0b1110, 4)
            self._put_bits(mq, prev, v - 84, 8)
        elif v < 4436:
            prev = self._put_bits(mq, prev, 0b11110, 5)
            self._put_bits(mq, prev, v - 340, 12)
        else:
            prev = self._put_bits(mq, prev, 0b11111, 5)
            self._put_bits(mq, prev, v - 4436, 32)


class IaidEncoder:
    def __init__(self, code_len):
        self.code_len = code_len
        self.contexts = [0] * (1 << code_len)

    def encode(self, mq, sym_id):
        prev = 1
        for i in range(self.code_len - 1, -1, -1):
            bit = (sym_id >> i) & 1
            mq.encode_bit(self.contexts, prev, bit)
            prev = (prev << 1) | bit


def get_px(grid, x, y):
    if y < 0 or y >= len(grid) or x < 0 or x >= len(grid[0]):
        return 0
    return grid[y][x]


def encode_generic_mq_into(mq, contexts, grid, template, tpgdon, at):
    h = len(grid)
    w = len(grid[0])
    sltp_ctx = {0: 0x9B25, 1: 0x0795, 2: 0x00E5, 3: 0x0195}[template]
    ltp = 0
    at0x, at0y = at[0] if len(at) > 0 else (3, -1)
    at1x, at1y = at[1] if len(at) > 1 else (-3, -1)
    at2x, at2y = at[2] if len(at) > 2 else (2, -2)
    at3x, at3y = at[3] if len(at) > 3 else (-2, -2)
    for y in range(h):
        if tpgdon:
            prev_row = grid[y - 1] if y > 0 else [0] * w
            same = 1 if grid[y] == prev_row else 0
            sltp = ltp ^ same
            mq.encode_bit(contexts, sltp_ctx, sltp)
            ltp = same
            if ltp == 1:
                continue
        for x in range(w):
            if template == 0:
                cx = (
                    (get_px(grid, x + at3x, y + at3y) << 15)
                    | (get_px(grid, x - 1, y - 2) << 14)
                    | (get_px(grid, x, y - 2) << 13)
                    | (get_px(grid, x + 1, y - 2) << 12)
                    | (get_px(grid, x + at2x, y + at2y) << 11)
                    | (get_px(grid, x + at1x, y + at1y) << 10)
                    | (get_px(grid, x - 2, y - 1) << 9)
                    | (get_px(grid, x - 1, y - 1) << 8)
                    | (get_px(grid, x, y - 1) << 7)
                    | (get_px(grid, x + 1, y - 1) << 6)
                    | (get_px(grid, x + 2, y - 1) << 5)
                    | (get_px(grid, x + at0x, y + at0y) << 4)
                    | (get_px(grid, x - 4, y) << 3)
                    | (get_px(grid, x - 3, y) << 2)
                    | (get_px(grid, x - 2, y) << 1)
                    | get_px(grid, x - 1, y)
                )
            elif template == 1:
                cx = (
                    (get_px(grid, x - 1, y - 2) << 12)
                    | (get_px(grid, x, y - 2) << 11)
                    | (get_px(grid, x + 1, y - 2) << 10)
                    | (get_px(grid, x + 2, y - 2) << 9)
                    | (get_px(grid, x - 2, y - 1) << 8)
                    | (get_px(grid, x - 1, y - 1) << 7)
                    | (get_px(grid, x, y - 1) << 6)
                    | (get_px(grid, x + 1, y - 1) << 5)
                    | (get_px(grid, x + 2, y - 1) << 4)
                    | (get_px(grid, x + at0x, y + at0y) << 3)
                    | (get_px(grid, x - 3, y) << 2)
                    | (get_px(grid, x - 2, y) << 1)
                    | get_px(grid, x - 1, y)
                )
            elif template == 2:
                cx = (
                    (get_px(grid, x - 1, y - 2) << 9)
                    | (get_px(grid, x, y - 2) << 8)
                    | (get_px(grid, x + 1, y - 2) << 7)
                    | (get_px(grid, x - 2, y - 1) << 6)
                    | (get_px(grid, x - 1, y - 1) << 5)
                    | (get_px(grid, x, y - 1) << 4)
                    | (get_px(grid, x + 1, y - 1) << 3)
                    | (get_px(grid, x + at0x, y + at0y) << 2)
                    | (get_px(grid, x - 2, y) << 1)
                    | get_px(grid, x - 1, y)
                )
            else:
                cx = (
                    (get_px(grid, x - 3, y - 1) << 9)
                    | (get_px(grid, x - 2, y - 1) << 8)
                    | (get_px(grid, x - 1, y - 1) << 7)
                    | (get_px(grid, x, y - 1) << 6)
                    | (get_px(grid, x + 1, y - 1) << 5)
                    | (get_px(grid, x + at0x, y + at0y) << 4)
                    | (get_px(grid, x - 4, y) << 3)
                    | (get_px(grid, x - 3, y) << 2)
                    | (get_px(grid, x - 2, y) << 1)
                    | get_px(grid, x - 1, y)
                )
            mq.encode_bit(contexts, cx, grid[y][x])


def seg_header(number, seg_type, referred, page_assoc, data_len):
    flags = seg_type & 0x3F
    assert len(referred) <= 4
    ref_byte = len(referred) << 5
    out = bytearray(struct.pack(">IBB", number, flags, ref_byte))
    ref_fmt = ">B" if number <= 256 else (">H" if number <= 65536 else ">I")
    for r in referred:
        out.extend(struct.pack(ref_fmt, r))
    out.extend(struct.pack(">BI", page_assoc, data_len))
    return bytes(out)


def page_info_payload(w, h, default_pixel=0, striped=False, max_stripe=0):
    flags = (default_pixel & 1) << 2
    striping = (0x8000 | (max_stripe & 0x7FFF)) if striped else 0
    return struct.pack(">IIIIBH", w, h, 0, 0, flags, striping)


def generic_region_payload(grid, x=0, y=0, comb_op=0, template=0, tpgdon=False, at=None):
    h = len(grid)
    w = len(grid[0])
    if at is None:
        if template == 0:
            at = [(3, -1), (-3, -1), (2, -2), (-2, -2)]
        elif template == 1:
            at = [(3, -1)]
        else:
            at = [(2, -1)]
    ctx_size = {0: 65536, 1: 8192, 2: 1024, 3: 1024}[template]
    mq = MqEncoder()
    contexts = [0] * ctx_size
    encode_generic_mq_into(mq, contexts, grid, template, tpgdon, at)
    flags = ((template & 3) << 1) | (8 if tpgdon else 0)
    hdr = bytearray(struct.pack(">IIIIBB", w, h, x, y, comb_op & 7, flags))
    for ax, ay in at:
        hdr.extend(struct.pack(">bb", ax, ay))
    return bytes(hdr) + mq.flush()


def grid_to_pbm(grid):
    h = len(grid)
    w = len(grid[0])
    out = bytearray(f"P4\n{w} {h}\n".encode("ascii"))
    for row in grid:
        b = 0
        cnt = 0
        for px in row:
            b = (b << 1) | (px & 1)
            cnt += 1
            if cnt == 8:
                out.append(b)
                b = 0
                cnt = 0
        if cnt > 0:
            out.append(b << (8 - cnt))
    return bytes(out)


def mmr_encode_grid(grid, cli_bin):
    with tempfile.TemporaryDirectory() as td:
        pbm = Path(td) / "in.pbm"
        raw = Path(td) / "out.g4"
        pbm.write_bytes(grid_to_pbm(grid))
        subprocess.run(
            [str(cli_bin), "encode", "--input", str(pbm), "--output", str(raw), "--format", "g4"],
            check=True,
        )
        return raw.read_bytes()


def generic_region_mmr_payload(grid, cli_bin, x=0, y=0, comb_op=0):
    h = len(grid)
    w = len(grid[0])
    mmr_bytes = mmr_encode_grid(grid, cli_bin)
    hdr = struct.pack(">IIIIBB", w, h, x, y, comb_op & 7, 1)  # MMR=1
    return hdr + mmr_bytes


def symbol_dict_payload(symbols, imported_count=0, export_mask=None, template=0):
    # Group symbols by height class (sorted ascending by height, then width)
    by_h = {}
    for s in symbols:
        h = len(s)
        by_h.setdefault(h, []).append(s)
    ordered = []
    heights = sorted(by_h.keys())
    for h in heights:
        by_h[h].sort(key=lambda g: len(g[0]))
        ordered.extend(by_h[h])
    total = imported_count + len(ordered)
    if export_mask is None:
        export_mask = [True] * total
    num_ex = sum(1 for m in export_mask if m)
    if template == 0:
        at = [(3, -1), (-3, -1), (2, -2), (-2, -2)]
    elif template == 1:
        at = [(3, -1)]
    else:
        at = [(2, -1)]
    flags = (template & 3) << 10
    hdr = bytearray(struct.pack(">H", flags))
    for ax, ay in at:
        hdr.extend(struct.pack(">bb", ax, ay))
    hdr.extend(struct.pack(">II", num_ex, len(ordered)))
    mq = MqEncoder()
    iadh = IntEncoder()
    iadw = IntEncoder()
    iaex = IntEncoder()
    ctx_size = {0: 65536, 1: 8192, 2: 1024, 3: 1024}[template]
    gb_ctx = [0] * ctx_size
    prev_h = 0
    for h in heights:
        iadh.encode(mq, h - prev_h)
        prev_h = h
        prev_w = 0
        for g in by_h[h]:
            w = len(g[0])
            iadw.encode(mq, w - prev_w)
            prev_w = w
            encode_generic_mq_into(mq, gb_ctx, g, template, False, at)
        iadw.encode(mq, None)  # OOB ends height class
    # Encode IAEX runs starting with ex_flag=False
    ex_flag = False
    idx = 0
    while idx < total:
        run = 0
        while idx + run < total and export_mask[idx + run] == ex_flag:
            run += 1
        iaex.encode(mq, run)
        idx += run
        ex_flag = not ex_flag
    return bytes(hdr) + mq.flush()


def ceil_log2(n):
    if n <= 1:
        return 0
    b = 0
    v = n - 1
    while v > 0:
        b += 1
        v >>= 1
    return b


def text_region_payload(
    w, h, num_syms, strips,
    x=0, y=0, ext_comb_op=0,
    log_sb_strips=0, ref_corner=1, transposed=False,
    sb_comb_op=0, sb_def_pixel=0, sb_ds_offset=0,
    sym_dims=None,
):
    """
    strips: list of (strip_t_units, [(s_pos, cur_t, sym_id), ...])
    where s_pos is the exact cur_s BEFORE pre-increment for each instance.
    """
    sb_strips = 1 << log_sb_strips
    num_instances = sum(len(items) for _, items in strips)
    ds_bits = sb_ds_offset & 0x1F
    flags = (
        ((log_sb_strips & 3) << 2)
        | ((ref_corner & 3) << 4)
        | ((1 if transposed else 0) << 6)
        | ((sb_comb_op & 3) << 7)
        | ((sb_def_pixel & 1) << 9)
        | (ds_bits << 10)
    )
    hdr = struct.pack(">IIIIBHI", w, h, x, y, ext_comb_op & 7, flags, num_instances)
    mq = MqEncoder()
    iadt = IntEncoder()
    iafs = IntEncoder()
    iads = IntEncoder()
    iait = IntEncoder()
    iaid = IaidEncoder(ceil_log2(num_syms))
    iadt.encode(mq, 0)  # initial_t = 0
    prev_strip_t = 0
    first_s = 0
    for st_units, items in strips:
        iadt.encode(mq, st_units - prev_strip_t)
        prev_strip_t = st_units
        cur_s = 0
        for idx, (target_s, cur_t, sym_id) in enumerate(items):
            if idx == 0:
                iafs.encode(mq, target_s - first_s)
                first_s = target_s
                cur_s = first_s
            else:
                iads.encode(mq, target_s - cur_s - sb_ds_offset)
                cur_s = target_s
            if sb_strips > 1:
                iait.encode(mq, cur_t)
            iaid.encode(mq, sym_id)
            wi, hi = sym_dims[sym_id]
            # Mirror decoder cur_s pre + post adjustment
            if not transposed and ref_corner in (2, 3):
                cur_s += wi - 1
            elif transposed and ref_corner in (0, 2):
                cur_s += hi - 1
            if not transposed and ref_corner in (0, 1):
                cur_s += wi - 1
            elif transposed and ref_corner in (1, 3):
                cur_s += hi - 1
        iads.encode(mq, None)  # OOB ends strip
    return hdr + mq.flush()


def build_file(segments, random_access=False, embedded=False):
    if embedded:
        out = bytearray()
        for num, stype, refs, page, payload in segments:
            out.extend(seg_header(num, stype, refs, page, len(payload)))
            out.extend(payload)
        return bytes(out)
    magic = b"\x97\x4a\x42\x32\x0d\x0a\x1a\x0a"
    file_flags = 0 if random_access else 1
    out = bytearray(magic + struct.pack(">BI", file_flags, 1))
    all_segs = list(segments) + [(len(segments) + 10, 51, [], 0, b"")]
    if random_access:
        for num, stype, refs, page, payload in all_segs:
            out.extend(seg_header(num, stype, refs, page, len(payload)))
        for _, _, _, _, payload in all_segs:
            out.extend(payload)
    else:
        for num, stype, refs, page, payload in all_segs:
            out.extend(seg_header(num, stype, refs, page, len(payload)))
            out.extend(payload)
    return bytes(out)


def make_pattern_grid(w, h, mode):
    grid = [[0] * w for _ in range(h)]
    for y in range(h):
        for x in range(w):
            if mode == "diag":
                grid[y][x] = 1 if (x + y) % 5 == 0 or (x - y) % 7 == 0 else 0
            elif mode == "checker":
                grid[y][x] = 1 if ((x // 3) + (y // 3)) % 2 == 0 else 0
            elif mode == "stripes":
                grid[y][x] = 1 if (y // 4) % 2 == 0 and (x % 6 < 4) else 0
            elif mode == "border_x":
                grid[y][x] = 1 if (x in (0, w - 1) or y in (0, h - 1) or x == y or x + y == w - 1) else 0
            elif mode == "bands":
                # Many repeated rows for TPGDON
                if y < 6 or (12 <= y < 18):
                    grid[y][x] = 1 if (x % 7 in (1, 2, 5)) else 0
                elif 6 <= y < 12:
                    grid[y][x] = 1 if (x % 5 == 0) else 0
                else:
                    grid[y][x] = 1 if ((x + y) % 9 == 0) else 0
            elif mode == "blocks":
                grid[y][x] = 1 if (2 <= x < w - 2 and 2 <= y < h - 2 and ((x // 4) ^ (y // 4)) & 1) else 0
    return grid


def glyph_A():
    return [
        [0, 1, 1, 1, 0],
        [1, 0, 0, 0, 1],
        [1, 1, 1, 1, 1],
        [1, 0, 0, 0, 1],
        [1, 0, 0, 0, 1],
    ]


def glyph_H():
    return [
        [1, 0, 0, 0, 1],
        [1, 0, 0, 0, 1],
        [1, 1, 1, 1, 1],
        [1, 0, 0, 0, 1],
        [1, 0, 0, 0, 1],
    ]


def glyph_I():
    return [
        [1, 1, 1],
        [0, 1, 0],
        [0, 1, 0],
        [0, 1, 0],
        [1, 1, 1],
    ]


def glyph_tall():
    return [
        [1, 1, 1, 1],
        [1, 0, 0, 1],
        [1, 0, 0, 1],
        [1, 0, 0, 1],
        [1, 0, 0, 1],
        [1, 0, 0, 1],
        [1, 1, 1, 1],
    ]


def main():
    CORPUS_DIR.mkdir(parents=True, exist_ok=True)
    cli_bin = ROOT / "_build" / "native" / "release" / "build" / "cmd" / "moonccitt" / "moonccitt.exe"
    manifest = []

    def add_case(name, desc, page_bytes, globals_bytes=b""):
        p_path = CORPUS_DIR / f"{name}.jb2"
        p_path.write_bytes(page_bytes)
        entry = {
            "name": name,
            "description": desc,
            "file": f"{name}.jb2",
            "sha256": hashlib.sha256(page_bytes).hexdigest(),
        }
        if globals_bytes:
            g_path = CORPUS_DIR / f"{name}.globals"
            g_path.write_bytes(globals_bytes)
            entry["globals"] = f"{name}.globals"
            entry["globals_sha256"] = hashlib.sha256(globals_bytes).hexdigest()
        manifest.append(entry)

    # 01-04: Generic Region templates 0..3
    for t in range(4):
        g = make_pattern_grid(37 + t * 5, 29 + t * 3, ["diag", "checker", "border_x", "blocks"][t])
        segs = [
            (0, 48, [], 1, page_info_payload(len(g[0]), len(g))),
            (1, 38, [], 1, generic_region_payload(g, template=t, tpgdon=False)),
            (2, 49, [], 1, b""),
        ]
        add_case(f"0{t+1}_generic_t{t}", f"Generic Region template {t}", build_file(segs))

    # 05-08: Generic Region templates 0..3 with TPGDON=1
    for t in range(4):
        g = make_pattern_grid(41, 24, "bands")
        segs = [
            (0, 48, [], 1, page_info_payload(len(g[0]), len(g))),
            (1, 38, [], 1, generic_region_payload(g, template=t, tpgdon=True)),
            (2, 49, [], 1, b""),
        ]
        add_case(f"0{t+5}_generic_t{t}_tpgdon", f"Generic Region template {t} with TPGDON", build_file(segs))

    # 09-10: Custom AT pixels (Template 0 & Template 1)
    g9 = make_pattern_grid(33, 21, "diag")
    add_case(
        "09_generic_t0_custom_at",
        "Generic Region template 0 custom AT pixels",
        build_file([
            (0, 48, [], 1, page_info_payload(33, 21)),
            (1, 38, [], 1, generic_region_payload(g9, template=0, at=[(4, -1), (-4, -1), (3, -2), (-3, -2)])),
            (2, 49, [], 1, b""),
        ]),
    )
    g10 = make_pattern_grid(29, 19, "checker")
    add_case(
        "10_generic_t1_custom_at",
        "Generic Region template 1 custom AT pixel",
        build_file([
            (0, 48, [], 1, page_info_payload(29, 19)),
            (1, 38, [], 1, generic_region_payload(g10, template=1, at=[(4, -1)])),
            (2, 49, [], 1, b""),
        ]),
    )

    # 11-13: Generic Region MMR=1 (reusing G4 core)
    g11 = make_pattern_grid(13, 7, "border_x")
    add_case(
        "11_generic_mmr_narrow",
        "Generic Region MMR narrow non-byte-aligned",
        build_file([
            (0, 48, [], 1, page_info_payload(13, 7)),
            (1, 38, [], 1, generic_region_mmr_payload(g11, cli_bin)),
            (2, 49, [], 1, b""),
        ]),
    )
    g12 = make_pattern_grid(64, 32, "stripes")
    add_case(
        "12_generic_mmr_stripes",
        "Generic Region MMR 64x32 stripes",
        build_file([
            (0, 48, [], 1, page_info_payload(64, 32)),
            (1, 38, [], 1, generic_region_mmr_payload(g12, cli_bin)),
            (2, 49, [], 1, b""),
        ]),
    )
    # 13: Unknown height + striped page + EndOfStripe + MMR
    g13a = make_pattern_grid(24, 10, "diag")
    g13b = make_pattern_grid(24, 10, "checker")
    add_case(
        "13_striped_unknown_height_mmr",
        "Striped unknown-height page with EndOfStripe and MMR",
        build_file([
            (0, 48, [], 1, page_info_payload(24, 0xFFFFFFFF, striped=True, max_stripe=10)),
            (1, 38, [], 1, generic_region_mmr_payload(g13a, cli_bin, x=0, y=0)),
            (2, 50, [], 1, struct.pack(">I", 9)),
            (3, 38, [], 1, generic_region_mmr_payload(g13b, cli_bin, x=0, y=10)),
            (4, 50, [], 1, struct.pack(">I", 19)),
            (5, 49, [], 1, b""),
        ]),
    )

    # 14-15: Random-access file organization + all 5 combination operators (OR/AND/XOR/XNOR/REPLACE)
    bg = make_pattern_grid(32, 24, "stripes")
    patch = make_pattern_grid(12, 10, "border_x")
    add_case(
        "14_random_access_comb_ops",
        "Random-access JBIG2 with OR/AND/XOR/XNOR/REPLACE",
        build_file([
            (0, 48, [], 1, page_info_payload(48, 32)),
            (1, 38, [], 1, generic_region_payload(bg, x=0, y=0, comb_op=4, template=0)),
            (2, 38, [], 1, generic_region_payload(patch, x=2, y=2, comb_op=0, template=1)),
            (3, 38, [], 1, generic_region_payload(patch, x=16, y=2, comb_op=1, template=2)),
            (4, 38, [], 1, generic_region_payload(patch, x=2, y=14, comb_op=2, template=3)),
            (5, 38, [], 1, generic_region_payload(patch, x=16, y=14, comb_op=3, template=0)),
            (6, 38, [], 1, generic_region_payload(patch, x=32, y=8, comb_op=4, template=1)),
            (7, 49, [], 1, b""),
        ], random_access=True),
    )
    add_case(
        "15_default_black_canvas",
        "Page default pixel=1 with XOR/AND/REPLACE generic regions",
        build_file([
            (0, 48, [], 1, page_info_payload(30, 20, default_pixel=1)),
            (1, 38, [], 1, generic_region_payload(patch, x=4, y=4, comb_op=2, template=2)),
            (2, 38, [], 1, generic_region_payload(patch, x=16, y=6, comb_op=4, template=3)),
            (3, 49, [], 1, b""),
        ], random_access=True),
    )

    # 16-20: Symbol Dictionary + Text Region
    # Note: symbol_dict_payload orders symbols by (height, width):
    # [glyph_I (3x5), glyph_A (5x5), glyph_H (5x5), glyph_tall (4x7)]
    syms = [glyph_I(), glyph_A(), glyph_H(), glyph_tall()]
    sym_dims = [(3, 5), (5, 5), (5, 5), (4, 7)]
    sd0 = symbol_dict_payload(syms, template=0)

    # 16: TOPLEFT, 1-strip
    tr16 = text_region_payload(
        40, 20, 4,
        [(2, [(2, 0, 1), (10, 0, 2), (18, 0, 0), (24, 0, 3)]), (11, [(4, 0, 2), (12, 0, 1)])],
        ref_corner=1, log_sb_strips=0, sym_dims=sym_dims,
    )
    add_case(
        "16_text_topleft",
        "Symbol Dictionary + Text Region TOPLEFT",
        build_file([
            (0, 48, [], 1, page_info_payload(40, 20)),
            (1, 0, [], 1, sd0),
            (2, 6, [1], 1, tr16),
            (3, 49, [], 1, b""),
        ]),
    )

    # 17: BOTTOMLEFT + multi-strip (sb_strips=4, log=2) + sb_ds_offset=2
    tr17 = text_region_payload(
        48, 28, 4,
        [(2, [(3, 2, 1), (12, 1, 0), (20, 3, 2), (30, 0, 3)]), (5, [(5, 1, 3), (15, 2, 1)])],
        ref_corner=0, log_sb_strips=2, sb_ds_offset=2, sym_dims=sym_dims,
    )
    add_case(
        "17_text_bottomleft_multistrip",
        "Text Region BOTTOMLEFT multi-strip and positive DS offset",
        build_file([
            (0, 48, [], 1, page_info_payload(48, 28)),
            (1, 0, [], 1, symbol_dict_payload(syms, template=1)),
            (2, 6, [1], 1, tr17),
            (3, 49, [], 1, b""),
        ]),
    )

    # 18: BOTTOMRIGHT + TOPRIGHT + TRANSPOSED
    tr18a = text_region_payload(
        36, 20, 4,
        [(10, [(6, 0, 1), (16, 0, 2), (26, 0, 3)])],
        x=0, y=0, ref_corner=2, transposed=False, sym_dims=sym_dims,
    )
    tr18b = text_region_payload(
        36, 20, 4,
        [(4, [(2, 0, 0), (10, 0, 1), (20, 0, 2)])],
        x=0, y=20, ref_corner=3, transposed=True, sym_dims=sym_dims,
    )
    add_case(
        "18_text_corners_transposed",
        "Text Region BOTTOMRIGHT and transposed TOPRIGHT",
        build_file([
            (0, 48, [], 1, page_info_payload(36, 40)),
            (1, 0, [], 1, symbol_dict_payload(syms, template=2)),
            (2, 6, [1], 1, tr18a),
            (3, 6, [1], 1, tr18b),
            (4, 49, [], 1, b""),
        ]),
    )

    # 19: IAEX subset export + chained symbol dictionaries
    sd19a = symbol_dict_payload([glyph_I(), glyph_A(), glyph_H()], export_mask=[True, False, True], template=0)
    # Exports [glyph_I (3x5), glyph_H (5x5)] (2 symbols)
    sd19b = symbol_dict_payload([glyph_tall()], imported_count=2, export_mask=[True, True, True], template=3)
    # Exports [glyph_I (3x5), glyph_H (5x5), glyph_tall (4x7)] (3 symbols)
    tr19 = text_region_payload(
        36, 18, 3,
        [(3, [(2, 0, 0), (9, 0, 1), (18, 0, 2)])],
        ref_corner=1, sym_dims=[(3, 5), (5, 5), (4, 7)],
    )
    add_case(
        "19_chained_symdict_iaex",
        "Chained Symbol Dictionaries with IAEX subset filtering",
        build_file([
            (0, 48, [], 1, page_info_payload(36, 18)),
            (1, 0, [], 1, sd19a),
            (2, 0, [1], 1, sd19b),
            (3, 6, [2], 1, tr19),
            (4, 49, [], 1, b""),
        ]),
    )

    # 20: Mixed Text Region + Generic Region MMR + Generic Region MQ on one page
    add_case(
        "20_mixed_text_generic_mmr",
        "Combined Text Region, Generic MQ and Generic MMR on one page",
        build_file([
            (0, 48, [], 1, page_info_payload(48, 32)),
            (1, 0, [], 1, sd0),
            (2, 38, [], 1, generic_region_mmr_payload(make_pattern_grid(48, 8, "border_x"), cli_bin, x=0, y=0)),
            (3, 6, [1], 1, text_region_payload(48, 12, 4, [(2, [(2, 0, 1), (10, 0, 2), (18, 0, 0)])], x=0, y=10, ref_corner=1, sym_dims=sym_dims)),
            (4, 38, [], 1, generic_region_payload(make_pattern_grid(48, 8, "diag"), x=0, y=24, template=3, tpgdon=True)),
            (5, 49, [], 1, b""),
        ]),
    )

    # 21-24: PDF Embedded streams (separate JBIG2Globals + page stream, no file header)
    glob21 = build_file([(0, 0, [], 0, sd0)], embedded=True)
    page21 = build_file([
        (1, 48, [], 1, page_info_payload(40, 20)),
        (2, 6, [0], 1, tr16),
        (3, 49, [], 1, b""),
    ], embedded=True)
    add_case("21_pdf_embed_text_basic", "PDF JBIG2Globals + embedded Text Region", page21, glob21)

    glob22 = build_file([
        (0, 0, [], 0, sd19a),
        (1, 0, [0], 0, sd19b),
    ], embedded=True)
    page22 = build_file([
        (2, 48, [], 1, page_info_payload(36, 18)),
        (3, 6, [1], 1, tr19),
        (4, 49, [], 1, b""),
    ], embedded=True)
    add_case("22_pdf_embed_chained_globals", "PDF chained JBIG2Globals dictionaries", page22, glob22)

    page23 = build_file([
        (0, 48, [], 1, page_info_payload(32, 24)),
        (1, 38, [], 1, generic_region_payload(make_pattern_grid(32, 24, "bands"), template=0, tpgdon=True)),
        (2, 49, [], 1, b""),
    ], embedded=True)
    add_case("23_pdf_embed_generic_only", "PDF embedded Generic Region without globals", page23)

    page24 = build_file([
        (1, 48, [], 1, page_info_payload(44, 24)),
        (2, 6, [0], 1, text_region_payload(44, 12, 4, [(1, [(2, 0, 2), (10, 0, 1), (18, 0, 3)])], x=0, y=0, ref_corner=1, sb_comb_op=2, sym_dims=sym_dims)),
        (3, 38, [], 1, generic_region_mmr_payload(make_pattern_grid(44, 10, "stripes"), cli_bin, x=0, y=13)),
        (4, 49, [], 1, b""),
    ], embedded=True)
    add_case("24_pdf_embed_mixed_xor_mmr", "PDF JBIG2Globals + XOR Text Region + MMR Generic Region", page24, glob21)

    (CORPUS_DIR / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"Generated {len(manifest)} JBIG2 test streams in {CORPUS_DIR}")


if __name__ == "__main__":
    main()
