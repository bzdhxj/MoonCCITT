///|
test "MMR decodes horizontal, pass and vertical on independent scanlines" {
  let params = @MoonCCITT.FaxParams::new(8, 0)
  // H(W2,B2) V0 | Pass V0 | EOFB
  let data = b"\x2f\xc6\x00\x20\x02"
  let image = @MoonCCITT.decode_ccitt(data, params).unwrap()
  assert_eq(image.height, 2)
  assert_eq(image.data, b"\x30\x00")
}

///|
test "MR uses one-dimensional and two-dimensional line tags" {
  let params = @MoonCCITT.FaxParams::new(
    8,
    0,
    encoding=G3_2D(4),
    end_of_line=true,
  )
  // EOL + 1 + MH(W8) | EOL + 0 + V0 | RTC
  let data = b"\x00\x1c\xc0\x05\x00\x18\x00\xc0\x06\x00\x30\x01\x80\x0c"
  let image = @MoonCCITT.decode_ccitt(data, params).unwrap()
  assert_eq(image.data, b"\x00\x00")
}

///|
test "MR cannot start on a two-dimensional line" {
  let params = @MoonCCITT.FaxParams::new(
    8,
    1,
    encoding=G3_2D(4),
    end_of_line=true,
    end_of_block=false,
  )
  assert_true(
    @MoonCCITT.decode_ccitt(b"\x00\x14", params) is Err(InvalidCodeword(_, 0)),
  )
}

///|
test "MMR reports Group 4 uncompressed extension as unsupported" {
  let params = @MoonCCITT.FaxParams::new(8, 1, end_of_block=false)
  assert_true(@MoonCCITT.decode_ccitt(b"\x02", params) is Err(Unsupported(_)))
}
