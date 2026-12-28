///|
fn decode_patterns(
  seg : Bytes,
  budget : Jbig2Budget,
  limits : Limits,
) -> Array[Jbig2Bitmap] raise CodecError {
  if seg.length() < 7 {
    raise CorruptContainer("truncated JBIG2 patterns")
  }
  let flags = seg[0].to_int()
  let mmr = (flags & 1) != 0
  let template = (flags >> 1) & 3
  let w = seg[1].to_int()
  let h = seg[2].to_int()
  let count = jbig2_u32_be(seg, 3) + 1L
  if flags > 7 || (mmr && template != 0) || w == 0 || h == 0 {
    raise CorruptContainer("invalid JBIG2 pattern header")
  }
  if count > 65536L ||
    count > budget.exports ||
    count * w.to_int64() > limits.max_width.to_int64() {
    raise LimitExceeded("JBIG2 pattern count or width")
  }
  budget.exports -= count
  let width = count.to_int() * w
  budget.reserve_bitmap(w, h * count.to_int())
  budget.charge_pixels(width.to_int64() * h.to_int64())
  let collective = if mmr {
    jbig2_mmr(seg[7:].to_owned(), width, h, budget, limits).0
  } else {
    let mq = MqDecoder::new(seg, 7, budget)
    decode_generic_region_mq_with(
      mq,
      FixedArray::make(jbig2_gb_context_size(template), 0),
      width,
      h,
      template,
      false,
      [(-w, 0)],
      limits,
    )
  }
  let patterns = []
  for i in 0..<count.to_int() {
    patterns.push(collective.crop(i * w, 0, w, h, limits))
  }
  patterns
}

///|
fn decode_halftone(
  seg : Bytes,
  patterns : Array[Jbig2Bitmap],
  budget : Jbig2Budget,
  limits : Limits,
) -> (Jbig2Bitmap, Int32, Int32, Int32) raise CodecError {
  let (w, h, x, y, op) = jbig2_region_header(seg, limits)
  if seg.length() < 38 {
    raise CorruptContainer("truncated JBIG2 grid")
  }
  let flags = seg[17].to_int()
  let mmr = (flags & 1) != 0
  let template = (flags >> 1) & 3
  let skip = (flags & 8) != 0
  let combine = (flags >> 4) & 7
  let cols = jbig2_u32_be(seg, 18)
  let rows = jbig2_u32_be(seg, 22)
  let gx = jbig2_u32_be(seg, 26).to_int().to_int64()
  let gy = jbig2_u32_be(seg, 30).to_int().to_int64()
  let rx = jbig2_u16_be(seg, 34).to_int64()
  let ry = jbig2_u16_be(seg, 36).to_int64()
  if combine > 4 ||
    (mmr && (skip || template != 0)) ||
    cols == 0L ||
    rows == 0L ||
    (rx == 0L && ry == 0L) {
    raise CorruptContainer("invalid JBIG2 halftone grid or flags")
  }
  if cols > limits.max_width.to_int64() || rows > limits.max_height.to_int64() {
    raise LimitExceeded("JBIG2 grid dimensions")
  }
  let gw = cols.to_int()
  let gh = rows.to_int()
  let stride = checked_stride(gw, gh, limits)
  let depth = jbig2_ceil_log2(patterns.length())
  if stride.to_int64() * rows * depth.to_int64() >
    limits.max_output_bytes.to_int64() {
    raise LimitExceeded("JBIG2 gray planes")
  }
  budget.charge_pixels(cols * rows * (depth + 1).to_int64())
  let region = Jbig2Bitmap::new(w, h, flags >> 7, limits)
  let pw = patterns[0].width.to_int64()
  let ph = patterns[0].height.to_int64()
  fn project(col : Int32, row : Int32) -> (Int64, Int64) {
    (
      (gx + row.to_int64() * ry + col.to_int64() * rx) >> 8,
      (gy + row.to_int64() * rx - col.to_int64() * ry) >> 8,
    )
  }
  let mask = if skip {
    let mask = Jbig2Bitmap::new(gw, gh, 0, limits)
    for row in 0..<gh {
      for col in 0..<gw {
        let (px, py) = project(col, row)
        if px <= -pw || py <= -ph || px >= w.to_int64() || py >= h.to_int64() {
          mask.set_pixel(col, row, 1)
        }
      }
    }
    Some(mask)
  } else {
    None
  }
  let planes : Array[Jbig2Bitmap] = []
  if mmr {
    let mut pos = 38
    for _ in 0..<depth {
      let (plane, bytes) = jbig2_mmr(
        seg[pos:].to_owned(),
        gw,
        gh,
        budget,
        limits,
        eofb=true,
      )
      planes.push(plane)
      pos += bytes
    }
  } else if depth > 0 {
    let mq = MqDecoder::new(seg, 38, budget)
    let contexts = FixedArray::make(jbig2_gb_context_size(template), 0)
    let at = if template < 2 { 3 } else { 2 }
    for _ in 0..<depth {
      planes.push(
        decode_generic_region_mq_with(
          mq,
          contexts,
          gw,
          gh,
          template,
          false,
          [(at, -1)],
          skip?=mask,
          limits,
        ),
      )
    }
  }
  for row in 0..<gh {
    for col in 0..<gw {
      let mut index = 0
      for plane in planes {
        let bit = (index & 1) ^ plane.get_pixel(col, row)
        index = (index << 1) | bit
      }
      if index >= patterns.length() {
        raise CorruptContainer("JBIG2 pattern index")
      }
      let (px, py) = project(col, row)
      if px > -pw && py > -ph && px < w.to_int64() && py < h.to_int64() {
        region.compose(
          patterns[index],
          px.to_int(),
          py.to_int(),
          combine,
          budget,
        )
      }
    }
  }
  (region, x, y, op)
}
