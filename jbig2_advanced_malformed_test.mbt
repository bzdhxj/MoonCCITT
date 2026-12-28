///|
fn jb_change(data : Bytes, offset : Int32, value : Int32) -> Bytes {
  Bytes::makei(data.length(), i => {
    if i == offset {
      value.to_byte()
    } else {
      data[i]
    }
  })
}

///|
test "reject JBIG2 zero pattern width" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_26, 55, 0))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 zero pattern height" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_26, 56, 0))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 excessive pattern count" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_26, 57, 255))
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject JBIG2 reserved pattern flags" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_26, 54, 128))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 zero grid width" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_26, 101, 0))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 zero grid height" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_26, 105, 0))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 oversized grid" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_26, 98, 255))
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject JBIG2 zero grid vector" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_26, 114, 0))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 skip flag with MMR" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_26, 97, 9))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 reserved halftone operator" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_26, 97, 112))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 missing pattern dictionary" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_26, 74, 0))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 gray index outside pattern dictionary" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_26, 60, 2))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 page reference beyond width" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_31, 116, 1))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 page reference beyond height" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_31, 120, 1))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 reserved refinement flags" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_31, 122, 4))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 page refinement without replace" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_31, 121, 0))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 undecoded refinement AT" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_31, 124, 1))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 reserved custom table flags" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_44, 54, 128))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 inverted custom table bounds" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_44, 55, 4))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 oversubscribed table" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_44, 63, 77))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 out of range table prefix tree" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_44, 64, 255))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 reserved height table selector" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_41, 55, 9))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 custom table selector without reference" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_41, 55, 13))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 reserved width table selector" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_41, 55, 33))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 context retention without arithmetic bitmap" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_change(stream_41, 54, 2))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 missing retained context" {
  assert_true(
    @MoonCCITT.decode_jbig2(
      b"\x97\x4a\x42\x32\x0d\x0a\x1a\x0a\x01\x00\x00\x00\x01\x00\x00\x00\x00\x30\x00\x01\x00\x00\x00\x13\x00\x00\x00\x08\x00\x00\x00\x05\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x00\x00\x01\x00\x00\x00\x16\x08\x00\x02\xff\x00\x00\x00\x01\x00\x00\x00\x01\x52\x9c\xea\x9d\x44\x96\x5f\xff\xff\xac\x00\x00\x00\x02\x00\x20\x01\x01\x00\x00\x00\x10\x09\x00\x02\xff\x00\x00\x00\x01\x00\x00\x00\x00\xa3\xff\xff\xac\x00\x00\x00\x03\x06\x20\x02\x01\x00\x00\x00\x1c\x00\x00\x00\x08\x00\x00\x00\x05\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x10\x00\x00\x00\x01\xa9\x43\xff\xff\xac\x00\x00\x00\x08\x31\x00\x01\x00\x00\x00\x00\x00\x00\x00\x0f\x33\x00\x00\x00\x00\x00\x00",
    )
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 two pages over pixel budget" {
  assert_true(
    @MoonCCITT.decode_jbig2_pages(two_jbig2_pages, limits={
      ..@MoonCCITT.Limits::default(),
      max_pixels: 14L,
    })
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject JBIG2 two pages over packed byte budget" {
  assert_true(
    @MoonCCITT.decode_jbig2_pages(two_jbig2_pages, limits={
      ..@MoonCCITT.Limits::default(),
      max_output_bytes: 3,
    })
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject JBIG2 declared page count mismatch" {
  assert_true(
    @MoonCCITT.decode_jbig2_pages(jb_change(two_jbig2_pages, 12, 3))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 second page with repeated association" {
  assert_true(
    @MoonCCITT.decode_jbig2_pages(jb_change(two_jbig2_pages, 60, 1))
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 halftone shared work limit" {
  assert_true(
    @MoonCCITT.decode_jbig2(stream_30, limits={
      ..@MoonCCITT.Limits::default(),
      max_code_steps: 90L,
    })
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject JBIG2 Huffman shared bit limit" {
  assert_true(
    @MoonCCITT.decode_jbig2(stream_41, limits={
      ..@MoonCCITT.Limits::default(),
      max_code_steps: 200L,
    })
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject JBIG2 retained bitmap memory limit" {
  assert_true(
    @MoonCCITT.decode_jbig2(stream_26, limits={
      ..@MoonCCITT.Limits::default(),
      max_output_bytes: 8,
    })
    is Err(LimitExceeded(_)),
  )
}
