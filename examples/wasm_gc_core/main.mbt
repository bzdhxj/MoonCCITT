///|
fn main {
  // Exercises CCITT G4, multi-page TIFF, PDF DecodeParms, and JBIG2 MMR on wasm-gc.
  let img = @fax.BitImage::new(13, 3, b"\xaa\x80\x55\x00\xff\xf8").unwrap()
  let tiff = @fax.encode_tiff_pages([img, img]).unwrap()
  let pages = @fax.decode_tiff_pages(tiff).unwrap()
  guard pages.length() == 2 && pages[0].image == img && pages[1].image == img else {
    abort("wasm-gc multi-page TIFF mismatch")
  }
  let pdf_img = @fax.decode_pdf_ccitt(
    b"\x2f\xc0\x00\x10\x01",
    params=@fax.PdfCcittParams::new(
      k=-1,
      columns=8,
      black_is_1=true,
      encoded_byte_align=true,
    ),
  ).unwrap()
  guard pdf_img.width == 8 && pdf_img.height == 1 && pdf_img.data == b"\x30" else {
    abort("wasm-gc PDF CCITT mismatch")
  }
  let jb2 = b"\x97\x4a\x42\x32\x0d\x0a\x1a\x0a\x01\x00\x00\x00\x01\x00\x00\x00\x00\x30\x00\x01\x00\x00\x00\x13\x00\x00\x00\x0d\x00\x00\x00\x07\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x26\x00\x01\x00\x00\x00\x26\x00\x00\x00\x0d\x00\x00\x00\x07\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x26\xa0\x93\xd3\x44\x74\x82\x5d\x95\x8b\xd9\x50\xbd\x82\x4b\x88\x8c\x00\x40\x04\x00\x00\x00\x02\x31\x00\x01\x00\x00\x00\x00\x00\x00\x00\x0d\x33\x00\x00\x00\x00\x00\x00"
  let jb2_img = @fax.decode_jbig2(jb2).unwrap()
  guard jb2_img.width == 13 && jb2_img.height == 7 else {
    abort("wasm-gc JBIG2 MMR mismatch")
  }
  println(
    "wasm-gc core example: CCITT, multi-page TIFF, PDF DecodeParms and JBIG2 all passed",
  )
}
