"""Exercise the native CLI with only the Python standard library."""

import json
from pathlib import Path
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory


def run(cli, *args, expect=0):
    result = subprocess.run(
        [cli, *map(str, args)], text=True, capture_output=True, timeout=30
    )
    if result.returncode != expect:
        raise RuntimeError(f"{args}: expected exit {expect}, got {result.returncode}\n{result.stderr}")
    return result.stdout, result.stderr


def big_endian_archive():
    # Two MH strips: 8 white pixels (10011), then 8 black (00110101 000101).
    archive = bytearray(b"MM" + struct.pack(">HI", 42, 8))
    for index, strip in enumerate([b"\x98", b"\x35\x14"]):
        offset = len(archive) + 2 + 7 * 12 + 4
        tags = [(256, 8), (257, 1), (259, 2), (262, 0), (273, offset),
                (278, 1), (279, len(strip))]
        archive.extend(struct.pack(">H", len(tags)))
        for tag, value in tags:
            if tag in (259, 262):
                archive.extend(struct.pack(">HHIHH", tag, 3, 1, value, 0))
            else:
                archive.extend(struct.pack(">HHII", tag, 4, 1, value))
        archive.extend(struct.pack(">I", offset + 2 if index == 0 else 0))
        archive.extend(strip.ljust(2, b"\0"))
    return archive


def main(cli):
    with TemporaryDirectory() as name:
        root = Path(name)
        source = root / "page.pbm"
        fax = root / "fax.tif"
        output = root / "output.pbm"
        report = root / "report.json"
        source.write_bytes(b"P4\n9 2\n\x55\x80\xfe\x00")
        run(cli, "encode", "--input", source, "--tiff", "--format", "g4", "--output", fax)
        info, _ = run(cli, "inspect", "--input", fax, "--json")
        assert json.loads(info)["compression"] == 4
        run(cli, "decode", "--input", fax, "--output", output, "--report", report)
        assert json.loads(report.read_text(encoding="utf-8"))["width"] == 9
        blocked = root / "blocked.pbm"
        _, err = run(cli, "decode", "--input", fax, "--output", blocked,
                     "--report", report, "--json", expect=1)
        assert "report already exists" in json.loads(err)["message"]
        assert not blocked.exists()
        assert output.read_bytes() == source.read_bytes()
        archive = root / "archive.tif"
        archive.write_bytes(big_endian_archive())
        for number, pixel in enumerate([b"\x00", b"\xff"]):
            data, _ = run(cli, "decode", "--input", archive, "--page", number,
                          "--output", output, "--force", "--json")
            assert json.loads(data)["pages"] == 2
            assert output.read_bytes() == b"P4\n8 1\n" + pixel
        run(cli, "inspect", "--input", archive, "--page", 2, expect=1)
        jb = root / "pages.jb2"
        def blank_page(n, black):
            info = struct.pack(">IIIIBH", 8, 1, 0, 0, 4 if black else 0, 0)
            return (struct.pack(">IBBBI", 2*n, 48, 0, n, 19) + info
                    + struct.pack(">IBBBI", 2*n+1, 49, 0, n, 0))
        jb.write_bytes(blank_page(1, False) + blank_page(2, True))
        export = root / "pages.pbm"
        args = ("jbig2-decode", "--input", jb, "--output", export)
        report, _ = run(cli, *args, "--all-pages", "--json")
        assert json.loads(report)["pages"] == 2
        assert export.read_bytes() == b"P4\n8 1\n\x00P4\n8 1\n\xff"
        run(cli, *args, "--page", 1, "--force")
        assert export.read_bytes() == b"P4\n8 1\n\xff"
        run(cli, *args, "--page", -1, "--force", expect=1)
        run(cli, *args, "--page", 0, "--all-pages", "--force", expect=1)
        run(cli, "inspect", "--input", jb, "--page", 2, expect=1)
        output.write_bytes(b"existing")
        _, error = run(cli, "decode", "--input", fax, "--output", output, "--json", expect=1)
        assert json.loads(error)["status"] == "error"
        assert output.read_bytes() == b"existing"
        run(cli, "decode", "--input", fax, "--output", output, "--force")
        assert output.read_bytes() == source.read_bytes()
        raw = root / "image.fax"
        run(cli, "encode", "--input", source, "--format", "g3-2d", "--k", 4, "--lsb-first", "--output", raw)
        run(cli, "decode", "--input", raw, "--format", "g3-2d", "--columns", 9, "--lsb-first", "--output", output, "--force")
        assert output.read_bytes() == source.read_bytes()
        _, error = run(cli, "inspect", "--input", raw, "--columns", 2147483647, "--json", expect=1)
        assert json.loads(error)["category"] == "LimitExceeded"
        ver_out, _ = run(cli, "verify", "--input", source, "--format", "g4", "--tiff", "--json")
        assert json.loads(ver_out)["verified"] is True
        bench_out, _ = run(cli, "bench", "--input", root, "--format", "g4", "--json")
        assert json.loads(bench_out)["files"] >= 1
        repo_root = Path(__file__).resolve().parents[1]
        jb2_page = repo_root / "tests" / "corpus" / "jbig2" / "21_pdf_embed_text_basic.jb2"
        jb2_glob = repo_root / "tests" / "corpus" / "jbig2" / "21_pdf_embed_text_basic.globals"
        jb2_out = root / "jb2.pbm"
        jb2_json, _ = run(
            cli, "jbig2-decode", "--input", jb2_page, "--globals", jb2_glob,
            "--output", jb2_out, "--json",
        )
        assert json.loads(jb2_json)["width"] == 40
        assert jb2_out.read_bytes().startswith(b"P4\n40 20\n")
        # Archive an embedded PDF stream directly as G4, then verify the raster.
        archived = root / "jbig2.tif"
        run(cli, "encode", "--input", jb2_page, "--globals", jb2_glob, "--tiff",
            "--format", "g4", "--output", archived)
        run(cli, "decode", "--input", archived, "--output", output, "--force")
        assert output.read_bytes() == jb2_out.read_bytes()
        streams = root / "streams"
        streams.mkdir()
        standalone = jb2_page.parent / "16_text_topleft.jb2"
        (streams / "scan.JB2").write_bytes(standalone.read_bytes())
        (streams / "page.PBM").write_bytes(jb2_out.read_bytes())
        (streams / "report.txt").write_text("ignored", encoding="ascii")
        result, _ = run(cli, "bench", "--input", streams, "--json")
        stats = json.loads(result)
        assert stats["files"] == 2 and stats["total_pixels"] == 1600
        bad = streams / "truncated.jb2"
        bad.write_bytes(standalone.read_bytes()[:40])
        _, error = run(cli, "jbig2-decode", "--input", bad, "--output", jb2_out,
                       "--force", "--json", expect=1)
        assert json.loads(error)["category"] == "CorruptContainer"
        assert "truncated" in json.loads(error)["message"]
        assert jb2_out.read_bytes() == output.read_bytes()
        assert not list(root.glob("*.moonccitt-*"))
    print("CLI encode, decode, inspect, verify, bench, jbig2-decode, JSON reports and overwrite checks passed")


if __name__ == "__main__":
    main(str(Path(sys.argv[1]).resolve()))
