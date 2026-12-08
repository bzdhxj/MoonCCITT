///|
fn check_roundtrip(
  width : Int32,
  encoding : @MoonCCITT.FaxEncoding,
) -> Unit raise {
  let height = 7
  let stride = (width + 7) / 8
  let pixels = Bytes::makei(height * stride, index => {
    let row = index / stride
    let x0 = index % stride * 8
    let mut byte = 0
    for bit in 0..<8 {
      let x = x0 + bit
      let black = match row {
        0 => false
        1 => true
        2 => x % 2 == 0
        3 => x % 2 != 0
        4 => x % 11 <= 2
        5 => (x * x + 7 * x) % 19 < 6
        _ => x == 0 || x == width - 1
      }
      if x < width && black {
        byte = byte | (128 >> bit)
      }
    }
    byte.to_byte()
  })
  let image = @MoonCCITT.BitImage::new(width, height, pixels).unwrap()
  for flags in 0..<8 {
    let (lsb, invert, align) = (
      (flags & 1) != 0,
      (flags & 2) != 0,
      (flags & 4) != 0,
    )
    let params = @MoonCCITT.FaxParams::new(
      width,
      if align {
        0
      } else {
        height
      },
      encoding~,
      lsb_first=lsb,
      black_is_1=!invert,
      encoded_byte_align=align,
      end_of_line=invert && !(encoding is G4),
      end_of_block=align,
    )
    let encoded = @MoonCCITT.encode_ccitt(image, params).unwrap()
    assert_eq(@MoonCCITT.encode_ccitt(image, params).unwrap(), encoded)
    assert_eq(@MoonCCITT.decode_ccitt(encoded, params).unwrap(), image)
  }
}

///|
test "MH round-trip at width 1 across bit order, polarity and framing" {
  check_roundtrip(1, G3_1D)
}

///|
test "MH round-trip at width 2 across bit order, polarity and framing" {
  check_roundtrip(2, G3_1D)
}

///|
test "MH round-trip at width 7 across bit order, polarity and framing" {
  check_roundtrip(7, G3_1D)
}

///|
test "MH round-trip at width 8 across bit order, polarity and framing" {
  check_roundtrip(8, G3_1D)
}

///|
test "MH round-trip at width 9 across bit order, polarity and framing" {
  check_roundtrip(9, G3_1D)
}

///|
test "MH round-trip at width 15 across bit order, polarity and framing" {
  check_roundtrip(15, G3_1D)
}

///|
test "MH round-trip at width 31 across bit order, polarity and framing" {
  check_roundtrip(31, G3_1D)
}

///|
test "MH round-trip at width 63 across bit order, polarity and framing" {
  check_roundtrip(63, G3_1D)
}

///|
test "MH round-trip at width 64 across bit order, polarity and framing" {
  check_roundtrip(64, G3_1D)
}

///|
test "MH round-trip at width 65 across bit order, polarity and framing" {
  check_roundtrip(65, G3_1D)
}

///|
test "MH round-trip at width 257 across bit order, polarity and framing" {
  check_roundtrip(257, G3_1D)
}

///|
test "MR round-trip at width 1 across bit order, polarity and framing" {
  check_roundtrip(1, G3_2D(4))
}

///|
test "MR round-trip at width 2 across bit order, polarity and framing" {
  check_roundtrip(2, G3_2D(4))
}

///|
test "MR round-trip at width 7 across bit order, polarity and framing" {
  check_roundtrip(7, G3_2D(4))
}

///|
test "MR round-trip at width 8 across bit order, polarity and framing" {
  check_roundtrip(8, G3_2D(4))
}

///|
test "MR round-trip at width 9 across bit order, polarity and framing" {
  check_roundtrip(9, G3_2D(4))
}

///|
test "MR round-trip at width 15 across bit order, polarity and framing" {
  check_roundtrip(15, G3_2D(4))
}

///|
test "MR round-trip at width 31 across bit order, polarity and framing" {
  check_roundtrip(31, G3_2D(4))
}

///|
test "MR round-trip at width 63 across bit order, polarity and framing" {
  check_roundtrip(63, G3_2D(4))
}

///|
test "MR round-trip at width 64 across bit order, polarity and framing" {
  check_roundtrip(64, G3_2D(4))
}

///|
test "MR round-trip at width 65 across bit order, polarity and framing" {
  check_roundtrip(65, G3_2D(4))
}

///|
test "MR round-trip at width 257 across bit order, polarity and framing" {
  check_roundtrip(257, G3_2D(4))
}

///|
test "MMR round-trip at width 1 across bit order, polarity and framing" {
  check_roundtrip(1, G4)
}

///|
test "MMR round-trip at width 2 across bit order, polarity and framing" {
  check_roundtrip(2, G4)
}

///|
test "MMR round-trip at width 7 across bit order, polarity and framing" {
  check_roundtrip(7, G4)
}

///|
test "MMR round-trip at width 8 across bit order, polarity and framing" {
  check_roundtrip(8, G4)
}

///|
test "MMR round-trip at width 9 across bit order, polarity and framing" {
  check_roundtrip(9, G4)
}

///|
test "MMR round-trip at width 15 across bit order, polarity and framing" {
  check_roundtrip(15, G4)
}

///|
test "MMR round-trip at width 31 across bit order, polarity and framing" {
  check_roundtrip(31, G4)
}

///|
test "MMR round-trip at width 63 across bit order, polarity and framing" {
  check_roundtrip(63, G4)
}

///|
test "MMR round-trip at width 64 across bit order, polarity and framing" {
  check_roundtrip(64, G4)
}

///|
test "MMR round-trip at width 65 across bit order, polarity and framing" {
  check_roundtrip(65, G4)
}

///|
test "MMR round-trip at width 257 across bit order, polarity and framing" {
  check_roundtrip(257, G4)
}
