///|
let jb_page : Bytes = b"\x00\x00\x00\x00\x30\x00\x01\x00\x00\x00\x13\x00\x00\x00\x08\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"

///|
let jb_region : Bytes = b"\x00\x00\x00\x01\x26\x00\x01\x00\x00\x00\x18\x00\x00\x00\x08\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x06\x02\xff\xff\x7f\xff\xac"

///|
test "reject missing MQ terminator inside a correctly sized segment" {
  let broken = jb_region[:jb_region.length() - 2].to_owned() + b"\x00\x00"
  assert_true(
    @MoonCCITT.decode_jbig2(jb_page + broken) is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 adaptive template referencing an undecoded pixel" {
  let broken = Bytes::makei(jb_region.length(), i => {
    if i == 30 {
      b'\x00'
    } else {
      jb_region[i]
    }
  })
  assert_true(
    @MoonCCITT.decode_jbig2(jb_page + broken) is Err(CorruptContainer(_)),
  )
}

///|
test "reject duplicate segment numbers" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_page + jb_region + jb_region)
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject a page segment inside JBIG2Globals" {
  assert_true(
    @MoonCCITT.decode_jbig2(jb_region, globals=jb_page)
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject cross-page region association" {
  let other = Bytes::makei(jb_region.length(), i => {
    if i == 6 {
      b'\x02'
    } else {
      jb_region[i]
    }
  })
  assert_true(
    @MoonCCITT.decode_jbig2(jb_page + other) is Err(CorruptContainer(_)),
  )
}

///|
test "reject symbol ID three when the dictionary exports only three symbols" {
  let data = b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x19\x00\x00\x03\xff\xfd\xff\x02\xfe\xfe\xfe\x00\x00\x00\x03\x00\x00\x00\x03\x94\x6a\x8d\x9f\xff\xff\xac\x00\x00\x00\x01\x30\x00\x01\x00\x00\x00\x13\x00\x00\x00\x08\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x06\x20\x00\x01\x00\x00\x00\x1c\x00\x00\x00\x08\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x10\x00\x00\x00\x01\xa9\x25\xff\xff\xac"
  assert_true(
    @MoonCCITT.decode_jbig2(data)
    is Err(CorruptContainer("JBIG2 text region symbol ID out of range")),
  )
}

///|
test "MQ step limit spans multiple JBIG2 regions" {
  let second = Bytes::makei(jb_region.length(), i => {
    if i == 3 {
      b'\x02'
    } else {
      jb_region[i]
    }
  })
  let limits = { ..@MoonCCITT.Limits::default(), max_code_steps: 15L, }
  assert_true(@MoonCCITT.decode_jbig2(jb_page + jb_region, limits~) is Ok(_))
  assert_true(
    @MoonCCITT.decode_jbig2(jb_page + jb_region + second, limits~)
    is Err(LimitExceeded(_)),
  )
}

///|
test "unknown-length generic region honors row count and resumes segment parsing" {
  let unknown = Bytes::makei(jb_region.length(), i => {
    if i >= 7 && i <= 10 {
      b'\xff'
    } else {
      jb_region[i]
    }
  })
  let stream = jb_page + unknown + b"\x00\x00\x00\x01"
  assert_eq(@MoonCCITT.decode_jbig2(stream).unwrap().data, b"\xff")
  assert_true(
    @MoonCCITT.decode_jbig2(stream + b"\x00") is Err(CorruptContainer(_)),
  )
  assert_true(
    @MoonCCITT.decode_jbig2(jb_page + unknown) is Err(CorruptContainer(_)),
  )
  assert_true(
    @MoonCCITT.decode_jbig2(jb_page + unknown + b"\x00\x00\x00\x02")
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject invalid operator even for an intermediate generic region" {
  let intermediate = Bytes::makei(jb_region.length(), i => {
    match i {
      4 => b'\x24'
      27 => b'\x05'
      _ => jb_region[i]
    }
  })
  assert_true(
    @MoonCCITT.decode_jbig2(jb_page + intermediate) is Err(CorruptContainer(_)),
  )
}

///|
test "unknown-length MMR region uses only the declared rows" {
  let header = b"\x00\x00\x00\x01\x26\x00\x01\xff\xff\xff\xff"
  let region = b"\x00\x00\x00\x08\x00\x00\x00\x02\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01"
  let stream = jb_page + header + region + b"\x80\x00\x00\x00\x00\x00\x01"
  assert_eq(@MoonCCITT.decode_jbig2(stream).unwrap().data, b"\x00")
}

///|
test "reject missing end-of-file header in random access organization" {
  let header = b"\x97\x4a\x42\x32\x0d\x0a\x1a\x0a\x00\x00\x00\x00\x01"
  assert_true(
    @MoonCCITT.decode_jbig2(header + jb_page) is Err(CorruptContainer(_)),
  )
}

///|
test "reject empty JBIG2 stream" {
  assert_true(@MoonCCITT.decode_jbig2(b"") is Err(CorruptContainer(_)))
}

///|
test "reject truncated JBIG2 file header" {
  assert_true(
    @MoonCCITT.decode_jbig2(b"\x97\x4a\x42\x32\x0d\x0a\x1a\x0a")
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject truncated JBIG2 page count in file header" {
  assert_true(
    @MoonCCITT.decode_jbig2(b"\x97\x4a\x42\x32\x0d\x0a\x1a\x0a\x01\x00\x00")
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject truncated JBIG2 segment header" {
  assert_true(
    @MoonCCITT.decode_jbig2(b"\x00\x00\x00\x00\x30") is Err(CorruptContainer(_)),
  )
}

///|
test "reject invalid JBIG2 referred segment count encoding" {
  // ref_byte = 0xA0 (top 3 bits = 5, invalid per T.88 7.2.4)
  assert_true(
    @MoonCCITT.decode_jbig2(b"\x00\x00\x00\x00\x30\xa0\x01\x00\x00\x00\x00")
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 forward segment reference" {
  // Segment 0 refers to segment 1
  assert_true(
    @MoonCCITT.decode_jbig2(b"\x00\x00\x00\x00\x06\x20\x01\x01\x00\x00\x00\x00")
    is Err(CorruptContainer(_)),
  )
}

///|
test "reject JBIG2 text region referencing missing symbol dictionary" {
  // Page info (seg 0) + text region (seg 2) referring to nonexistent seg 1
  let stream = b"\x00\x00\x00\x00\x30\x00\x01\x00\x00\x00\x13\x00\x00\x00\x08\x00\x00\x00\x08\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x06\x20\x01\x01\x00\x00\x00\x17\x00\x00\x00\x08\x00\x00\x00\x08\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(CorruptContainer(_)))
}

///|
test "reject JBIG2 symbol dictionary referencing missing dictionary" {
  let stream = b"\x00\x00\x00\x02\x00\x20\x01\x01\x00\x00\x00\x0a\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(CorruptContainer(_)))
}

///|
test "reject truncated JBIG2 segment payload" {
  let stream = b"\x00\x00\x00\x00\x30\x00\x01\x00\x00\x00\x13\x00\x00\x00\x08"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(CorruptContainer(_)))
}

///|
test "reject unknown segment length in random-access JBIG2" {
  let stream = b"\x97\x4a\x42\x32\x0d\x0a\x1a\x0a\x00\x00\x00\x00\x01\x00\x00\x00\x00\x26\x00\x01\xff\xff\xff\xff\x00\x00\x00\x01\x33\x00\x00\x00\x00\x00\x00"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(CorruptContainer(_)))
}

///|
test "reject unknown segment length on non-generic segment" {
  let stream = b"\x00\x00\x00\x00\x30\x00\x01\xff\xff\xff\xff\x00\x00"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(CorruptContainer(_)))
}

///|
test "reject oversized JBIG2 page width" {
  let stream = b"\x00\x00\x00\x00\x30\x00\x01\x00\x00\x00\x13\x7f\xff\xff\xff\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(LimitExceeded(_)))
}

///|
test "reject oversized JBIG2 page height" {
  let stream = b"\x00\x00\x00\x00\x30\x00\x01\x00\x00\x00\x13\x00\x00\x00\x08\x00\x10\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(LimitExceeded(_)))
}

///|
test "reject JBIG2 combined globals and data exceeding input byte budget" {
  let limits = { ..@MoonCCITT.Limits::default(), max_input_bytes: 16, }
  assert_true(
    @MoonCCITT.decode_jbig2(
      b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00",
      globals=b"\x00\x00\x00\x00\x00\x00\x00\x00",
      limits~,
    )
    is Err(LimitExceeded(_)),
  )
}

///|
test "reject JBIG2 MQ decoding exceeding code step budget" {
  let stream = b"\x00\x00\x00\x00\x30\x00\x01\x00\x00\x00\x13\x00\x00\x00\x08\x00\x00\x00\x08\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x26\x00\x01\x00\x00\x00\x1c\x00\x00\x00\x08\x00\x00\x00\x08\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x03\xff\xfd\xff\x02\xfe\xfe\xfe\xff\xac"
  let limits = { ..@MoonCCITT.Limits::default(), max_code_steps: 10L, }
  assert_true(@MoonCCITT.decode_jbig2(stream, limits~) is Err(LimitExceeded(_)))
}

///|
test "reject JBIG2 generic region before page information" {
  let stream = b"\x00\x00\x00\x00\x26\x00\x01\x00\x00\x00\x1c\x00\x00\x00\x08\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x03\xff\xfd\xff\x02\xfe\xfe\xfe\xff\xac"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(CorruptContainer(_)))
}

///|
test "reject JBIG2 stream with no page information" {
  let stream = b"\x00\x00\x00\x00\x33\x00\x00\x00\x00\x00\x00"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(CorruptContainer(_)))
}

///|
test "reject incomplete JBIG2 pattern dictionary segment" {
  let stream = b"\x00\x00\x00\x00\x10\x00\x01\x00\x00\x00\x00"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(CorruptContainer(_)))
}

///|
test "reject incomplete JBIG2 halftone region segment" {
  let stream = b"\x00\x00\x00\x00\x16\x00\x01\x00\x00\x00\x00"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(CorruptContainer(_)))
}

///|
test "reject incomplete JBIG2 generic refinement region segment" {
  let stream = b"\x00\x00\x00\x00\x2a\x00\x01\x00\x00\x00\x00"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(CorruptContainer(_)))
}

///|
test "reject incomplete JBIG2 Huffman symbol dictionary" {
  // SDHUFF = 1 (flags = 0x0001)
  let stream = b"\x00\x00\x00\x00\x00\x00\x01\x00\x00\x00\x0a\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(CorruptContainer(_)))
}

///|
test "reject incomplete JBIG2 Huffman text region" {
  let stream = b"\x00\x00\x00\x00\x30\x00\x01\x00\x00\x00\x13\x00\x00\x00\x08\x00\x00\x00\x08\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x06\x00\x01\x00\x00\x00\x17\x00\x00\x00\x08\x00\x00\x00\x08\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x00\x00\x00\x00"
  assert_true(@MoonCCITT.decode_jbig2(stream) is Err(CorruptContainer(_)))
}

///|
test "reject cyclic IFD chain in multi-page TIFF" {
  let image = @MoonCCITT.BitImage::new(8, 1, b"\x81").unwrap()
  let valid = @MoonCCITT.encode_tiff_g4(image).unwrap()
  let cyclic = Bytes::makei(valid.length(), i => {
    if i == 130 {
      b'\x08'
    } else {
      valid[i]
    }
  })
  assert_true(
    @MoonCCITT.decode_tiff_pages(cyclic)
    is Err(CorruptContainer("cyclic TIFF IFD chain")),
  )
}

///|
test "reject multi-page TIFF exceeding cumulative pixel budget" {
  let p = @MoonCCITT.BitImage::new(8, 2, b"\xff\x00").unwrap()
  let multi = @MoonCCITT.encode_tiff_pages([p, p]).unwrap()
  let limits = { ..@MoonCCITT.Limits::default(), max_pixels: 24L, }
  assert_true(
    @MoonCCITT.decode_tiff_pages(multi, limits~) is Err(LimitExceeded(_)),
  )
}
