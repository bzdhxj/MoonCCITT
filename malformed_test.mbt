///|
fn decode(
  raw : Bytes,
  width~ : Int32 = 8,
  rows~ : Int32 = 1,
  encoding~ : @MoonCCITT.FaxEncoding = G4,
  eol~ : Bool = false,
  eob~ : Bool = false,
  align~ : Bool = false,
  limits~ : @MoonCCITT.Limits = @MoonCCITT.Limits::default(),
) -> Result[@MoonCCITT.BitImage, @MoonCCITT.CodecError] {
  let params = @MoonCCITT.FaxParams::new(
    width,
    rows,
    encoding~,
    end_of_line=eol,
    end_of_block=eob,
    encoded_byte_align=align,
  )
  @MoonCCITT.decode_ccitt(raw, params, limits~)
}

///|
test "reject zero fax width" {
  assert_true(decode(b"", width=0) is Err(InvalidParam(_)))
}

///|
test "reject negative fax width" {
  assert_true(decode(b"", width=-1) is Err(InvalidParam(_)))
}

///|
test "reject negative fax height" {
  assert_true(decode(b"", rows=-1) is Err(InvalidParam(_)))
}

///|
test "reject unspecified fax height without EOFB" {
  assert_true(decode(b"", rows=0) is Err(InvalidParam(_)))
}

///|
test "reject impossible fax width before reading" {
  assert_true(decode(b"", width=2147483647) is Err(LimitExceeded(_)))
}

///|
test "reject impossible fax height before reading" {
  assert_true(decode(b"", rows=2147483647) is Err(LimitExceeded(_)))
}

///|
test "reject fax exceeding the width budget" {
  assert_true(
    decode(b"", limits={ ..@MoonCCITT.Limits::default(), max_width: 7, })
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject fax exceeding the height budget" {
  assert_true(
    decode(b"", rows=2, limits={
      ..@MoonCCITT.Limits::default(),
      max_height: 1,
    })
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject fax exceeding the total pixel budget" {
  assert_true(
    decode(b"", rows=2, limits={
      ..@MoonCCITT.Limits::default(),
      max_pixels: 15L,
    })
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject fax exceeding the source byte budget" {
  assert_true(
    decode(b"\x80", limits={
      ..@MoonCCITT.Limits::default(),
      max_input_bytes: 0,
    })
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject fax exceeding the packed byte budget" {
  assert_true(
    decode(b"", rows=2, limits={
      ..@MoonCCITT.Limits::default(),
      max_output_bytes: 1,
    })
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject fax exceeding the code step budget" {
  assert_true(
    decode(b"\x80", limits={
      ..@MoonCCITT.Limits::default(),
      max_code_steps: 0L,
    })
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject negative MR K" {
  assert_true(decode(b"", encoding=G3_2D(-1)) is Err(InvalidParam(_)))
}

///|
test "reject zero MR K" {
  assert_true(decode(b"", encoding=G3_2D(0)) is Err(InvalidParam(_)))
}

///|
test "reject empty MMR data" {
  assert_true(decode(b"") is Err(UnexpectedEof(0L, 0)))
}

///|
test "reject unknown two dimensional prefix" {
  assert_true(decode(b"\x00") is Err(InvalidCodeword(_, 0)))
}

///|
test "reject MMR vertical offset beyond the right edge" {
  assert_true(decode(b"\x60") is Err(InvalidCodeword(_, 0)))
}

///|
test "reject MMR vertical offset left of the first pixel" {
  assert_true(decode(b"\x08", width=1) is Err(InvalidCodeword(_, 0)))
}

///|
test "reject a short EOFB" {
  assert_true(decode(b"\x80\x08", eob=true) is Err(UnexpectedEof(_, 1)))
}

///|
test "reject an EOFB with zero rows" {
  assert_true(decode(b"\x00\x10\x01", rows=0, eob=true) is Err(InvalidParam(_)))
}

///|
test "reject a dynamic height that exceeds the pixel budget" {
  assert_true(
    decode(b"\xc0", rows=0, eob=true, limits={
      ..@MoonCCITT.Limits::default(),
      max_pixels: 8L,
    })
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject broken byte alignment" {
  assert_true(decode(b"\xff", align=true) is Err(InvalidCodeword(_, 0)))
}

///|
test "reject missing mandatory EOL" {
  assert_true(
    decode(b"\x98", encoding=G3_1D, eol=true) is Err(InvalidCodeword(_, 0)),
  )
}

///|
test "reject EOL in Group 4 parameters" {
  assert_true(decode(b"", eol=true) is Err(InvalidParam(_)))
}

///|
test "reject a truncated MR tag" {
  assert_true(
    decode(b"\x00", encoding=G3_2D(4), eol=true) is Err(UnexpectedEof(_, 0)),
  )
}

///|
test "reject a zero-length trailing MH black run" {
  assert_true(decode(b"\x1c\x37", encoding=G3_1D) is Err(InvalidCodeword(_, 0)))
}

///|
test "reject a PBM text format" {
  assert_true(@MoonCCITT.pbm_to_bitimage(b"P1\n1 1\n0") is Err(Unsupported(_)))
}

///|
test "reject PBM extra raster bytes" {
  assert_true(
    @MoonCCITT.pbm_to_bitimage(b"P4\n1 1\n\xff\xff") is Err(CorruptContainer(_)),
  )
}

///|
test "reject PBM zero height" {
  assert_true(
    @MoonCCITT.pbm_to_bitimage(b"P4\n1 0\n") is Err(CorruptContainer(_)),
  )
}

///|
test "reject PBM missing header separator" {
  assert_true(
    @MoonCCITT.pbm_to_bitimage(b"P48 1\n\xff") is Err(CorruptContainer(_)),
  )
}

///|
test "reject PBM comment with missing raster" {
  assert_true(
    @MoonCCITT.pbm_to_bitimage(b"P4\n8 1# no end") is Err(CorruptContainer(_)),
  )
}

///|
test "reject truncated TIFF header" {
  assert_true(
    @MoonCCITT.decode_tiff_bilevel(b"MM\x00") is Err(CorruptContainer(_)),
  )
}

///|
test "reject a wrong TIFF magic" {
  assert_true(
    @MoonCCITT.decode_tiff_bilevel(b"II\x29\x00\x08\x00\x00\x00")
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject a BigTIFF header" {
  assert_true(
    @MoonCCITT.decode_tiff_bilevel(b"II\x2b\x00\x08\x00\x00\x00")
    is Err(Unsupported(_)),
  )
}

///|
test "reject a TIFF IFD that points inside its header" {
  assert_true(
    @MoonCCITT.decode_tiff_bilevel(b"II\x2a\x00\x04\x00\x00\x00")
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject an IFD entry count past the input" {
  assert_true(
    @MoonCCITT.decode_tiff_bilevel(b"II\x2a\x00\x08\x00\x00\x00\xff\xff")
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject a second TIFF IFD" {
  assert_true(
    @MoonCCITT.decode_tiff_bilevel(
      b"II\x2a\x00\x08\x00\x00\x00\x00\x00\x08\x00\x00\x00",
    )
    is Err(Unsupported(_)),
  )
}

///|
test "reject rows that conflict with the bitmap for encoding" {
  assert_true(
    @MoonCCITT.encode_ccitt(
      @MoonCCITT.BitImage::new(8, 1, b"\x00").unwrap(),
      @MoonCCITT.FaxParams::new(8, 2),
    )
    is Err(InvalidParam(_)),
  )
}

///|
test "reject width that conflicts with the bitmap for encoding" {
  assert_true(
    @MoonCCITT.encode_ccitt(
      @MoonCCITT.BitImage::new(8, 1, b"\x00").unwrap(),
      @MoonCCITT.FaxParams::new(9, 1),
    )
    is Err(InvalidParam(_)),
  )
}
