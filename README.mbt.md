# MoonCCITT

MoonCCITT encodes and decodes one-bit document images with CCITT Group 3 and Group 4, and decodes JBIG2 (ISO/IEC 14492). The library is pure MoonBit and works on `native`, `js`, and `wasm-gc` without third-party runtime dependencies. It reads and writes bare CCITT streams, raw P4 PBM, classic single-page or multi-page bilevel TIFF, PDF `/CCITTFaxDecode` & `/JBIG2Decode` filter parameters, and standalone or embedded JBIG2 streams.

## Add the library

The module is `bzdhxj/MoonCCITT`. For a registry release, use `moon add bzdhxj/MoonCCITT` or pin the version in your `moon.mod`. This guide describes `0.2.0`.

```moonbit nocheck
///|
import {
  "bzdhxj/MoonCCITT@0.2.0",
}
```

Import the root package in the consuming package's `moon.pkg`. The examples below use this alias.

```moonbit nocheck
///|
import {
  "bzdhxj/MoonCCITT",
}
```

To try a local checkout, run `moon work init ./consumer ./MoonCCITT` from the directory containing both checkouts. Keep the same import declarations and run the consumer from its own directory.

## Encode and decode a Group 4 bitmap

`BitImage::new(width, height, data)` accepts a positive width and height and exactly `ceil(width / 8) * height` bytes. Each row starts on a byte boundary. Bits run left to right from the most significant bit and `1` represents black. The constructor clears unused low bits in the last byte of every row.

This example uses a nine-pixel row to show that the padding is normalized. The default fax parameters select Group 4 and write an end-of-facsimile-block marker (EOFB).

```mbt check
///|
test "Group 4 round trip with row padding" {
  let bitmap = @MoonCCITT.BitImage::new(9, 2, b"\x55\xff\xaa\x7f").unwrap()
  assert_eq(bitmap.data, b"\x55\x80\xaa\x00")

  let params = @MoonCCITT.FaxParams::new(bitmap.width, bitmap.height)
  let coded = @MoonCCITT.encode_ccitt(bitmap, params).unwrap()
  let restored = @MoonCCITT.decode_ccitt(coded, params).unwrap()

  assert_eq(restored, bitmap)
}
```

## Configure bare CCITT streams

`FaxParams::new(columns, rows)` takes dimensions in pixels and rows. Set the named options to match the stream's framing. Encoding is deterministic for a fixed bitmap and set of parameters.

| Parameter | Default | Effect |
| --- | --- | --- |
| `encoding` | `G4` | Select `G3_1D` (MH), `G3_2D(k)` (MR), or `G4` (MMR). |
| `columns` | Required | Pixels per row. This must be positive. |
| `rows` | Required | Number of rows. Use a positive count when `end_of_block=false`. With an end marker, decoding derives the actual height from the stream and allows `rows=0`. |
| `end_of_line` | `false` | Require EOL before Group 3 rows on decode and write an EOL before each Group 3 row on encode. Bare Group 3 decoding also accepts EOL when optional. Group 4 has no per-line EOL. |
| `end_of_block` | `true` | Require and emit RTC for Group 3 or EOFB for Group 4. |
| `encoded_byte_align` | `false` | Use zero padding at raw coded row boundaries. |
| `lsb_first` | `false` | Read and write compressed bits least-significant bit first within each byte. |
| `black_is_1` | `true` | Set the stream sample polarity. The decoded `BitImage` always represents black with one. |
| `damaged_rows_before_error` | `0` | The constructor sets zero. A nonzero setting returns `Unsupported`. |

For Group 3 MR, `k` must be positive. Encoding writes a one-dimensional row at the start and then every `k` rows. The decoder uses the stream's line tags and requires the first row to be one-dimensional. For an RLE stream with neither EOL nor RTC, set `G3_1D`, `encoded_byte_align=true`, `end_of_block=false` and a known height.

### Decode a fax stream extracted from a PDF

Map a negative `/K` to `G4`, zero to `G3_1D` and positive `/K` to `G3_2D(k)`. Match the extracted stream's width, row count, alignment and framing. Pass only the bytes of the `/CCITTFaxDecode` stream. The API accepts codec parameters directly, so PDF dictionaries and page structure stay in the calling application.

The following bytes encode an eight-pixel row with `/K -1`, `/Columns 8`, `/BlackIs1 true` and `/EncodedByteAlign true`.

```mbt check
///|
test "decode an aligned PDF-style fax stream" {
  let params = @MoonCCITT.FaxParams::new(
    8,
    0,
    encoding=G4,
    black_is_1=true,
    encoded_byte_align=true,
  )
  let image = @MoonCCITT.decode_ccitt(b"\x2f\xc0\x00\x10\x01", params).unwrap()
  assert_eq(image.height, 1)
  assert_eq(image.data, b"\x30")
}
```

## Convert between PBM and TIFF

Use `pbm_to_bitimage` for P4 data and `bitimage_to_pbm` to write canonical P4. `encode_tiff_g4` writes a standard Group 4 TIFF with default options. Use `encode_tiff_bilevel` to select another compression or TIFF representation.

```mbt check
///|
test "P4 to Group 3 MR TIFF and back" {
  let pbm = b"P4\n9 2\n\x55\x80\xfe\x00"
  let image = @MoonCCITT.pbm_to_bitimage(pbm).unwrap()
  let options = @MoonCCITT.TiffOptions::new(
    compression=Group3_2D(4),
    lsb_first=true,
    g3_fill_bits=true,
  )
  let tiff = @MoonCCITT.encode_tiff_bilevel(image, options~).unwrap()
  let page = @MoonCCITT.decode_tiff_bilevel(tiff).unwrap()
  assert_eq(page.compression, 3)
  assert_true(page.two_dimensional)
  assert_true(page.lsb_first)
  assert_eq(@MoonCCITT.bitimage_to_pbm(page.image).unwrap(), pbm)
}
```

| `TiffOptions` compression | TIFF code | Fax representation |
| --- | --- | --- |
| `Rle` | 2 | MH with byte-aligned rows |
| `Group3` | 3 | MH with EOL |
| `Group3_2D(k)` | 3 | Tagged MR with EOL |
| `Group4` | 4 | MMR |

`TiffOptions::new` defaults to `Group4`, MSB-first and WhiteIsZero. `g3_fill_bits=true` aligns the end of each TIFF Group 3 EOL to a byte boundary. `TiffPage` returns the normalized bitmap plus `compression`, `two_dimensional`, `lsb_first`, `black_is_1` and `strip_bytes`.

TIFF input accepts both byte orders, both FillOrder values and either bilevel photometric interpretation. TIFF output uses a classic little-endian header with one page and one strip. The supported layout uses one bit per sample, one sample per pixel and top-left orientation.

## Bound memory and decoding work

Pass `limits=` to bitmap construction, encoding or decoding. Tighten the defaults for the document sizes and input sources your application handles. The dimensions and packed byte count are validated before allocation, and the decoder applies a coded-bit budget as the input advances.

| `Limits::default()` field | Value |
| --- | ---: |
| `max_width` / `max_height` | 65,536 each |
| `max_pixels` | 100,000,000 |
| `max_input_bytes` | 64 MiB |
| `max_output_bytes` | 64 MiB |
| `max_code_steps` | 600,000,000 coded bits |

The output byte budget covers the generated bitmap, encoded stream or container, depending on the operation. It is a logical size limit. Process memory also includes working buffers and the runtime.

```mbt check
///|
test "reject a fax wider than the application permits" {
  let limits = { ..@MoonCCITT.Limits::default(), max_width: 4096, }
  let params = @MoonCCITT.FaxParams::new(5000, 1, end_of_block=false)
  let result = @MoonCCITT.decode_ccitt(b"", params, limits~)
  assert_true(result is Err(LimitExceeded(_)))
}
```

## Handle codec errors

The examples use `unwrap()` with fixed inputs. For external data, match the `Result[T, CodecError]` so the caller can handle the failure.

| Error | Meaning |
| --- | --- |
| `InvalidParam(message)` | An argument, bitmap length or stream configuration is invalid. |
| `LimitExceeded(message)` | An input, dimension, pixel, output or coded-bit budget is exceeded. |
| `InvalidCodeword(bit_offset, row)` | The prefix, framing or row transition is invalid. |
| `UnexpectedEof(bit_offset, row)` | The stream ended before a complete code, scanline or end marker. |
| `CorruptContainer(message)` | The P4 or TIFF structure is malformed or truncated. |
| `Unsupported(message)` | The input requests a feature outside the supported format subset. |

Bit offsets and rows start at zero. For TIFF fax errors, the offset is relative to the compressed strip. The current format subset excludes PDF file parsing, JBIG2, BigTIFF, multiple TIFF pages or strips, tiles, uncompressed CCITT extensions and damaged-row recovery.

## API at a glance

| Task | Entry point |
| --- | --- |
| Construct or normalize a packed bitmap | `BitImage::new` |
| Decode or encode a raw fax stream | `decode_ccitt` / `encode_ccitt` |
| Decode a single-strip bilevel TIFF | `decode_tiff_bilevel` |
| Encode TIFF with defaults or custom settings | `encode_tiff_g4` / `encode_tiff_bilevel` |
| Read or write raw P4 PBM | `pbm_to_bitimage` / `bitimage_to_pbm` |

Apache-2.0.
