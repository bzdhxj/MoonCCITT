///|
test "EOFB determines height when a smaller or larger row hint is present" {
  let image = @MoonCCITT.BitImage::new(8, 2, b"\x80\x40").unwrap()
  let params = @MoonCCITT.FaxParams::new(8, 2)
  let encoded = @MoonCCITT.encode_ccitt(image, params).unwrap()
  for rows in [1, 8] {
    assert_eq(
      @MoonCCITT.decode_ccitt(encoded, { ..params, rows, }).unwrap(),
      image,
    )
  }
}

///|
test "RTC determines height with the raw Group 3 EOL parameter" {
  let image = @MoonCCITT.BitImage::new(8, 2, b"\x80\x40").unwrap()
  let params = @MoonCCITT.FaxParams::new(8, 2, encoding=G3_1D, end_of_line=true)
  let encoded = @MoonCCITT.encode_ccitt(image, params).unwrap()
  assert_eq(
    @MoonCCITT.decode_ccitt(encoded, { ..params, rows: 1, }).unwrap(),
    image,
  )
}

///|
test "positive K selects tagged MR decode independently of the encoded interval" {
  let image = @MoonCCITT.BitImage::new(8, 3, b"\x80\x40\x20").unwrap()
  let params = @MoonCCITT.FaxParams::new(8, 3, encoding=G3_2D(4))
  let encoded = @MoonCCITT.encode_ccitt(image, params).unwrap()
  assert_eq(
    @MoonCCITT.decode_ccitt(encoded, { ..params, encoding: G3_2D(1), }).unwrap(),
    image,
  )
}
