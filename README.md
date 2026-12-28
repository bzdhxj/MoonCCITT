# MoonCCITT

MoonCCITT is a pure MoonBit bilevel document image codec supporting **CCITT Group 3/4** (bidirectional) and **JBIG2** (decoding). Use it to decode extracted PDF `/CCITTFaxDecode` and `/JBIG2Decode` streams, exchange single-page or multi-page bilevel TIFF files, or convert bitmaps to CCITT-compressed streams. The library works identically on `native`, `js`, and `wasm-gc` with zero third-party runtime dependencies. The native CLI handles files and produces JSON reports.

[Mooncakes library guide](README.mbt.md) · [MoonBit examples](examples) · [Public API signatures](pkg.generated.mbti) · [Interoperability](#interoperability) · [Benchmarks](#benchmarks) · [License](LICENSE)

## Supported formats

| Input or output | Read | Write |
| --- | --- | --- |
| Bare CCITT Group 3 MH | One-dimensional run lengths with optional EOL and RTC | One-dimensional run lengths with configurable EOL, RTC and byte alignment |
| Bare CCITT Group 3 MR | Tagged one- and two-dimensional rows | Tagged rows with a configurable interval between one-dimensional rows |
| Bare CCITT Group 4 MMR | Two-dimensional rows and EOFB | Two-dimensional rows with optional EOFB |
| Classic bilevel TIFF | Single-page (`decode_tiff_bilevel`), multi-page (`decode_tiff_pages`), or streaming (`visit_tiff_pages`), single strip per page, Compression 2/3/4, little- or big-endian IFD | Single-page (`encode_tiff_bilevel` / `encode_tiff_g4`), multi-page (`encode_tiff_pages`), or iterator (`encode_tiff_iter`), Compression 2/3/4, little-endian IFD |
| Netpbm P4 | Single raw bitmap, including header comments and CRLF separators | Single raw bitmap with canonical row padding |
| JBIG2 (ISO/IEC 14492) | Sequential/Random-access files & PDF embedded (`JBIG2Globals`): multi-page MQ/MMR, generic and halftone regions, refinement, symbol aggregation, standard and custom Huffman tables | Decoding only (encoding is explicitly out of scope) |
| PDF filter adapters | Direct `/DecodeParms` mapping via `PdfCcittParams` (`decode_pdf_ccitt`) and `PdfJbig2Params` (`decode_pdf_jbig2`) | — |

Both fax bit orders and both bilevel polarities are supported. The in-memory bitmap always uses the high bit for the leftmost pixel and `1` for black.

For large archives, `visit_tiff_pages` decodes one page at a time from the input bytes. A visitor can stop before the next IFD. `encode_tiff_iter` consumes a page iterator and accumulates the encoded TIFF in memory. Both use cumulative limits across pages.

**Explicitly out of scope**: color/grayscale compression, multi-strip/tiled TIFF, BigTIFF, CCITT uncompressed extensions, damaged-row recovery, full PDF object-tree parsing and JBIG2 encoding. See the [segment matrix](docs/FORMAT.md).

## Build and run

Use a MoonBit toolchain with `native`, `js`, and `wasm-gc` support.

```sh
moon version
moon build --target native --release cmd/moonccitt
moon run --target native cmd/moonccitt -- --help
```

### CLI command and option reference

| Command | Purpose | Required arguments |
| --- | --- | --- |
| `encode` | Write bare CCITT or a compressed TIFF from P4, supported TIFF or raw input | `--input FILE --output FILE` |
| `decode` | Write a canonical P4 bitmap (supports `--page N` for multi-page TIFF) | `--input FILE --output FILE` |
| `inspect` | Decode and report dimensions and supported container metadata (TIFF/PBM/JBIG2/raw) | `--input FILE` |
| `jbig2-decode` | Decode standalone or embedded (`--globals FILE`) JBIG2 to P4 PBM | `--input FILE --output FILE [--page N \| --all-pages]` |
| `verify` | Encode and round-trip decode an input image to verify pixel-exact identity | `--input FILE` |
| `bench` | Batch benchmark encode/decode throughput on a file or directory | `--input FILE_OR_DIR` |

### Reproduce a PDF-to-archive conversion

Use `decode_jbig2_pages(data, globals~, limits~)` to get an array of pages. The CLI selects zero-based page `N` with `--page N`. Use `--all-pages` to write all pages to one P4 sequence. Each image starts with its own header.

Run these commands from the repository root in Bash. The inputs are an embedded JBIG2 page and its separate PDF global dictionary. The final command checks that the G4 archive decodes to exactly the same P4 bytes.

```sh
cli=_build/native/release/build/cmd/moonccitt/moonccitt.exe
src=tests/corpus/jbig2/21_pdf_embed_text_basic
"$cli" jbig2-decode --input "$src.jb2" --globals "$src.globals" --output _build/page.pbm --json
"$cli" encode --input _build/page.pbm --format g4 --tiff --output _build/archive.tif
"$cli" inspect --input _build/archive.tif --page 0 --json
"$cli" verify --input _build/archive.tif --format g4 --tiff --json
"$cli" decode --input _build/archive.tif --output _build/decoded.pbm --report _build/page.json
cmp _build/page.pbm _build/decoded.pbm
```

Page numbers start at zero. For bare streams set `--columns`, `--format rle|g3|g3-2d|g4` and, when no end marker is present, `--rows N --no-eob`. Use `--k` for the MR interval, `--align` for byte alignment, `--lsb-first` for reversed fax bit order and `--black-is-0` for inverted samples. Output and report files are written via a temporary file in the destination directory. Use `--force` to replace existing files. With `--json`, errors go to stderr and include a category and diagnostic message.

## Embed the library

The module path is `bzdhxj/MoonCCITT`. Its core APIs operate on `Bytes` and return `Result[T, CodecError]`.

```moonbit
// moon.mod
import {
  "bzdhxj/MoonCCITT@0.3.0",
}
```

```moonbit
// moon.pkg
import {
  "bzdhxj/MoonCCITT" @MoonCCITT,
}
```

```moonbit
fn main {
  let image = @MoonCCITT.BitImage::new(8, 1, b"\x55").unwrap()
  let tiff = @MoonCCITT.encode_tiff_g4(image).unwrap()
  let page = @MoonCCITT.decode_tiff_bilevel(tiff).unwrap()
  println(page.image == image)
}
```

For external inputs, match `Ok(image)` or `Err(error)`. Each operation defaults to 65,536 pixels per dimension, 100 million pixels, 64 MiB each for input and output, and 600 million coded bits or MQ decisions. Use `limits=` to tighten these budgets. JBIG2 input and coding limits include the global dictionary. Repeated composition and canvas copying have a separate pixel-work limit. See the [library guide](README.mbt.md) for error categories, supported segments and runnable examples.

## Examples, tests and interoperability

| Example | What it exercises |
| --- | --- |
| `g4_roundtrip` | Independent consumer module round-tripping G4 on `native`, `js`, and `wasm-gc`. |
| `g3_1d_2d_modes` | Compares encoded sizes for MH, MR and MMR with exact round trips. |
| `pdf_params_decode` | Decodes a bare MMR stream using PDF-style width, polarity and alignment. |
| `malformed_guard` | Checks structured CCITT errors for oversized width, EOF, invalid prefix and step limit. |
| `libtiff_interop` | Exercises a real scanned page in both directions using libtiff 4.7.0. |
| `jbig2_pdf_embed` | Decodes an embedded PDF `/JBIG2Decode` stream with `JBIG2Globals`. |
| `jbig2_symbol_text` | Decodes a standalone JBIG2 file with Symbol Dictionary and Text Region. |
| `jbig2_halftone_page` | Projects a skipped grid and combines gray planes into patterns. |
| `jbig2_refinement_text` | Refines a glyph with a horizontal offset. |
| `jbig2_huffman_stream` | Uses a custom Huffman table to read a collective bitmap. |
| `multipage_tiff_archive` | Packs and unpacks a 3-page mixed-size G4 TIFF archive. |
| `wasm_gc_core` | Exercises CCITT, multi-page TIFF, PDF adapters and JBIG2 on `wasm-gc`. |
| `fuzz_regression_harness` | Exercises adversarial guards across CCITT, cyclic TIFF IFDs and JBIG2 segments. |

```sh
moon fmt --check
moon check --target native
moon check --target js
moon check --target wasm-gc
moon test --target native
moon test --target js
moon test --target wasm-gc
python tests/cli_smoke.py _build/native/release/build/cmd/moonccitt/moonccitt.exe
python tests/run_examples.py --cli _build/native/release/build/cmd/moonccitt/moonccitt.exe
python tests/libtiff_interop.py _build/native/release/build/cmd/moonccitt/moonccitt.exe --jobs 2
python tests/jbig2_interop.py _build/native/release/build/cmd/moonccitt/moonccitt.exe --report _build/jbig2-interop.csv
```

The suite includes **265 tests** per backend (259 source tests plus 6 executable doc tests in `README.mbt.md`, with **107 tests** in the three malformed-input and boundary suites) and builds with zero warnings. CI runs all three backends on Windows and Ubuntu. The independent consumer example imports the local module in a temporary MoonBit workspace.

## Interoperability

The reference tools run in a separate Debian job. Every comparison checks the dimensions and SHA-256 of the row-packed 1-bit pixels, with unused row-tail bits cleared. The reports are uploaded as the `interop-reports` workflow artifact.

| Reference | Fixed inputs | Comparisons | Size or pixel differences | Decode failures |
| --- | --- | ---: | ---: | ---: |
| libtiff 4.7.0 | 16 government scans, MH/MR/MMR, both directions | 96 | 0 | 0 |
| jbig2dec 0.20 | 45 deterministic JBIG2 streams, including four with external globals | 45 | 0 | 0 |

The 45 JBIG2 streams are generated in this repository. They cover MQ templates 0–3, adaptive pixels, typical prediction, MMR, striped pages, random-access files, chained symbol dictionaries, text positioning, halftone skip masks, refinement, aggregation, Huffman tables and PDF embedding. See [interoperability results and additional cases](docs/INTEROP.md) and [timings](docs/BENCHMARKS.md). CI regenerates the corpus and checks that its bytes match Git before comparing the decoded output against both jbig2dec and the stored pixel hashes. The local harness can also use PyMuPDF when the command-line reference is unavailable.

[Scan checksums](tests/corpus/SHA256SUMS) · [CCITT results](tests/corpus/libtiff-4.7.0.csv) · [JBIG2 checksums](tests/corpus/jbig2/manifest.json) · [JBIG2 results](tests/corpus/jbig2-interop.csv) · [Provenance and licenses](THIRD_PARTY_NOTICES)

## Benchmarks

The fixed corpus contains 29,772,748 pixels on 16 pages. The following strip sizes omit TIFF headers and directories. MH and MMR match the reference byte count on every page. MR uses aligned EOLs, reversed bit order and inverted polarity in this interoperability test.

| Coding | libtiff bytes | MoonCCITT bytes | Size ratio |
| --- | ---: | ---: | ---: |
| G3 1D | 2,037,632 | 2,037,632 | 1.000 |
| G3 2D | 2,803,045 | 3,192,744 | 1.139 |
| G4 | 3,361,987 | 3,361,987 | 1.000 |

For a like-for-like release comparison, both native release CLIs ran on Windows 11 with MoonBit `0.10.20+65efd5b93`. Each cell lists encode / decode. Throughput includes process startup and disk I/O. Peak working sets are the largest values observed across the 16 processes per direction. All 96 version/mode/page round trips matched their source pixels.

| Coding | 0.1.0 MPix/s | 0.2.0 MPix/s | 0.1.0 peak MiB | 0.2.0 peak MiB |
| --- | ---: | ---: | ---: | ---: |
| G3 1D | 18.74 / 16.74 | 20.31 / 16.56 | 9.88 / 9.60 | 9.67 / 9.66 |
| G3 2D | 15.94 / 12.52 | 15.30 / 12.66 | 9.77 / 9.60 | 9.86 / 9.69 |
| G4 | 14.90 / 12.15 | 14.55 / 12.23 | 9.78 / 9.66 | 9.90 / 9.73 |

To reproduce the comparison, build the native CLI at `0e5021a` and `5dda5c4` separately. On Windows with Python and `psutil`, run `python tests/compare_releases.py PATH_TO_0_1_CLI PATH_TO_0_2_CLI`. The script alternates launch order and records per-page timing and peak working sets. [Raw measurements](tests/corpus/releases.csv)

Use `bench` to time only in-memory encoding and decoding. It verifies every round trip, reports total bytes and MPix/s, and accepts PBM, TIFF or JBIG2 files. Directory mode processes regular files in the selected directory and uses the selected page of each TIFF. Run once per mode, substituting `g3`, `g3-2d` or `g4`.

```sh
python -m zipfile -e tests/corpus/pages.zip _build/bench-corpus
_build/native/release/build/cmd/moonccitt/moonccitt.exe bench --input _build/bench-corpus --format g4 --json
```

MoonCCITT is licensed under Apache-2.0. [License](LICENSE)
