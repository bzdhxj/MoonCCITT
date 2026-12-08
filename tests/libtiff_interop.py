"""Compare all three fax modes against libtiff on fixed scanned pages."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import csv
from hashlib import sha256
from pathlib import Path
import re
import struct
import subprocess
from tempfile import TemporaryDirectory
from time import perf_counter
from zipfile import ZipFile


CORPUS = Path(__file__).resolve().parent / "corpus"
LIBTIFF_VERSION = "4.7.0"
SAMPLES = [
    ("g3", "g3:1d", [], []),
    ("g3-2d", "g3:2d:fill", ["-B", "-f", "lsb2msb"], ["--align", "--black-is-0", "--lsb-first"]),
    ("g4", "g4", [], []),
]


def run(*args):
    start = perf_counter()
    result = subprocess.run(args, capture_output=True, timeout=45)
    if result.returncode or result.stderr:
        raise RuntimeError(f"{args}: {result.returncode}\n{result.stderr.decode(errors='replace')}")
    return perf_counter() - start


def verify_tool_version(tool):
    result = subprocess.run([tool, "-h"], capture_output=True, timeout=10)
    match = re.search(rb"LIBTIFF, Version ([\d.]+)", result.stdout + result.stderr)
    if match is None or match[1].decode() != LIBTIFF_VERSION:
        raise RuntimeError(f"{tool} must use libtiff {LIBTIFF_VERSION}")


def read_pbm(data):
    header = re.match(rb"P4\s+(\d+)\s+(\d+)\n", data)
    if not header:
        raise ValueError("expected a canonical P4 header")
    width, height = map(int, header.groups())
    pixels = data[header.end():]
    if len(pixels) != ((width + 7) // 8) * height:
        raise ValueError("incorrect PBM raster length")
    return width, height, pixels


def write_uncompressed_tiff(path, width, height, raster):
    """Write chunky WhiteIsZero input for tiffcp independently of MoonCCITT."""
    tags = [
        (256, 4, width), (257, 4, height), (258, 3, 1), (259, 3, 1),
        (262, 3, 0), (273, 4, 8 + 2 + 10 * 12 + 4), (277, 3, 1),
        (278, 4, height), (279, 4, len(raster)), (284, 3, 1),
    ]
    ifd = b"".join(struct.pack("<HHII", tag, kind, 1, value) for tag, kind, value in tags)
    path.write_bytes(b"II" + struct.pack("<HIH", 42, 8, len(tags)) + ifd + b"\0" * 4 + raster)


def tiff_fields(path):
    data = path.read_bytes()
    order = {"II": "<", "MM": ">"}[data[:2].decode("ascii")]
    magic, offset = struct.unpack_from(order + "HI", data, 2)
    if magic != 42:
        raise ValueError("expected classic TIFF")
    count, = struct.unpack_from(order + "H", data, offset)
    fields = {}
    for i in range(count):
        position = offset + 2 + i * 12
        tag, kind, size = struct.unpack_from(order + "HHI", data, position)
        if kind in (3, 4) and size == 1:
            fields[tag], = struct.unpack_from(order + ("H" if kind == 3 else "I"), data, position + 8)
    return fields, data


def read_libtiff_pixels(path):
    fields, data = tiff_fields(path)
    width, height = fields[256], fields[257]
    strip = data[fields[273]:fields[273] + fields[279]]
    red = strip[::3]
    if (fields[259] != 1 or fields[277] != 3 or len(strip) != width * height * 3
            or red != strip[1::3] or red != strip[2::3] or set(red) - {0, 255}):
        raise ValueError("expected uncompressed bilevel RGB from tiff2rgba")
    bits = red.translate(bytes.maketrans(b"\x00\xff", b"10"))
    stride = (width + 7) // 8
    pad = b"0" * (-width % 8)
    raster = b"".join(
        int(bits[start:start + width] + pad, 2).to_bytes(stride, "big")
        for start in range(0, len(bits), width)
    )
    return width, height, raster


def check_pixels(observed, width, height, expected, label):
    actual_width, actual_height, pixels = observed
    if (actual_width, actual_height, sha256(pixels).hexdigest()) != (width, height, expected):
        raise RuntimeError(f"{label}: dimension or pixel SHA-256 mismatch")


def verify_page(cli, directory, name, data):
    width, height, raster = read_pbm(data)
    pixel_hash = sha256(raster).hexdigest()
    source = directory / name
    source.write_bytes(data)
    plain = directory / "source.tif"
    write_uncompressed_tiff(plain, width, height, raster)
    measurements = {}
    for mode, lib_mode, lib_flags, moon_flags in SAMPLES:
        reference = directory / f"{mode}-libtiff.tif"
        libtime = run("tiffcp", "-s", "-r", str(height), "-c", lib_mode, *lib_flags, plain, reference)
        mb_decoded = directory / f"{mode}-moonccitt.pbm"
        decode_time = run(cli, "decode", "--input", reference, "--output", mb_decoded)
        check_pixels(read_pbm(mb_decoded.read_bytes()), width, height, pixel_hash, f"{name} {mode} libtiff to MoonCCITT")
        moon_tiff = directory / f"{mode}-moonccitt.tif"
        encode_time = run(cli, "encode", "--input", source, "--format", mode, "--tiff", *moon_flags, "--output", moon_tiff)
        lib_decoded = directory / f"{mode}-libtiff-rgb.tif"
        run("tiff2rgba", "-c", "none", "-r", str(height), "-n", moon_tiff, lib_decoded)
        check_pixels(read_libtiff_pixels(lib_decoded), width, height, pixel_hash, f"{name} {mode} MoonCCITT to libtiff")
        ref_len = tiff_fields(reference)[0][279]
        moon_len = tiff_fields(moon_tiff)[0][279]
        if mode == "g4" and not 0.5 <= moon_len / ref_len <= 2.0:
            raise RuntimeError(f"{name}: Group 4 strip sizes differ by more than 2×")
        measurements[mode] = (ref_len, moon_len, libtime, decode_time, encode_time)
    return name, width, height, pixel_hash, measurements


def write_csv(path, rows, timings):
    columns = ["page", "width", "height", "pixel_sha256"]
    for mode, _, _, _ in SAMPLES:
        columns.extend([f"{mode}_libtiff_bytes", f"{mode}_moonccitt_bytes"])
        if timings:
            columns.extend([f"{mode}_libtiff_encode_s", f"{mode}_moonccitt_decode_s", f"{mode}_moonccitt_encode_s"])
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8") as file:
        writer = csv.writer(file, lineterminator="\n")
        writer.writerow(columns)
        for name, width, height, pixel_hash, values in rows:
            row = [name, width, height, pixel_hash]
            for mode, _, _, _ in SAMPLES:
                ref, moon, *seconds = values[mode]
                row.extend([ref, moon])
                if timings:
                    row.extend(f"{value:.6f}" for value in seconds)
            writer.writerow(row)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("--page", help="run one corpus page by PBM basename")
    parser.add_argument("--report", type=Path, default=Path("_build/libtiff-interop.csv"))
    parser.add_argument("--timings", action="store_true", help="include elapsed process and file I/O time")
    parser.add_argument("--jobs", type=int, default=1)
    args = parser.parse_args()
    for tool in ("tiffcp", "tiff2rgba"):
        verify_tool_version(tool)
    manifest = dict(line.split()[::-1] for line in (CORPUS / "SHA256SUMS").read_text().splitlines())
    with ZipFile(CORPUS / "pages.zip") as archive:
        if len(manifest) != 16 or sorted(manifest) != sorted(archive.namelist()):
            raise RuntimeError("the corpus archive must contain the 16 pinned pages")
        pages = {name: archive.read(name) for name in sorted(manifest)}
        for name, data in pages.items():
            if sha256(data).hexdigest() != manifest[name]:
                raise RuntimeError(f"corpus checksum mismatch for {name}")
    if args.page:
        pages = {args.page: pages[args.page]}
    with TemporaryDirectory(prefix="moonccitt-interop-") as temp:
        with ThreadPoolExecutor(max_workers=args.jobs) as pool:
            jobs = []
            for name, data in pages.items():
                directory = Path(temp) / Path(name).stem
                directory.mkdir()
                jobs.append(pool.submit(verify_page, str(args.cli.resolve()), directory, name, data))
            rows = [job.result() for job in jobs]
    write_csv(args.report, rows, args.timings)
    print(f"libtiff {LIBTIFF_VERSION}: {len(rows)} pages, {len(rows) * 6} matching pixel SHA-256 checks")


if __name__ == "__main__":
    main()
