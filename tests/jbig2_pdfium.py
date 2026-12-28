"""Check seven additional JBIG2 cases with PDFium via pypdfium2 and Pillow."""

import argparse
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

import pypdfium2 as pdfium

from generate_jbig2_corpus import (
    build_file, grid_to_pbm, halftone_segments, huffman_dictionary, huffman_text,
    page_info_payload, refinement_segments,
)
from jbig2_interop import build_minimal_jbig2_pdf, parse_pbm


def cases(cli):
    for template, op in [(0, 1), (2, 3)]:
        yield f"black background, operator {op}", 18, 12, halftone_segments(cli, template, op)
    for template in (0, 1):
        for typical in (False, True):
            yield (f"intermediate reference, template {template}, TPGRON={typical}", 13, 9,
                   refinement_segments(template, typical, False))
    yield "Huffman text with MQ refinement", 16, 7, [
        (1, 0, [], 1, huffman_dictionary(cli)), (2, 6, [1], 1, huffman_text(refine=True))]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    args = parser.parse_args()
    print(f"PDFium {pdfium.PDFIUM_INFO}")
    with TemporaryDirectory() as directory:
        source = Path(directory) / "input.jb2"
        output = Path(directory) / "output.pbm"
        for name, width, height, segments in cases(args.cli):
            data = build_file([(0, 48, [], 1, page_info_payload(width, height)),
                               *segments, (8, 49, [], 1, b"")], embedded=True)
            source.write_bytes(data)
            subprocess.run([args.cli, "jbig2-decode", "--input", source, "--output", output,
                            "--force"], check=True, timeout=30)
            doc = pdfium.PdfDocument(build_minimal_jbig2_pdf(data, b"", width, height))
            try:
                bitmap = doc[0].render(scale=1, grayscale=True, no_smoothimage=True)
                image = bitmap.to_pil()
                grid = [[int(image.getpixel((x, y)) < 128) for x in range(width)]
                        for y in range(height)]
            finally:
                doc.close()
            if parse_pbm(output.read_bytes()) != parse_pbm(grid_to_pbm(grid)):
                raise ValueError(f"PDFium raster mismatch for {name}")
            print(f"PASS {name}")


if __name__ == "__main__":
    main()
