///|
priv struct RefinementTemplate {
  compact : Bool
  ax : Int32
  ay : Int32
  bx : Int32
  by : Int32
}

///|
fn refinement_template(
  data : Bytes,
  pos : Int32,
  compact : Bool,
) -> RefinementTemplate raise CodecError {
  if compact {
    return { compact, ax: -1, ay: -1, bx: -1, by: -1, }
  }
  if pos > data.length() - 4 {
    raise CorruptContainer("truncated JBIG2 refinement AT")
  }
  let (ax, ay) = jbig2_template_pixel(
    jbig2_i8(data[pos]),
    jbig2_i8(data[pos + 1]),
  )
  { compact, ax, ay, bx: jbig2_i8(data[pos + 2]), by: jbig2_i8(data[pos + 3]), }
}

///|
fn Jbig2Bitmap::predict(self : Jbig2Bitmap, x : Int32, y : Int32) -> Int32? {
  let center = self.get_pixel(x, y)
  for row in (y - 1)..<(y + 2) {
    for col in (x - 1)..<(x + 2) {
      if self.get_pixel(col, row) != center {
        return None
      }
    }
  }
  Some(center)
}

///|
// T.88 figures 12–15. The four already decoded pixels occupy the low
// nibble. The reference center alone is set for the reused SLTP context.
fn refine_bitmap(
  mq : MqDecoder,
  contexts : FixedArray[Int32],
  t : RefinementTemplate,
  typical : Bool,
  reference : Jbig2Bitmap,
  dx : Int64,
  dy : Int64,
  w : Int32,
  h : Int32,
  limits : Limits,
) -> Jbig2Bitmap raise CodecError {
  let out = Jbig2Bitmap::new(w, h, 0, limits)
  let mut ltp = 0
  for y in 0..<h {
    if typical {
      ltp = ltp ^ mq.decode_bit(contexts, 16)
    }
    for x in 0..<w {
      let rx = x.to_int64() - dx
      let ry = y.to_int64() - dy
      // Far-away references have an entirely white neighbourhood.
      let outside = rx < -128L ||
        ry < -128L ||
        rx > reference.width.to_int64() + 128L ||
        ry > reference.height.to_int64() + 128L
      let u = if outside { -256 } else { rx.to_int() }
      let v = if outside { -256 } else { ry.to_int() }
      if ltp != 0 && reference.predict(u, v) is Some(value) {
        out.set_pixel(x, y, value)
        continue
      }
      let mut cx = out.get_pixel(x - 1, y) |
        (out.get_pixel(x + 1, y - 1) << 1) |
        (out.get_pixel(x, y - 1) << 2) |
        (out.get_pixel(x + t.ax, y + t.ay) << 3) |
        (reference.get_pixel(u, v) << 4) |
        (reference.get_pixel(u - 1, v) << 5) |
        (reference.get_pixel(u + 1, v) << 6) |
        (reference.get_pixel(u, v - 1) << 7) |
        (reference.get_pixel(u, v + 1) << 8) |
        (reference.get_pixel(u + 1, v + 1) << 9)
      if !t.compact {
        cx = cx |
          (reference.get_pixel(u + t.bx, v + t.by) << 10) |
          (reference.get_pixel(u + 1, v - 1) << 11) |
          (reference.get_pixel(u - 1, v + 1) << 12)
      }
      out.set_pixel(x, y, mq.decode_bit(contexts, cx))
    }
  }
  out
}

///|
fn Jbig2DecoderState::decode_refinement(
  self : Jbig2DecoderState,
  header : Jbig2SegmentHeader,
  seg : Bytes,
  limits : Limits,
) -> (Jbig2Bitmap, Int32, Int32, Int32) raise CodecError {
  let (w, h, x, y, op) = jbig2_region_header(seg, limits)
  let flags = seg[17].to_int()
  if flags > 3 {
    raise CorruptContainer("invalid JBIG2 refinement flags")
  }
  let t = refinement_template(seg, 18, (flags & 1) != 0)
  let mq = MqDecoder::new(seg, if t.compact { 18 } else { 22 }, self.budget)
  self.budget.charge_pixels(w.to_int64() * h.to_int64())
  let reference = match header.referred {
    [] => {
      if header.seg_type == 40 {
        raise CorruptContainer("missing intermediate refinement reference")
      }
      guard self.page is Some(page) &&
        op == 4 &&
        x <= page.width - w &&
        y <= page.height - h else {
        raise CorruptContainer("invalid JBIG2 page refinement reference")
      }
      page.crop(x, y, w, h, limits)
    }
    [id] => {
      guard self.regions.get(id) is Some((bitmap, px, py, combine)) &&
        bitmap.width == w &&
        bitmap.height == h &&
        px == x &&
        py == y &&
        combine == op else {
        raise CorruptContainer("invalid JBIG2 intermediate reference")
      }
      self.regions.remove(id)
      bitmap
    }
    _ => raise CorruptContainer("multiple JBIG2 refinement references")
  }
  let contexts = FixedArray::make(if t.compact { 1024 } else { 8192 }, 0)
  let region = refine_bitmap(
    mq,
    contexts,
    t,
    (flags & 2) != 0,
    reference,
    0L,
    0L,
    w,
    h,
    limits,
  )
  (region, x, y, op)
}
