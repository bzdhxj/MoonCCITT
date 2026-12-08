///|
test "TIFF reads a big-endian IFD with SHORT and LONG scalar fields" {
  let fixture = b"\x4d\x4d\x00\x2a\x00\x00\x00\x08\x00\x06\x01\x00\x00\x03\x00\x00\x00\x01\x00\x08\x00\x00\x01\x01\x00\x03\x00\x00\x00\x01\x00\x01\x00\x00\x01\x03\x00\x03\x00\x00\x00\x01\x00\x02\x00\x00\x01\x06\x00\x03\x00\x00\x00\x01\x00\x00\x00\x00\x01\x11\x00\x04\x00\x00\x00\x01\x00\x00\x00\x62\x01\x17\x00\x04\x00\x00\x00\x01\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xb6"
  let page = @MoonCCITT.decode_tiff_bilevel(fixture).unwrap()
  assert_eq(page.compression, 2)
  assert_eq(page.image.data, b"\x0f")
}

///|
test "TIFF handles MH RLE, G3 MH, G3 MR and G4 with reversed bit order and polarity" {
  let image = @MoonCCITT.BitImage::new(9, 2, b"\x55\x80\xfe\x00").unwrap()
  for
    compression in [
      @MoonCCITT.TiffCompression::Rle,
      Group3,
      Group3_2D(4),
      Group4,
    ] {
    let options = @MoonCCITT.TiffOptions::new(
      compression~,
      lsb_first=true,
      black_is_1=false,
      g3_fill_bits=true,
    )
    let encoded = @MoonCCITT.encode_tiff_bilevel(image, options~).unwrap()
    let page = @MoonCCITT.decode_tiff_bilevel(encoded).unwrap()
    assert_true(page.lsb_first)
    assert_false(page.black_is_1)
    assert_eq(page.image, image)
  }
}

///|
test "TIFF rejects truncated IFD and out-of-range strip" {
  assert_true(
    @MoonCCITT.decode_tiff_bilevel(b"II\x2a\x00\xff\xff\xff\xff")
    is Err(CorruptContainer(_)),
  )
  let image = @MoonCCITT.BitImage::new(8, 1, b"\x00").unwrap()
  let encoded = @MoonCCITT.encode_tiff_g4(image).unwrap()
  let truncated = encoded[:encoded.length() - 1].to_bytes()
  assert_true(
    @MoonCCITT.decode_tiff_bilevel(truncated) is Err(CorruptContainer(_)),
  )
}
