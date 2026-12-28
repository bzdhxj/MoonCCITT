"""Verify MoonCCITT JBIG2 decoding against jbig2dec (CLI or PyMuPDF's Artifex jbig2dec)."""

import argparse
import csv
import hashlib
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
CORPUS_DIR = ROOT / "tests" / "corpus" / "jbig2"
MAGIC = b"\x97\x4a\x42\x32\x0d\x0a\x1a\x0a"


def parse_pbm(data: bytes) -> tuple[int, int, bytes]:
    assert data.startswith(b"P4"), "expected P4 PBM"
    idx = 2
    tokens = []
    while len(tokens) < 2:
        while idx < len(data) and data[idx] in b" \t\r\n":
            idx += 1
        if data[idx : idx + 1] == b"#":
            while idx < len(data) and data[idx] not in b"\r\n":
                idx += 1
            continue
        start = idx
        while idx < len(data) and data[idx] not in b" \t\r\n#":
            idx += 1
        tokens.append(int(data[start:idx].decode("ascii")))
    idx += 1  # single whitespace after height
    w, h = tokens
    stride = (w + 7) // 8
    raw_raster = data[idx : idx + stride * h]
    assert len(raw_raster) == stride * h, f"truncated PBM raster: {len(raw_raster)} != {stride * h}"
    rem = w % 8
    if rem != 0:
        mask = (0xFF << (8 - rem)) & 0xFF
        norm = bytearray(raw_raster)
        for y in range(h):
            norm[y * stride + stride - 1] &= mask
        return w, h, bytes(norm)
    return w, h, raw_raster


def standalone_to_embedded(data: bytes) -> bytes:
    """Convert a standalone JBIG2 file (sequential or random-access) to an embedded segment stream for PDF /JBIG2Decode."""
    if not data.startswith(MAGIC):
        return data
    file_flags = data[8]
    sequential = (file_flags & 1) != 0
    pages_unknown = (file_flags & 2) != 0
    pos = 9 if pages_unknown else 13
    if sequential:
        return data[pos:]
    # Random-access: parse headers first, then interleave each header with its payload
    headers = []
    while pos < len(data):
        start = pos
        seg_num = struct.unpack(">I", data[pos : pos + 4])[0]
        flags = data[pos + 4]
        seg_type = flags & 0x3F
        page_large = (flags & 0x40) != 0
        ref_byte = data[pos + 5]
        pos += 6
        if (ref_byte >> 5) <= 4:
            ref_count = ref_byte >> 5
        else:
            long_count = ((ref_byte & 0x1F) << 24) | int.from_bytes(data[pos : pos + 3], "big")
            pos += 3 + ((long_count + 1 + 7) // 8)
            ref_count = long_count
        ref_size = 1 if seg_num <= 256 else (2 if seg_num <= 65536 else 4)
        pos += ref_count * ref_size
        pos += 4 if page_large else 1
        data_len = struct.unpack(">I", data[pos : pos + 4])[0]
        pos += 4
        headers.append((seg_type, data[start:pos], data_len))
        if seg_type == 51:
            break
    out = bytearray()
    for seg_type, hdr_bytes, data_len in headers:
        if seg_type == 51:
            break
        out.extend(hdr_bytes)
        out.extend(data[pos : pos + data_len])
        pos += data_len
    return bytes(out)


def build_minimal_jbig2_pdf(page_stream: bytes, globals_stream: bytes, width: int, height: int) -> bytes:
    """Build a minimal valid 1-page PDF embedding a /JBIG2Decode Image XObject."""
    objs = []
    objs.append(b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
    objs.append(b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n")
    objs.append(
        f"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {width} {height}] "
        f"/Resources << /XObject << /Im0 4 0 R >> >> /Contents 5 0 R >>\nendobj\n".encode("ascii")
    )
    if globals_stream:
        dp = b" /DecodeParms << /JBIG2Globals 6 0 R >>"
    else:
        dp = b""
    objs.append(
        f"4 0 obj\n<< /Type /XObject /Subtype /Image /Width {width} /Height {height} "
        f"/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /JBIG2Decode".encode("ascii")
        + dp
        + f" /Length {len(page_stream)} >>\nstream\n".encode("ascii")
        + page_stream
        + b"\nendstream\nendobj\n"
    )
    content = f"q {width} 0 0 {height} 0 0 cm /Im0 Do Q\n".encode("ascii")
    objs.append(
        f"5 0 obj\n<< /Length {len(content)} >>\nstream\n".encode("ascii")
        + content
        + b"endstream\nendobj\n"
    )
    if globals_stream:
        objs.append(
            f"6 0 obj\n<< /Length {len(globals_stream)} >>\nstream\n".encode("ascii")
            + globals_stream
            + b"\nendstream\nendobj\n"
        )
    pdf = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = [0]
    for obj in objs:
        offsets.append(len(pdf))
        pdf.extend(obj)
    xref_pos = len(pdf)
    pdf.extend(f"xref\n0 {len(offsets)}\n0000000000 65535 f \n".encode("ascii"))
    for off in offsets[1:]:
        pdf.extend(f"{off:010d} 00000 n \n".encode("ascii"))
    pdf.extend(
        f"trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\nstartxref\n{xref_pos}\n%%EOF\n".encode("ascii")
    )
    return bytes(pdf)


def decode_with_jbig2dec_cli(jbig2dec_bin: str, page_path: Path, globals_path: Path | None) -> tuple[int, int, bytes]:
    with tempfile.TemporaryDirectory() as td:
        out_pbm = Path(td) / "ref.pbm"
        cmd = [jbig2dec_bin, "-t", "pbm", "-o", str(out_pbm)]
        if globals_path is not None:
            cmd.append(str(globals_path))
        elif not page_path.read_bytes().startswith(MAGIC):
            cmd.append("-e")
        cmd.append(str(page_path))
        result = subprocess.run(cmd, check=True, capture_output=True, timeout=30)
        if result.stderr:
            raise RuntimeError(f"{page_path.name}: {result.stderr.decode(errors='replace')}")
        return parse_pbm(out_pbm.read_bytes())


def decode_with_pymupdf(page_bytes: bytes, globals_bytes: bytes, width: int, height: int) -> tuple[int, int, bytes]:
    import pymupdf

    embedded = standalone_to_embedded(page_bytes)
    pdf_bytes = build_minimal_jbig2_pdf(embedded, globals_bytes, width, height)
    doc = pymupdf.open(stream=pdf_bytes, filetype="pdf")
    try:
        xref = doc[0].get_images()[0][0]
        pix = pymupdf.Pixmap(doc, xref)
        assert pix.width == width and pix.height == height
        assert pix.n == 1
        samples = pix.samples
        stride = (width + 7) // 8
        raster = bytearray(stride * height)
        for y in range(height):
            row_off = y * stride
            for x in range(width):
                # In PDF DeviceGray with default Decode [0 1], 0 is black and 255 is white
                if samples[y * width + x] == 0:
                    raster[row_off + (x >> 3)] |= 128 >> (x & 7)
        return width, height, bytes(raster)
    finally:
        doc.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path, help="Path to moonccitt executable")
    parser.add_argument("--report", type=Path, default=ROOT / "_build" / "jbig2-interop.csv")
    parser.add_argument("--require-jbig2dec", action="store_true",
                        help="require the pinned command-line reference used by CI")
    args = parser.parse_args()

    manifest = json.loads((CORPUS_DIR / "manifest.json").read_text(encoding="utf-8"))
    jbig2dec_bin = shutil.which("jbig2dec")
    if args.require_jbig2dec:
        if not jbig2dec_bin:
            parser.error("jbig2dec 0.20 is required")
        version = subprocess.run([jbig2dec_bin, "--version"], check=True, timeout=10,
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if not re.search(r"\b0\.20\b", version.stdout):
            parser.error(f"expected jbig2dec 0.20, found {version.stdout.strip()}")
        print(version.stdout.strip())
    with (CORPUS_DIR.parent / "jbig2-interop.csv").open(encoding="utf-8", newline="") as f:
        golden = {row["stream"]: row for row in csv.DictReader(f)}
    names = [entry["name"] for entry in manifest]
    if len(golden) < 45 or sorted(names) != sorted(golden):
        raise ValueError("JBIG2 manifest must cover every pinned golden stream exactly once")
    engine = "jbig2dec-cli" if jbig2dec_bin else "pymupdf-jbig2dec"
    print(f"JBIG2 reference engine: {engine} ({len(manifest)} streams)")

    rows = []
    timings = {}
    for entry in manifest:
        name = entry["name"]
        page_path = CORPUS_DIR / entry["file"]
        page_bytes = page_path.read_bytes()
        assert hashlib.sha256(page_bytes).hexdigest() == entry["sha256"], f"input hash mismatch: {name}"
        globals_path = (CORPUS_DIR / entry["globals"]) if "globals" in entry else None
        globals_bytes = globals_path.read_bytes() if globals_path else b""
        if globals_path:
            assert hashlib.sha256(globals_bytes).hexdigest() == entry["globals_sha256"]

        with tempfile.TemporaryDirectory() as td:
            out_pbm = Path(td) / "moon.pbm"
            cmd = [str(args.cli), "jbig2-decode", "--input", str(page_path), "--output", str(out_pbm)]
            if globals_path is not None:
                cmd.extend(["--globals", str(globals_path)])
            t0 = time.perf_counter()
            subprocess.run(cmd, check=True, timeout=30)
            elapsed_ms = (time.perf_counter() - t0) * 1000.0
            mw, mh, mraster = parse_pbm(out_pbm.read_bytes())

        if jbig2dec_bin:
            rw, rh, rraster = decode_with_jbig2dec_cli(jbig2dec_bin, page_path, globals_path)
        else:
            rw, rh, rraster = decode_with_pymupdf(page_bytes, globals_bytes, mw, mh)

        if 25 <= int(name[:2]) <= 45:
            family = next(label for end, label in [(30, "Halftone"), (35, "Refinement"),
                          (40, "Symbol/Text"), (45, "Huffman")] if int(name[:2]) <= end)
            timings.setdefault(family, []).append(elapsed_ms)
        m_hash = hashlib.sha256(mraster).hexdigest()
        r_hash = hashlib.sha256(rraster).hexdigest()
        assert (mw, mh) == (rw, rh), f"{name}: dimension mismatch {(mw, mh)} != {(rw, rh)}"
        assert m_hash == r_hash, f"{name}: pixel SHA-256 mismatch {m_hash} != {r_hash}"
        expected = golden[name]
        if (mw, mh, m_hash) != (int(expected["width"]), int(expected["height"]), expected["pixel_sha256"]):
            raise ValueError(f"{name}: decoded raster differs from the checked-in golden data")
        rows.append({
            "stream": name,
            "width": mw,
            "height": mh,
            "input_bytes": len(page_bytes) + len(globals_bytes),
            "pixel_sha256": m_hash,
            "reference_engine": engine,
            "match": "yes",
        })
        print(f"  [PASS] {name:34s} {mw:3d}x{mh:<3d} sha256={m_hash[:16]}... ({elapsed_ms:.1f} ms)")

    for group, samples in timings.items():
        print(f"{group}: {len(samples)} CLI calls, {sum(samples):.2f} ms total")
    args.report.parent.mkdir(parents=True, exist_ok=True)
    with args.report.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(
            f, fieldnames=["stream", "width", "height", "input_bytes", "pixel_sha256", "reference_engine", "match"]
        )
        writer.writeheader()
        writer.writerows(rows)
    print(f"All {len(rows)} JBIG2 streams matched {engine} 100% pixel-for-pixel!")


if __name__ == "__main__":
    main()
