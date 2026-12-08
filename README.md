# MoonCCITT

MoonCCITT is a dependency-free MoonBit codec for bilevel document images. The
library runs on native and JavaScript. The native CLI converts P4 PBM, bare
CCITT streams and classic single-page, single-strip TIFF.

| Format | Read and write |
| --- | --- |
| Bare CCITT | Group 3 MH and MR, Group 4 MMR, MSB-first and LSB-first |
| TIFF | Compression 2, 3 and 4, both FillOrder values and both bilevel photometric interpretations |
| PBM | Raw P4 |

## Use from MoonBit

Create a consumer module with `import { "Ag108/MoonCCITT@0.1.0" }` in its
`moon.mod`. To use the checkout locally, run
`moon work init <consumer-directory> <MoonCCITT-checkout>` from a shared
workspace directory. Import the package in the consumer's `moon.pkg`:

```moonbit
import {
  "Ag108/MoonCCITT" @fax,
}
```

```moonbit
let image = @fax.BitImage::new(9, 2, b"\x55\x80\xaa\x00").unwrap()
let params = @fax.FaxParams::new(image.width, image.height)
let coded = @fax.encode_ccitt(image, params).unwrap()
let restored = @fax.decode_ccitt(coded, params).unwrap()
```

`BitImage` packs each row most-significant bit first with one for black pixels.
Unused row bits are always zero. `FaxParams` sets raw stream framing and
polarity. Pass `limits=` to customize input, bitmap, encoded-output and
coded-bit budgets. The library returns `Result` with `CodecError` for failures.

## CLI

```sh
moon build --target native --release cmd/moonccitt
moon run --target native cmd/moonccitt -- encode --input page.pbm --format g4 --tiff --output page.tif
moon run --target native cmd/moonccitt -- inspect --input page.tif --json
moon run --target native cmd/moonccitt -- decode --input page.tif --output decoded.pbm --report report.json
```

The built command lives at `_build/native/release/build/cmd/moonccitt/moonccitt`
with an `.exe` suffix on Windows. To decode bare CCITT, supply `--columns`
and select `--format rle|g3|g3-2d|g4`. For streams without an end marker, supply
`--rows`; set `--no-eob` for G3 or G4. The CLI requires `--force` to replace
an existing output.

## Run the examples and checks

```sh
moon fmt --check
moon check --target native
moon check --target js
moon test --target native
moon test --target js
python tests/run_examples.py --cli <path-to-built-command>
python tests/libtiff_interop.py <path-to-built-command>
```

The example runner covers a clean external G4 consumer, a G3/G4 size
comparison, a bare PDF-style fax stream, malformed inputs and a libtiff
exchange. The last example and the differential test require `tiffcp` and
`tiff2rgba` from libtiff 4.7.0. Corpus sources and rights are listed in
[THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES).

The public API is listed in [pkg.generated.mbti](pkg.generated.mbti).
