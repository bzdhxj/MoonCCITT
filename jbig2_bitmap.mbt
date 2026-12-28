///|
/// Mutable row-packed 1-bit canvas used during JBIG2 decoding and composition.
priv struct Jbig2Bitmap {
  width : Int32
  height : Int32
  stride : Int32
  data : FixedArray[Byte]
}

///|
fn Jbig2Bitmap::new(
  width : Int32,
  height : Int32,
  default_pixel : Int32,
  limits : Limits,
) -> Jbig2Bitmap raise CodecError {
  if width <= 0 || height < 0 {
    raise CorruptContainer("invalid JBIG2 bitmap dimensions")
  }
  let stride = checked_stride(width, height, limits)
  let total = stride * height
  let fill : Byte = if default_pixel != 0 { b'\xff' } else { b'\x00' }
  let data = FixedArray::make(total, fill)
  if default_pixel != 0 && height > 0 {
    let mask = tail_mask(width)
    if mask != b'\xff' {
      for y in 0..<height {
        let last = y * stride + stride - 1
        data[last] = data[last] & mask
      }
    }
  }
  { width, height, stride, data, }
}

///|
fn Jbig2Bitmap::from_bitimage(image : BitImage) -> Jbig2Bitmap {
  let stride = ((image.width.to_int64() + 7L) / 8L).to_int()
  let data = FixedArray::make(image.data.length(), b'\x00')
  for i in 0..<image.data.length() {
    data[i] = image.data[i]
  }
  { width: image.width, height: image.height, stride, data, }
}

///|
fn Jbig2Bitmap::resize_height(
  self : Jbig2Bitmap,
  new_height : Int32,
  default_pixel : Int32,
  limits : Limits,
) -> Jbig2Bitmap raise CodecError {
  if new_height <= self.height {
    return self
  }
  let next = Jbig2Bitmap::new(self.width, new_height, default_pixel, limits)
  let copy_len = self.stride * self.height
  for i in 0..<copy_len {
    next.data[i] = self.data[i]
  }
  next
}

///|
fn Jbig2Bitmap::get_pixel(self : Jbig2Bitmap, x : Int32, y : Int32) -> Int32 {
  if x < 0 || y < 0 || x >= self.width || y >= self.height {
    return 0
  }
  let byte_val = self.data[y * self.stride + (x >> 3)].to_int()
  (byte_val >> (7 - (x & 7))) & 1
}

///|
fn Jbig2Bitmap::set_pixel(
  self : Jbig2Bitmap,
  x : Int32,
  y : Int32,
  value : Int32,
) -> Unit {
  if x < 0 || y < 0 || x >= self.width || y >= self.height {
    return
  }
  let idx = y * self.stride + (x >> 3)
  let bit = (128 >> (x & 7)).to_byte()
  if value != 0 {
    self.data[idx] = self.data[idx] | bit
  } else {
    self.data[idx] = self.data[idx] & (b'\xff' ^ bit)
  }
}

///|
fn Jbig2Bitmap::copy_row(
  self : Jbig2Bitmap,
  src_y : Int32,
  dst_y : Int32,
) -> Unit {
  if src_y < 0 || dst_y < 0 || src_y >= self.height || dst_y >= self.height {
    return
  }
  let src_off = src_y * self.stride
  let dst_off = dst_y * self.stride
  for i in 0..<self.stride {
    self.data[dst_off + i] = self.data[src_off + i]
  }
}

///|
/// Compose `src` onto `self` at `(x, y)` using JBIG2 combination operator `op`:
/// 0=OR, 1=AND, 2=XOR, 3=XNOR, 4=REPLACE.
fn Jbig2Bitmap::compose(
  self : Jbig2Bitmap,
  src : Jbig2Bitmap,
  x : Int32,
  y : Int32,
  op : Int32,
  budget : Jbig2Budget,
) -> Unit raise CodecError {
  if op < 0 || op > 4 {
    raise CorruptContainer("invalid JBIG2 combination operator \{op}")
  }
  let x0 = if x < 0 { 0 } else { x }
  let y0 = if y < 0 { 0 } else { y }
  let x1 = {
    let right = x.to_int64() + src.width.to_int64()
    if right > self.width.to_int64() {
      self.width
    } else if right < 0L {
      0
    } else {
      right.to_int()
    }
  }
  let y1 = {
    let bottom = y.to_int64() + src.height.to_int64()
    if bottom > self.height.to_int64() {
      self.height
    } else if bottom < 0L {
      0
    } else {
      bottom.to_int()
    }
  }
  if x0 >= x1 || y0 >= y1 {
    return
  }
  budget.charge_pixels((x1 - x0).to_int64() * (y1 - y0).to_int64())
  for dy in y0..<y1 {
    let sy = dy - y
    for dx in x0..<x1 {
      let sx = dx - x
      let s = src.get_pixel(sx, sy)
      let d = self.get_pixel(dx, dy)
      let out = match op {
        0 => d | s
        1 => d & s
        2 => d ^ s
        3 => 1 - (d ^ s)
        _ => s
      }
      self.set_pixel(dx, dy, out)
    }
  }
}

///|
fn Jbig2Bitmap::to_bitimage(
  self : Jbig2Bitmap,
  limits : Limits,
) -> BitImage raise CodecError {
  if self.height <= 0 {
    raise CorruptContainer("JBIG2 page has zero height")
  }
  ignore(checked_stride(self.width, self.height, limits))
  let mask = tail_mask(self.width)
  if mask != b'\xff' {
    for y in 0..<self.height {
      let last = y * self.stride + self.stride - 1
      self.data[last] = self.data[last] & mask
    }
  }
  {
    width: self.width,
    height: self.height,
    data: Bytes::from_array(self.data[:]),
  }
}

///|
fn Jbig2Budget::reserve_bitmap(
  self : Jbig2Budget,
  w : Int32,
  h : Int32,
) -> Unit raise CodecError {
  let pixels = w.to_int64() * h.to_int64()
  let bytes = (w.to_int64() + 7L) / 8L * h.to_int64()
  if pixels > self.symbol_pixels || bytes > self.symbol_bytes {
    raise LimitExceeded("JBIG2 retained bitmaps")
  }
  self.symbol_pixels -= pixels
  self.symbol_bytes -= bytes
}

///|
fn jbig2_region_header(
  seg : Bytes,
  limits : Limits,
) -> (Int32, Int32, Int32, Int32, Int32) raise CodecError {
  if seg.length() < 18 {
    raise CorruptContainer("truncated JBIG2 region")
  }
  let w = jbig2_u32_be(seg, 0)
  let h = jbig2_u32_be(seg, 4)
  let x = jbig2_u32_be(seg, 8)
  let y = jbig2_u32_be(seg, 12)
  if w == 0L || h == 0L {
    raise CorruptContainer("empty JBIG2 region")
  }
  if w > limits.max_width.to_int64() ||
    h > limits.max_height.to_int64() ||
    x > 2147483647L ||
    y > 2147483647L {
    raise LimitExceeded("JBIG2 region dimensions")
  }
  ignore(checked_stride(w.to_int(), h.to_int(), limits))
  (
    w.to_int(),
    h.to_int(),
    x.to_int(),
    y.to_int(),
    jbig2_region_operator(seg[16]),
  )
}

///|
fn jbig2_mmr(
  data : Bytes,
  w : Int32,
  h : Int32,
  budget : Jbig2Budget,
  limits : Limits,
  eofb~ : Bool = false,
) -> (Jbig2Bitmap, Int32) raise CodecError {
  let params = FaxParams::new(
    w,
    h,
    encoding=G4,
    black_is_1=true,
    end_of_block=false,
  )
  let (image, used) = decode_bare(
    data,
    params,
    { ..limits, max_code_steps: budget.steps, },
    false,
  )
  let reader = BitReader::new(data, false, {
    ..limits,
    max_code_steps: budget.steps,
  })
  reader.offset = used
  if eofb {
    read_eofb(reader)
  }
  budget.steps -= reader.offset
  (Jbig2Bitmap::from_bitimage(image), ((reader.offset + 7L) >> 3).to_int())
}

///|
fn Jbig2Bitmap::crop(
  self : Jbig2Bitmap,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  limits : Limits,
) -> Jbig2Bitmap raise CodecError {
  let out = Jbig2Bitmap::new(w, h, 0, limits)
  for row in 0..<h {
    for col in 0..<w {
      out.set_pixel(col, row, self.get_pixel(x + col, y + row))
    }
  }
  out
}
