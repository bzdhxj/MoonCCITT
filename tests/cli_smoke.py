"""Exercise the native CLI with only the Python standard library."""

import json
from pathlib import Path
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
        assert output.read_bytes() == source.read_bytes()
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
        assert not list(root.glob("*.moonccitt-*"))
    print("CLI encode, decode, inspect, verify, bench, jbig2-decode, JSON reports and overwrite checks passed")


if __name__ == "__main__":
    main(str(Path(sys.argv[1]).resolve()))
