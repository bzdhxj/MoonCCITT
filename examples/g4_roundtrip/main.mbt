///|
fn main {
  let image = @fax.BitImage::new(9, 2, b"\x55\x80\xaa\x00").unwrap()
  let params = @fax.FaxParams::new(image.width, image.height)
  let coded = @fax.encode_ccitt(image, params).unwrap()
  let restored = @fax.decode_ccitt(coded, params).unwrap()
  guard restored == image else { abort("G4 round-trip pixel mismatch") }
  println("G4 round trip: all 18 pixels match")
}
