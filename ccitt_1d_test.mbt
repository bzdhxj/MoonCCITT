///|
test "MH decodes the standard eight-white code" {
  let params = @MoonCCITT.FaxParams::new(
    8,
    1,
    encoding=G3_1D,
    end_of_block=false,
  )
  let image = @MoonCCITT.decode_ccitt(b"\x98", params).unwrap()
  assert_eq(image.data, b"\x00")
}

///|
test "MH decodes an initial zero white run for eight black pixels" {
  let params = @MoonCCITT.FaxParams::new(
    8,
    1,
    encoding=G3_1D,
    end_of_block=false,
  )
  let image = @MoonCCITT.decode_ccitt(b"\x35\x14", params).unwrap()
  assert_eq(image.data, b"\xff")
}

///|
test "MH can consume required EOL followed by a byte-aligned mixed row" {
  let params = @MoonCCITT.FaxParams::new(
    8,
    1,
    encoding=G3_1D,
    end_of_line=true,
    encoded_byte_align=true,
    end_of_block=false,
  )
  let image = @MoonCCITT.decode_ccitt(b"\x00\x1b\x60", params).unwrap()
  assert_eq(image.data, b"\x0f")
}

///|
test "MH rejects a terminating run past the declared width" {
  let params = @MoonCCITT.FaxParams::new(
    7,
    1,
    encoding=G3_1D,
    end_of_block=false,
  )
  assert_true(
    @MoonCCITT.decode_ccitt(b"\x98", params) is Err(InvalidCodeword(_, 0)),
  )
}

///|
test "MH reports a truncated prefix and row" {
  let params = @MoonCCITT.FaxParams::new(
    8,
    1,
    encoding=G3_1D,
    end_of_block=false,
  )
  assert_true(
    @MoonCCITT.decode_ccitt(b"\x35", params) is Err(UnexpectedEof(8L, 0)),
  )
}
