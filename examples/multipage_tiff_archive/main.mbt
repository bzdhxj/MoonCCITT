///|
fn main {
  let page1 = @fax.BitImage::new(16, 4, b"\xff\x00\x00\xff\xaa\x55\x55\xaa").unwrap()
  let page2 = @fax.BitImage::new(13, 3, b"\x80\x08\x40\x10\xff\xf8").unwrap()
  let page3 = @fax.BitImage::new(8, 2, b"\x0f\xf0").unwrap()
  let input_pages = [page1, page2, page3]
  let archive = @fax.encode_tiff_pages(
    input_pages,
    options=@fax.TiffOptions::new(compression=Group4),
  ).unwrap()
  // Single-page API must reject multi-page TIFF explicitly.
  guard @fax.decode_tiff_bilevel(archive) is Err(Unsupported(_)) else {
    abort("decode_tiff_bilevel should reject multi-page TIFF")
  }
  let decoded = @fax.decode_tiff_pages(archive).unwrap()
  guard decoded.length() == 3 else { abort("expected 3 decoded TIFF pages") }
  for i in 0..<3 {
    guard decoded[i].image == input_pages[i] else {
      abort("multi-page TIFF pixel mismatch on page \{i}")
    }
  }
  println(
    "Multi-page TIFF archive example: 3 pages archived (\{archive.length()} bytes) and verified",
  )
}
