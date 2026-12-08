///|
test "MH encoder emits standard code bits and clears padding" {
  let image = @MoonCCITT.BitImage::new(8, 1, b"\xff").unwrap()
  let params = @MoonCCITT.FaxParams::new(
    8,
    1,
    encoding=G3_1D,
    end_of_block=false,
  )
  assert_eq(@MoonCCITT.encode_ccitt(image, params).unwrap(), b"\x35\x14")
}

///|
test "MMR encoder emits horizontal, pass and vertical modes" {
  let image = @MoonCCITT.BitImage::new(8, 2, b"\x30\x00").unwrap()
  let params = @MoonCCITT.FaxParams::new(8, 2, end_of_block=false)
  assert_eq(@MoonCCITT.encode_ccitt(image, params).unwrap(), b"\x2f\xc6")
}

///|
test "MR with K=1 emits only tagged MH scanlines" {
  let image = @MoonCCITT.BitImage::new(8, 2, b"\x00\x00").unwrap()
  let params = @MoonCCITT.FaxParams::new(
    8,
    2,
    encoding=G3_2D(1),
    end_of_block=false,
  )
  assert_eq(@MoonCCITT.encode_ccitt(image, params).unwrap(), b"\xcf\x30")
}

///|
test "MH handles multiple extended makeup words in both colors" {
  let image = @MoonCCITT.BitImage::new(
    5201,
    2,
    Bytes::makei(1302, i => if i < 651 { b'\x00' } else { b'\xff' }),
  ).unwrap()
  let params = @MoonCCITT.FaxParams::new(5201, 2, encoding=G3_1D)
  let encoded = @MoonCCITT.encode_ccitt(image, params).unwrap()
  assert_eq(@MoonCCITT.decode_ccitt(encoded, params).unwrap(), image)
}
