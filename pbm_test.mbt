///|
test "PBM preserves a raster starting with a whitespace byte" {
  let image = @MoonCCITT.pbm_to_bitimage(b"P4\n# comment\n8 1\n\x20").unwrap()
  assert_eq(image.data, b"\x20")
  assert_eq(@MoonCCITT.bitimage_to_pbm(image).unwrap(), b"P4\n8 1\n\x20")
}

///|
test "PBM supports CRLF and clears unused raster bits" {
  let image = @MoonCCITT.pbm_to_bitimage(b"P4\r\n9 1\r\n\xfe\xff").unwrap()
  assert_eq(image.data, b"\xfe\x80")
}

///|
test "PBM rejects a missing raster byte" {
  assert_true(
    @MoonCCITT.pbm_to_bitimage(b"P4\n9 1\n\xff") is Err(CorruptContainer(_)),
  )
}

///|
test "PBM rejects a dimension that overflows Int32" {
  assert_true(
    @MoonCCITT.pbm_to_bitimage(b"P4\n2147483648 1\n") is Err(LimitExceeded(_)),
  )
}
