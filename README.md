# MoonCCITT

MoonCCITT is a pure MoonBit bilevel document image codec supporting **CCITT Group 3/4** (bidirectional) and **JBIG2** (decoding). Use it to decode extracted PDF `/CCITTFaxDecode` and `/JBIG2Decode` streams, exchange single-page or multi-page bilevel TIFF files, or convert bitmaps to CCITT-compressed streams. The library works identically on `native`, `js`, and `wasm-gc` with zero third-party runtime dependencies. The native CLI handles files and produces JSON reports.

[Mooncakes library guide](README.mbt.md) · [MoonBit examples](examples) · [Public API signatures](pkg.generated.mbti) · [License](LICENSE)

## Supported formats

| Input or output | Read | Write |
| --- | --- | --- |
| Bare CCITT Group 3 MH | One-dimensional run lengths with optional EOL and RTC | One-dimensional run lengths with configurable EOL, RTC and byte alignment |
| Bare CCITT Group 3 MR | Tagged one- and two-dimensional rows | Tagged rows with a configurable interval between one-dimensional rows |
| Bare CCITT Group 4 MMR | Two-dimensional rows and EOFB | Two-dimensional rows with optional EOFB |
| Classic bilevel TIFF | Single-page (`decode_tiff_bilevel`) or multi-page (`decode_tiff_pages`), single strip per page, Compression 2/3/4, little- or big-endian IFD | Single-page or multi-page (`encode_tiff_pages`), Compression 2/3/4, little-endian IFD |
| Netpbm P4 | Single raw bitmap, including header comments and CRLF separators | Single raw bitmap with canonical row padding |
| JBIG2 (ISO/IEC 14492) | Sequential/Random-access files & PDF embedded (`JBIG2Globals`): MQ arithmetic coder, Generic Region (templates 0–3, TPGDON, MMR), Symbol Dictionary & Text Region | Decoding only (encoding is explicitly out of scope) |
| PDF filter adapters | Direct `/DecodeParms` mapping via `PdfCcittParams` (`decode_pdf_ccitt`) and `PdfJbig2Params` (`decode_pdf_jbig2`) | — |

Both fax bit orders and both bilevel polarities are supported. The in-memory bitmap always uses the high bit for the leftmost pixel and `1` for black.

**Explicitly out of scope**: color/grayscale compression, multi-strip/tiled TIFF, BigTIFF, CCITT uncompressed extensions, damaged-row recovery, full PDF object-tree parsing, JBIG2 encoding, and JBIG2 pattern/halftone/refinement/Huffman segments (all return structured `Unsupported` errors).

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
| `jbig2-decode` | Decode standalone or embedded (`--globals FILE`) JBIG2 to P4 PBM | `--input FILE --output FILE` |
| `verify` | Encode and round-trip decode an input image to verify pixel-exact identity | `--input FILE` |
| `bench` | Batch benchmark encode/decode throughput on a file or directory | `--input FILE_OR_DIR` |

## Embed the library

The module path is `bzdhxj/MoonCCITT`. Its core APIs operate on `Bytes` and return `Result[T, CodecError]`.

```moonbit
// moon.mod
import {
  "bzdhxj/MoonCCITT@0.2.0",
}
```

```moonbit
// moon.pkg
import {
  "bzdhxj/MoonCCITT" @MoonCCITT,
}
```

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

All **167 tests** (including **63 malformed/boundary tests**) pass across `native`, `js`, and `wasm-gc`. External differential tests pass **96/96** pixel SHA-256 checks against `libtiff 4.7.0` and **24/24** pixel SHA-256 checks against Artifex `jbig2dec`. [CCITT results](tests/corpus/libtiff-4.7.0.csv) · [JBIG2 results](tests/corpus/jbig2-interop.csv) · [Benchmarks](docs/BENCHMARKS.md) · [Third-party notices](THIRD_PARTY_NOTICES)

MoonCCITT is licensed under Apache-2.0. [License](LICENSE)
