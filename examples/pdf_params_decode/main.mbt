///|
fn main {
  // DecodeParms: /K -1 /Columns 8 /BlackIs1 true /EncodedByteAlign true
  // The fixture contains H(W2,B2) V0, zero fill to a byte, and the EOFB.
  let params = @fax.FaxParams::new(
    8,
    0,
    encoding=G4,
    black_is_1=true,
    encoded_byte_align=true,
  )
  let image = @fax.decode_ccitt(b"\x2f\xc0\x00\x10\x01", params).unwrap()
  guard image.height == 1 && image.data == b"\x30" else {
    abort("PDF fax stream pixel mismatch")
  }
  println("PDF DecodeParms example: eight pixels match")
}
