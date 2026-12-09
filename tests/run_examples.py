"""Run the five initial examples, including an independent consumer module."""

import argparse
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
EXAMPLES = ("g4_roundtrip", "g3_1d_2d_modes", "pdf_params_decode", "malformed_guard", "libtiff_interop")


def run_external_g4():
    with tempfile.TemporaryDirectory(prefix="moonccitt-consumer-") as name:
        temp = Path(name)
        consumer = temp / "consumer"
        shutil.copytree(ROOT / "examples" / "g4_roundtrip", consumer)
        (consumer / "moon.mod").write_text(
            'name = "local/moonccitt-smoke"\n'
            'version = "0.1.0"\n'
            'import { "bzdhxj/MoonCCITT@0.1.0" }\n',
            encoding="utf-8",
        )
        subprocess.run(["moon", "work", "init", str(consumer), str(ROOT)], cwd=temp, check=True, timeout=30)
        for target in ("native", "js"):
            subprocess.run(["moon", "run", "--target", target, "."], cwd=consumer, check=True, timeout=60)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path)
    parser.add_argument("--example", choices=EXAMPLES)
    args = parser.parse_args()
    for example in (args.example,) if args.example else EXAMPLES:
        if example == "g4_roundtrip":
            run_external_g4()
        elif example == "libtiff_interop":
            if args.cli is None:
                parser.error("--cli PATH is required for libtiff_interop")
            subprocess.run(
                [sys.executable, str(ROOT / "tests" / "libtiff_interop.py"), str(args.cli.resolve()),
                 "--page", "fips150-05.pbm", "--report", str(ROOT / "_build" / "interop-example.csv")],
                check=True, timeout=60,
            )
        else:
            subprocess.run(["moon", "run", "--target", "native", f"examples/{example}"], cwd=ROOT, check=True, timeout=60)


if __name__ == "__main__":
    main()
