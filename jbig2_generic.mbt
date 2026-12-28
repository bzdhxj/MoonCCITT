///|
fn jbig2_template_pixel(
  x : Int32,
  y : Int32,
) -> (Int32, Int32) raise CodecError {
  if y > 0 || (y == 0 && x >= 0) {
    raise CorruptContainer("JBIG2 template references an undecoded pixel")
  }
  (x, y)
}

///|
fn jbig2_region_operator(flags : Byte) -> Int32 raise CodecError {
  if (flags.to_int() & 0xF8) != 0 {
    raise Unsupported("JBIG2 region flags")
  }
  if flags.to_int() > 4 {
    raise CorruptContainer("invalid JBIG2 combination operator")
  }
  flags.to_int()
}

///|
fn jbig2_gb_context_size(template : Int32) -> Int32 raise CodecError {
  match template {
    0 => 65536
    1 => 8192
    2 => 1024
    3 => 1024
    _ =>
      raise CorruptContainer(
        "invalid JBIG2 generic region template \{template}",
      )
  }
}

///|
fn jbig2_sltp_context(template : Int32) -> Int32 {
  match template {
    0 => 0x9B25
    1 => 0x0795
    2 => 0x00E5
    _ => 0x0195
  }
}

///|
/// Decode an arithmetic-coded JBIG2 generic region using an existing MQ decoder
/// and context array (shared across symbols in a symbol dictionary).
fn decode_generic_region_mq_with(
  mq : MqDecoder,
  contexts : FixedArray[Int32],
  width : Int32,
  height : Int32,
  template : Int32,
  tpgdon : Bool,
  at : Array[(Int32, Int32)],
  skip? : Jbig2Bitmap,
  limits : Limits,
) -> Jbig2Bitmap raise CodecError {
  let bitmap = Jbig2Bitmap::new(width, height, 0, limits)
  let sltp_ctx = jbig2_sltp_context(template)
  let mut ltp = 0
  let (at0x, at0y) = if at.length() > 0 { at[0] } else { (3, -1) }
  let (at1x, at1y) = if at.length() > 1 { at[1] } else { (-3, -1) }
  let (at2x, at2y) = if at.length() > 2 { at[2] } else { (2, -2) }
  let (at3x, at3y) = if at.length() > 3 { at[3] } else { (-2, -2) }
  for y in 0..<height {
    if tpgdon {
      let sltp = mq.decode_bit(contexts, sltp_ctx)
      ltp = ltp ^ sltp
      if ltp != 0 {
        if y > 0 {
          bitmap.copy_row(y - 1, y)
        }
        continue
      }
    }
    for x in 0..<width {
      if skip is Some(mask) && mask.get_pixel(x, y) != 0 {
        continue
      }
      let cx = match template {
        0 =>
          (bitmap.get_pixel(x + at3x, y + at3y) << 15) |
          (bitmap.get_pixel(x - 1, y - 2) << 14) |
          (bitmap.get_pixel(x, y - 2) << 13) |
          (bitmap.get_pixel(x + 1, y - 2) << 12) |
          (bitmap.get_pixel(x + at2x, y + at2y) << 11) |
          (bitmap.get_pixel(x + at1x, y + at1y) << 10) |
          (bitmap.get_pixel(x - 2, y - 1) << 9) |
          (bitmap.get_pixel(x - 1, y - 1) << 8) |
          (bitmap.get_pixel(x, y - 1) << 7) |
          (bitmap.get_pixel(x + 1, y - 1) << 6) |
          (bitmap.get_pixel(x + 2, y - 1) << 5) |
          (bitmap.get_pixel(x + at0x, y + at0y) << 4) |
          (bitmap.get_pixel(x - 4, y) << 3) |
          (bitmap.get_pixel(x - 3, y) << 2) |
          (bitmap.get_pixel(x - 2, y) << 1) |
          bitmap.get_pixel(x - 1, y)
        1 =>
          (bitmap.get_pixel(x - 1, y - 2) << 12) |
          (bitmap.get_pixel(x, y - 2) << 11) |
          (bitmap.get_pixel(x + 1, y - 2) << 10) |
          (bitmap.get_pixel(x + 2, y - 2) << 9) |
          (bitmap.get_pixel(x - 2, y - 1) << 8) |
          (bitmap.get_pixel(x - 1, y - 1) << 7) |
          (bitmap.get_pixel(x, y - 1) << 6) |
          (bitmap.get_pixel(x + 1, y - 1) << 5) |
          (bitmap.get_pixel(x + 2, y - 1) << 4) |
          (bitmap.get_pixel(x + at0x, y + at0y) << 3) |
          (bitmap.get_pixel(x - 3, y) << 2) |
          (bitmap.get_pixel(x - 2, y) << 1) |
          bitmap.get_pixel(x - 1, y)
        2 =>
          (bitmap.get_pixel(x - 1, y - 2) << 9) |
          (bitmap.get_pixel(x, y - 2) << 8) |
          (bitmap.get_pixel(x + 1, y - 2) << 7) |
          (bitmap.get_pixel(x - 2, y - 1) << 6) |
          (bitmap.get_pixel(x - 1, y - 1) << 5) |
          (bitmap.get_pixel(x, y - 1) << 4) |
          (bitmap.get_pixel(x + 1, y - 1) << 3) |
          (bitmap.get_pixel(x + at0x, y + at0y) << 2) |
          (bitmap.get_pixel(x - 2, y) << 1) |
          bitmap.get_pixel(x - 1, y)
        _ =>
          (bitmap.get_pixel(x - 3, y - 1) << 9) |
          (bitmap.get_pixel(x - 2, y - 1) << 8) |
          (bitmap.get_pixel(x - 1, y - 1) << 7) |
          (bitmap.get_pixel(x, y - 1) << 6) |
          (bitmap.get_pixel(x + 1, y - 1) << 5) |
          (bitmap.get_pixel(x + at0x, y + at0y) << 4) |
          (bitmap.get_pixel(x - 4, y) << 3) |
          (bitmap.get_pixel(x - 3, y) << 2) |
          (bitmap.get_pixel(x - 2, y) << 1) |
          bitmap.get_pixel(x - 1, y)
      }
      let pixel = mq.decode_bit(contexts, cx)
      if pixel != 0 {
        bitmap.set_pixel(x, y, 1)
      }
    }
  }
  bitmap
}

///|
/// Decode a JBIG2 Generic Region segment payload (types 36, 38, 39).
fn decode_jbig2_generic_region(
  seg : Bytes,
  budget : Jbig2Budget,
  limits : Limits,
) -> (Jbig2Bitmap, Int32, Int32, Int32) raise CodecError {
  let (w, h, x, y, comb_op) = jbig2_region_header(seg, limits)
  let flags = seg[17].to_int()
  let mmr = (flags & 1) != 0
  let template = (flags >> 1) & 3
  let tpgdon = (flags & 8) != 0
  let ext_template = (flags & 16) != 0
  if ext_template || (flags & 0xE0) != 0 {
    raise Unsupported("JBIG2 extended generic template")
  }
  if mmr {
    let (bitmap, _) = jbig2_mmr(seg[18:].to_owned(), w, h, budget, limits)
    return (bitmap, x, y, comb_op)
  }
  let at_count = if template == 0 { 4 } else { 1 }
  let header_len = 18 + at_count * 2
  if seg.length() < header_len {
    raise CorruptContainer("truncated JBIG2 generic region AT pixels")
  }
  let at : Array[(Int32, Int32)] = []
  for i in 0..<at_count {
    let ax = jbig2_i8(seg[18 + i * 2])
    let ay = jbig2_i8(seg[18 + i * 2 + 1])
    at.push(jbig2_template_pixel(ax, ay))
  }
  let mq = MqDecoder::new(seg, header_len, budget)
  let contexts = FixedArray::make(jbig2_gb_context_size(template), 0)
  let bitmap = decode_generic_region_mq_with(
    mq, contexts, w, h, template, tpgdon, at, limits,
  )
  (bitmap, x, y, comb_op)
}
