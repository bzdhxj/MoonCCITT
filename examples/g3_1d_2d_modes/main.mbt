///|
fn main {
  let image = @fax.BitImage::new(
    128,
    32,
    Bytes::makei(16 * 32, pos => if pos % 16 < 8 { b'\xff' } else { b'\x00' }),
  ).unwrap()
  let modes : Array[(String, @fax.FaxEncoding)] = [
    ("G3 1D", G3_1D),
    ("G3 2D (K=4)", G3_2D(4)),
    ("G4", G4),
  ]
  for mode in modes {
    let (name, encoding) = mode
    let params = @fax.FaxParams::new(
      image.width,
      image.height,
      encoding~,
      end_of_line=!(encoding is G4),
    )
    let coded = @fax.encode_ccitt(image, params).unwrap()
    guard @fax.decode_ccitt(coded, params).unwrap() == image else {
      abort("round-trip pixel mismatch for \{name}")
    }
    println("\{name}: \{coded.length()} bytes")
  }
}
