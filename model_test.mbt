///|
test "image normalizes the last byte of every row" {
  let image = @MoonCCITT.BitImage::new(9, 2, b"\x01\xff\xfe\x7f").unwrap()
  assert_eq(image.width, 9)
  assert_eq(image.height, 2)
  assert_eq(image.data, b"\x01\x80\xfe\x00")
}

///|
test "image rejects zero dimensions and incorrect row stride" {
  assert_true(@MoonCCITT.BitImage::new(0, 1, b"") is Err(InvalidParam(_)))
  assert_true(@MoonCCITT.BitImage::new(1, 0, b"") is Err(InvalidParam(_)))
  assert_true(
    @MoonCCITT.BitImage::new(9, 2, b"\x00\x00") is Err(InvalidParam(_)),
  )
}

///|
test "image rejects a declared width and allocation beyond the default limit" {
  assert_true(
    @MoonCCITT.BitImage::new(2147483647, 1, b"") is Err(LimitExceeded(_)),
  )
}
