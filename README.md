# MoonCCITT

MoonCCITT is a pure MoonBit CCITT fax codec for one-bit document images. Use it to decode an extracted PDF fax stream, exchange bilevel TIFF files, or convert a bitmap to a CCITT-compressed stream. The library works on native and JavaScript. The native CLI handles files and produces JSON reports.

[Mooncakes library guide](README.mbt.md) · [MoonBit examples](examples) · [Public API signatures](pkg.generated.mbti) · [License](LICENSE)

## Supported formats

| Input or output | Read | Write |
| --- | --- | --- |
| Bare CCITT Group 3 MH | One-dimensional run lengths with optional EOL and RTC | One-dimensional run lengths with configurable EOL, RTC and byte alignment |
| Bare CCITT Group 3 MR | Tagged one- and two-dimensional rows | Tagged rows with a configurable interval between one-dimensional rows |
| Bare CCITT Group 4 MMR | Two-dimensional rows and EOFB | Two-dimensional rows with optional EOFB |
| Classic bilevel TIFF | Single page and single strip, Compression 2, 3 or 4, little- or big-endian IFD | Single page and single strip, Compression 2, 3 or 4, little-endian IFD |
| Netpbm P4 | Single raw bitmap, including header comments and CRLF separators | Single raw bitmap with canonical row padding |

Both fax bit orders and both bilevel polarities are supported. The in-memory bitmap always uses the high bit for the leftmost pixel and `1` for black. The TIFF adapter reads `FillOrder` and `PhotometricInterpretation` from the container.

The supported TIFF layout uses one bit per sample, one sample per pixel and top-left orientation. BigTIFF, tiles, multiple pages or strips, and CCITT uncompressed extensions are outside the supported format subset. For PDF integration, pass the extracted `/CCITTFaxDecode` bytes and their parameters to the library. PDF parsing, JBIG2 and damaged-row recovery are outside the current API.

## Build and run

Use a MoonBit toolchain with native and JavaScript support. The CI workflow pins `0.10.20+65efd5b93`. The command-line examples use Python 3 to unpack the included corpus. JavaScript tests run with Node.js.

```sh
moon version
moon build --target native --release cmd/moonccitt
moon run --target native cmd/moonccitt -- --help
```

The release binary is `_build/native/release/build/cmd/moonccitt/moonccitt`. On Windows the binary ends in `.exe`. The `moon run` invocations below also work from the checkout on either platform.

### Convert a scanned page to Group 4 TIFF and back

The archive contains real P4 scans, so the following commands work from a fresh checkout without preparing an input image.

```sh
python -m zipfile -e tests/corpus/pages.zip _build/readme-demo
moon run --target native cmd/moonccitt -- encode --input _build/readme-demo/fips150-05.pbm --format g4 --tiff --output _build/readme-demo/page.tif
moon run --target native cmd/moonccitt -- inspect --input _build/readme-demo/page.tif --json
moon run --target native cmd/moonccitt -- decode --input _build/readme-demo/page.tif --output _build/readme-demo/decoded.pbm --report _build/readme-demo/report.json
```

`inspect` reports the dimensions, compression code, bit order, polarity and compressed strip size for a TIFF. The `decode` report adds the output format and size. The example page is 1180 × 1532 pixels and uses TIFF compression code `4`.

### Work with bare CCITT data

Bare streams carry the coded rows without a TIFF header. Supply the pixel width with `--columns` when decoding or inspecting one. The sample below writes a Group 4 stream with an end marker so the decoder can infer its height.

```sh
moon run --target native cmd/moonccitt -- encode --input _build/readme-demo/fips150-05.pbm --format g4 --output _build/readme-demo/page.g4
moon run --target native cmd/moonccitt -- decode --input _build/readme-demo/page.g4 --format g4 --columns 1180 --output _build/readme-demo/from-raw.pbm
```

For a Group 3 or Group 4 stream that ends after the last coded row, pass `--no-eob` and `--rows N`. For `rle`, always provide the height when decoding raw data. When fax parameters come from another container, pass the matching bit order, byte alignment and polarity.

### CLI command and option reference

| Command | Purpose | Required arguments |
| --- | --- | --- |
| `encode` | Write bare CCITT or a compressed TIFF from P4, supported TIFF or a configured raw input | `--input FILE --output FILE` |
| `decode` | Write a canonical P4 bitmap | `--input FILE --output FILE` |
| `inspect` | Decode and report dimensions and supported container metadata | `--input FILE` |

| Option | Effect |
| --- | --- |
| `--format rle\|g3\|g3-2d\|g4` | Select the raw fax mode or output TIFF compression. Default `g4`. |
| `--tiff` | Write a classic TIFF with `encode`. |
| `--columns N` / `--rows N` | Give the dimensions of raw input. `--columns` selects raw input and `--rows` sets its height when end markers are disabled. |
| `--k N` | Set the interval for `g3-2d` encoding. Default `4`. |
| `--lsb-first` / `--black-is-0` | Select reversed compressed bit order or black represented by zero. TIFF input takes these values from its tags. |
| `--align` | Byte-align raw rows or add TIFF Group 3 EOL fill bits when encoding TIFF. |
| `--eol` / `--no-eob` | Require or emit raw scanline EOLs, or disable raw end-of-block markers. `g3` and `g3-2d` already use EOLs. Group 4 has no per-line EOL. |
| `--json` / `--report FILE.json` | Print JSON, or write a successful operation report to a file. |
| `--force` | Replace an existing output or report. |

Successful `--json` output is written to standard output. Failures exit with status `1` and write the error to standard error. With `--json`, the error includes `status`, `category` and `message`. Use a different path for each output and report.

## Embed the library

The module path is `Ag108/MoonCCITT`. Its core APIs operate on `Bytes` and return `Result[T, CodecError]`. From a separate consumer module, add the dependency to `moon.mod` and import the root package in `moon.pkg`.

```moonbit
// moon.mod
import {
  "Ag108/MoonCCITT@0.1.0",
}
```

```moonbit
// moon.pkg
import {
  "Ag108/MoonCCITT" @MoonCCITT,
}
```

For a local checkout, run `moon work init ./consumer ./MoonCCITT` from a directory containing both checkouts. The workspace will resolve the dependency to the local library. The independent consumer example creates and verifies that setup on both backends.

Start with `BitImage::new` for packed bitmap data, `pbm_to_bitimage` for P4, or `decode_tiff_bilevel` for a TIFF strip and its tags. Use `encode_ccitt` and `decode_ccitt` for bare streams. Use `encode_tiff_g4` for default Group 4 TIFF output, or `encode_tiff_bilevel` with `TiffOptions` to select compression, polarity and bit order. [Runnable library example](examples/g4_roundtrip/main.mbt) · [API signatures](pkg.generated.mbti)

## Examples, tests and interoperability

| Example | What it exercises |
| --- | --- |
| `g4_roundtrip` | Imports the local library from an independent MoonBit module and checks every pixel on native and JavaScript. |
| `g3_1d_2d_modes` | Compares encoded sizes for MH, MR and MMR with exact round trips. |
| `pdf_params_decode` | Decodes a bare MMR stream using PDF-style width, polarity and alignment. |
| `malformed_guard` | Checks structured errors for an oversized width, incomplete data, an invalid prefix and a step limit. |
| `libtiff_interop` | Exercises a real scanned page in both directions using libtiff. |

```sh
moon fmt --check
moon check --target native
moon check --target js
moon test --target native
moon test --target js
python tests/run_examples.py --example g4_roundtrip
```

To run the CLI smoke test and the full example suite, supply the release executable to the scripts below. Replace the path with its `.exe` variant on Windows. The interop example and the full corpus check require `tiffcp` and `tiff2rgba` from libtiff `4.7.0` on `PATH`.

```sh
python tests/cli_smoke.py _build/native/release/build/cmd/moonccitt/moonccitt
python tests/run_examples.py --cli _build/native/release/build/cmd/moonccitt/moonccitt
python tests/libtiff_interop.py _build/native/release/build/cmd/moonccitt/moonccitt --jobs 2
```

The interop script verifies the hashes of 16 fixed pages, then compares decoded dimensions and canonical pixel SHA-256 values in both directions for MH, MR and MMR. The recorded run matched all 96 pixel checks. Group 4 compressed strip sizes also matched libtiff on every page. The script writes a CSV report that can be compared with the checked-in results. [Per-page results](tests/corpus/libtiff-4.7.0.csv) · [Corpus provenance and third-party notices](THIRD_PARTY_NOTICES)

## Source layout

| Path | Contents |
| --- | --- |
| `MoonCCITT.mbt` | Bitmap model, fax parameters, limits and error types |
| `bitstream.mbt` and `tables.mbt` | Bit-level I/O and CCITT prefix tables |
| `ccitt_dec.mbt`, `ccitt_enc.mbt` and `ccitt_2d.mbt` | Fax framing, coding and changing-element logic |
| `pbm.mbt` and `tiff.mbt` | Container adapters |
| `cmd/moonccitt` | Native CLI |
| `examples` and `tests` | Runnable examples, CLI checks and the libtiff corpus harness |

MoonCCITT is licensed under Apache-2.0. [License](LICENSE)
