"""Compare two native CLI builds on the same pinned pages (Windows, psutil)."""

import argparse
import csv
from hashlib import sha256
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import time
from zipfile import ZipFile

import psutil

from libtiff_interop import CORPUS, read_pbm


def measure(command):
    start = time.perf_counter()
    peak = 0
    with subprocess.Popen(command, stdout=subprocess.DEVNULL) as child:
        try:
            process = psutil.Process(child.pid)
            while child.poll() is None:
                peak = max(peak, process.memory_info().peak_wset)
                if time.perf_counter() - start > 45:
                    child.kill()
                    raise TimeoutError(command)
                time.sleep(0.002)
        except psutil.NoSuchProcess:
            pass
        if child.wait() != 0 or not peak:
            raise RuntimeError(f"could not measure {command}")
    return time.perf_counter() - start, peak


def compare(baseline, candidate):
    checksums = dict(line.split()[::-1] for line in (CORPUS / "SHA256SUMS").read_text().splitlines())
    with TemporaryDirectory() as tmp, ZipFile(CORPUS / "pages.zip") as archive:
        if len(checksums) != 16 or sorted(checksums) != sorted(archive.namelist()):
            raise ValueError("expected all 16 pinned scans")
        builds = [("0.1.0", baseline), ("0.2.0", candidate)]
        for mode in ("g3", "g3-2d", "g4"):
            for index, name in enumerate(sorted(checksums)):
                source = Path(tmp) / name
                data = archive.read(name)
                if sha256(data).hexdigest() != checksums[name]:
                    raise ValueError(f"checksum mismatch for {name}")
                source.write_bytes(data)
                width, height, raster = read_pbm(data)
                # Alternate launch order to distribute file-cache effects.
                for version, cli in (builds if index % 2 == 0 else builds[::-1]):
                    fax = source.with_suffix(".tif")
                    restored = source.with_suffix(".out.pbm")
                    enc, enc_peak = measure([cli, "encode", "--format", mode, "--tiff",
                                             "--input", source, "--output", fax, "--force"])
                    dec, dec_peak = measure([cli, "decode", "--input", fax,
                                             "--output", restored, "--force"])
                    if read_pbm(restored.read_bytes()) != (width, height, raster):
                        raise ValueError(f"round trip failed for {version} {mode} {name}")
                    yield [version, mode, name, width * height, fax.stat().st_size,
                           f"{enc:.6f}", f"{dec:.6f}", enc_peak, dec_peak]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--report", type=Path, default=Path("_build/releases.csv"))
    args = parser.parse_args()
    if not psutil.WINDOWS:
        parser.error("PeakWorkingSet measurements require Windows")
    rows = list(compare(args.baseline.resolve(), args.candidate.resolve()))
    args.report.parent.mkdir(exist_ok=True, parents=True)
    with args.report.open("w", newline="", encoding="utf-8") as file:
        writer = csv.writer(file, lineterminator="\n")
        writer.writerow(["version", "mode", "page", "pixels", "tiff_bytes", "encode_s",
                         "decode_s", "encode_peak_bytes", "decode_peak_bytes"])
        writer.writerows(rows)
    print(f"{len(rows)} verified round trips saved to {args.report}")
