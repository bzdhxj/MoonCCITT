///|
test "TIFF visitor can stop before a damaged second IFD" {
  let page = @MoonCCITT.BitImage::new(8, 1, b"\x00").unwrap()
  let archive = @MoonCCITT.encode_tiff_pages(
    [page, page],
    options=@MoonCCITT.TiffOptions::new(compression=Rle),
  ).unwrap()
  // RLE has ten tags and an odd-length strip. The 4-byte link follows the last tag.
  let second = archive[130].to_int() | (archive[131].to_int() << 8)
  assert_eq(second % 2, 0)
  let truncated = archive[:second].to_owned()
  let seen = []
  let result = @MoonCCITT.visit_tiff_pages(truncated, fn(p) {
    seen.push(p.image)
    false
  })
  assert_true(result is Ok(1))
  assert_eq(seen, [page])
  assert_true(
    @MoonCCITT.decode_tiff_pages(truncated) is Err(CorruptContainer(_)),
  )
}

///|
test "TIFF iterator emits aligned directories and shares the bit budget" {
  let page = @MoonCCITT.BitImage::new(8, 1, b"\x00").unwrap()
  let pages = [page, page]
  let encoded = @MoonCCITT.encode_tiff_iter(pages.iter()).unwrap()
  assert_eq(encoded, @MoonCCITT.encode_tiff_pages(pages).unwrap())
  let limits = { ..@MoonCCITT.Limits::default(), max_code_steps: 1L, }
  assert_true(
    @MoonCCITT.decode_tiff_pages(encoded, limits~) is Err(LimitExceeded(_)),
  )
  let limits = { ..limits, max_code_steps: 25L, }
  assert_true(
    @MoonCCITT.encode_tiff_pages(pages, limits~) is Err(LimitExceeded(_)),
  )
}

///|
test "multi-page TIFF encoding enforces aggregate input and pixel budgets" {
  let page = @MoonCCITT.BitImage::new(8, 1, b"\x00").unwrap()
  for
    limits in [
      { ..@MoonCCITT.Limits::default(), max_pixels: 15L, },
      { ..@MoonCCITT.Limits::default(), max_input_bytes: 1, },
    ] {
    assert_true(
      @MoonCCITT.encode_tiff_pages([page, page], limits~)
      is Err(LimitExceeded(_)),
    )
  }
}

///|
test "multi-page TIFF round-trips mixed dimensions with G4" {
  let p1 = @MoonCCITT.BitImage::new(16, 2, b"\xff\x00\x00\xff").unwrap()
  let p2 = @MoonCCITT.BitImage::new(13, 3, b"\xaa\x80\x55\x00\xff\xf8").unwrap()
  let p3 = @MoonCCITT.BitImage::new(1, 4, b"\x80\x00\x80\x80").unwrap()
  let encoded = @MoonCCITT.encode_tiff_pages([p1, p2, p3]).unwrap()
  let decoded = @MoonCCITT.decode_tiff_pages(encoded).unwrap()
  assert_eq(decoded.length(), 3)
  assert_eq(decoded[0].image, p1)
  assert_eq(decoded[1].image, p2)
  assert_eq(decoded[2].image, p3)
  assert_eq(decoded[0].compression, 4)
}

///|
test "multi-page TIFF round-trips all four CCITT compressions" {
  let p1 = @MoonCCITT.BitImage::new(9, 2, b"\x55\x80\xaa\x00").unwrap()
  let p2 = @MoonCCITT.BitImage::new(11, 2, b"\xf0\x20\x0f\xc0").unwrap()
  for comp in [@MoonCCITT.TiffCompression::Rle, Group3, Group3_2D(2), Group4] {
    let options = @MoonCCITT.TiffOptions::new(
      compression=comp,
      lsb_first=true,
      black_is_1=false,
      g3_fill_bits=true,
    )
    let encoded = @MoonCCITT.encode_tiff_pages([p1, p2], options~).unwrap()
    let decoded = @MoonCCITT.decode_tiff_pages(encoded).unwrap()
    assert_eq(decoded.length(), 2)
    assert_eq(decoded[0].image, p1)
    assert_eq(decoded[1].image, p2)
    assert_true(decoded[0].lsb_first)
    assert_false(decoded[1].black_is_1)
  }
}

///|
test "single-page TIFF decodes cleanly through decode_tiff_pages" {
  let img = @MoonCCITT.BitImage::new(8, 2, b"\x3c\xc3").unwrap()
  let single = @MoonCCITT.encode_tiff_g4(img).unwrap()
  let pages = @MoonCCITT.decode_tiff_pages(single).unwrap()
  assert_eq(pages.length(), 1)
  assert_eq(pages[0].image, img)
}

///|
test "decode_tiff_bilevel still rejects multi-page TIFF" {
  let img = @MoonCCITT.BitImage::new(8, 1, b"\x81").unwrap()
  let multi = @MoonCCITT.encode_tiff_pages([img, img]).unwrap()
  assert_true(@MoonCCITT.decode_tiff_bilevel(multi) is Err(Unsupported(_)))
}

///|
test "encode_tiff_pages rejects empty image array" {
  assert_true(@MoonCCITT.encode_tiff_pages([]) is Err(InvalidParam(_)))
}

///|
test "PdfCcittParams defaults match ISO 32000-1 Table 11" {
  let p = @MoonCCITT.PdfCcittParams::new()
  assert_eq(p.k, 0)
  assert_eq(p.columns, 1728)
  assert_eq(p.rows, 0)
  assert_false(p.end_of_line)
  assert_false(p.encoded_byte_align)
  assert_true(p.end_of_block)
  assert_false(p.black_is_1)
  assert_eq(p.damaged_rows_before_error, 0)
  let fax = p.to_fax_params()
  assert_eq(fax.encoding, @MoonCCITT.FaxEncoding::G3_1D)
  assert_false(fax.lsb_first)
}

///|
test "PdfCcittParams maps negative K to G4 and positive K to G3_2D" {
  let g4 = @MoonCCITT.PdfCcittParams::new(k=-1, columns=16).to_fax_params()
  assert_eq(g4.encoding, @MoonCCITT.FaxEncoding::G4)
  let mr = @MoonCCITT.PdfCcittParams::new(k=4, columns=16).to_fax_params()
  assert_eq(mr.encoding, @MoonCCITT.FaxEncoding::G3_2D(4))
}

///|
test "decode_pdf_ccitt decodes G4 with BlackIs1 true and byte alignment" {
  let params = @MoonCCITT.PdfCcittParams::new(
    k=-1,
    columns=8,
    black_is_1=true,
    encoded_byte_align=true,
  )
  let img = @MoonCCITT.decode_pdf_ccitt(b"\x2f\xc0\x00\x10\x01", params~).unwrap()
  assert_eq(img.width, 8)
  assert_eq(img.height, 1)
  assert_eq(img.data, b"\x30")
}

///|
test "decode_pdf_ccitt honors default BlackIs1 false polarity inversion" {
  let src = @MoonCCITT.BitImage::new(8, 2, b"\x3c\xc3").unwrap()
  let fax = @MoonCCITT.FaxParams::new(
    8,
    2,
    encoding=G4,
    black_is_1=false,
    end_of_block=true,
  )
  let raw = @MoonCCITT.encode_ccitt(src, fax).unwrap()
  let pdf_params = @MoonCCITT.PdfCcittParams::new(
    k=-1,
    columns=8,
    rows=0,
    black_is_1=false,
    end_of_block=true,
  )
  let decoded = @MoonCCITT.decode_pdf_ccitt(raw, params=pdf_params).unwrap()
  assert_eq(decoded, src)
}

///|
test "decode_pdf_ccitt round-trips G3 1D and G3 2D streams" {
  let src = @MoonCCITT.BitImage::new(15, 3, b"\xf0\x1e\x0f\xe0\xaa\x54").unwrap()
  for k in [0, 2] {
    let pdf_params = @MoonCCITT.PdfCcittParams::new(
      k~,
      columns=15,
      rows=3,
      end_of_line=true,
      end_of_block=true,
      black_is_1=true,
    )
    let raw = @MoonCCITT.encode_ccitt(src, pdf_params.to_fax_params()).unwrap()
    let decoded = @MoonCCITT.decode_pdf_ccitt(raw, params=pdf_params).unwrap()
    assert_eq(decoded, src)
  }
}

///|
test "decode_pdf_ccitt rejects nonzero DamagedRowsBeforeError" {
  let params = @MoonCCITT.PdfCcittParams::new(
    k=-1,
    columns=8,
    rows=1,
    damaged_rows_before_error=2,
  )
  assert_true(
    @MoonCCITT.decode_pdf_ccitt(b"\x80", params~) is Err(Unsupported(_)),
  )
}

///|
test "decode_pdf_jbig2 decodes embedded stream with JBIG2Globals" {
  let globals = b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x26\x00\x00\x03\xff\xfd\xff\x02\xfe\xfe\xfe\x00\x00\x00\x04\x00\x00\x00\x04\x52\xa8\xcb\x16\xa2\x2e\x26\x56\x32\x18\x11\x1e\x9d\xb3\xd3\x9c\x0b\xff\xff\xac"
  let page = b"\x00\x00\x00\x01\x30\x00\x01\x00\x00\x00\x13\x00\x00\x00\x28\x00\x00\x00\x14\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x06\x20\x00\x01\x00\x00\x00\x21\x00\x00\x00\x28\x00\x00\x00\x14\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x10\x00\x00\x00\x06\xa2\x8e\x77\xb3\x02\xea\xcc\xff\xff\xac\x00\x00\x00\x03\x31\x00\x01\x00\x00\x00\x00"
  let img = @MoonCCITT.decode_pdf_jbig2(
    page,
    params=@MoonCCITT.PdfJbig2Params::new(globals~),
  ).unwrap()
  assert_eq(img.width, 40)
  assert_eq(img.height, 20)
  assert_eq(img.data.length(), 100)
}
