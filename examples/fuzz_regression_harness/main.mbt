///|
fn main {
  // 1. CCITT oversized /Columns guard
  let huge_ccitt = @fax.decode_ccitt(
    b"\x00",
    @fax.FaxParams::new(2147483647, 1),
  )
  guard huge_ccitt is Err(LimitExceeded(_)) else {
    abort("expected LimitExceeded for oversized CCITT width")
  }
  // 2. Multi-page TIFF cyclic IFD chain guard
  let cyclic_tiff = b"II\x2a\x00\x08\x00\x00\x00\x00\x00\x08\x00\x00\x00"
  guard @fax.decode_tiff_pages(cyclic_tiff) is Err(CorruptContainer(_)) else {
    abort("expected CorruptContainer for cyclic TIFF IFD")
  }
  // 3. JBIG2 oversized page canvas guard
  let huge_jbig2 = b"\x00\x00\x00\x00\x30\x00\x01\x00\x00\x00\x13\x7f\xff\xff\xff\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  guard @fax.decode_jbig2(huge_jbig2) is Err(LimitExceeded(_)) else {
    abort("expected LimitExceeded for oversized JBIG2 page")
  }
  // 4. JBIG2 incomplete halftone segment (type 22) guard
  let halftone_jbig2 = b"\x00\x00\x00\x00\x16\x00\x01\x00\x00\x00\x00"
  guard @fax.decode_jbig2(halftone_jbig2) is Err(CorruptContainer(_)) else {
    abort("expected CorruptContainer for JBIG2 halftone segment")
  }
  // 5. JBIG2 incomplete refinement segment (type 42) guard
  let refine_jbig2 = b"\x00\x00\x00\x00\x2a\x00\x01\x00\x00\x00\x00"
  guard @fax.decode_jbig2(refine_jbig2) is Err(CorruptContainer(_)) else {
    abort("expected CorruptContainer for JBIG2 refinement segment")
  }
  // 6. JBIG2 invalid forward segment reference guard
  let bad_ref_jbig2 = b"\x00\x00\x00\x00\x06\x20\x01\x01\x00\x00\x00\x00"
  guard @fax.decode_jbig2(bad_ref_jbig2) is Err(CorruptContainer(_)) else {
    abort("expected CorruptContainer for invalid JBIG2 segment reference")
  }
  println("Fuzz regression harness example: 6 adversarial guards passed")
}
