///|
let jbig2_file_magic : Bytes = b"\x97\x4a\x42\x32\x0d\x0a\x1a\x0a"

///|
fn jbig2_u16_be(data : Bytes, offset : Int32) -> Int32 {
  (data[offset].to_int() << 8) | data[offset + 1].to_int()
}

///|
fn jbig2_u32_be(data : Bytes, offset : Int32) -> Int64 {
  (data[offset].to_int().to_int64() << 24) |
  (data[offset + 1].to_int().to_int64() << 16) |
  (data[offset + 2].to_int().to_int64() << 8) |
  data[offset + 3].to_int().to_int64()
}

///|
fn jbig2_i8(b : Byte) -> Int32 {
  let v = b.to_int()
  if v >= 128 {
    v - 256
  } else {
    v
  }
}

///|
priv struct Jbig2SegmentHeader {
  number : Int64
  seg_type : Int32
  referred : Array[Int64]
  page_association : Int64
  data_length : Int64
}

///|
fn parse_jbig2_segment_header(
  data : Bytes,
  start : Int32,
) -> (Jbig2SegmentHeader, Int32) raise CodecError {
  let len = data.length()
  if start > len - 6 {
    raise CorruptContainer("truncated JBIG2 segment header")
  }
  let number = jbig2_u32_be(data, start)
  let flags = data[start + 4].to_int()
  let seg_type = flags & 0x3F
  let page_assoc_large = (flags & 0x40) != 0
  let ref_byte = data[start + 5].to_int()
  let mut cursor = start + 6
  let ref_count = if ref_byte >> 5 <= 4 {
    ref_byte >> 5
  } else if ref_byte >> 5 == 7 {
    if cursor > len - 3 {
      raise CorruptContainer("truncated JBIG2 long referred segment count")
    }
    let long_count = ((ref_byte & 0x1F).to_int64() << 24) |
      (data[cursor].to_int().to_int64() << 16) |
      (data[cursor + 1].to_int().to_int64() << 8) |
      data[cursor + 2].to_int().to_int64()
    cursor += 3
    if long_count > 65536L {
      raise LimitExceeded("JBIG2 referred segment count")
    }
    let retention_bytes = (long_count + 1L + 7L) / 8L
    if cursor.to_int64() + retention_bytes > len.to_int64() {
      raise CorruptContainer("truncated JBIG2 retention flags")
    }
    cursor += retention_bytes.to_int()
    long_count.to_int()
  } else {
    raise CorruptContainer("invalid JBIG2 referred segment count field")
  }
  let ref_size = if number <= 256L {
    1
  } else if number <= 65536L {
    2
  } else {
    4
  }
  if cursor.to_int64() + ref_count.to_int64() * ref_size.to_int64() >
    len.to_int64() {
    raise CorruptContainer("truncated JBIG2 referred segment numbers")
  }
  let referred : Array[Int64] = []
  for _ in 0..<ref_count {
    let ref_num = match ref_size {
      1 => data[cursor].to_int().to_int64()
      2 => jbig2_u16_be(data, cursor).to_int64()
      _ => jbig2_u32_be(data, cursor)
    }
    if ref_num >= number {
      raise CorruptContainer("JBIG2 segment references non-preceding segment")
    }
    referred.push(ref_num)
    cursor += ref_size
  }
  let page_size = if page_assoc_large { 4 } else { 1 }
  if cursor > len - page_size - 4 {
    raise CorruptContainer("truncated JBIG2 segment page/length")
  }
  let page_association = if page_assoc_large {
    jbig2_u32_be(data, cursor)
  } else {
    data[cursor].to_int().to_int64()
  }
  cursor += page_size
  let data_length = jbig2_u32_be(data, cursor)
  cursor += 4
  ({ number, seg_type, referred, page_association, data_length, }, cursor)
}

///|
// One budget covers the page, all embedded regions and any PDF globals.
// Track pixel work separately so a highly compressed symbol cannot be
// repeatedly painted or a striped canvas repeatedly copied without a bound.
priv struct Jbig2Budget {
  mut steps : Int64
  mut pixel_work : Int64
  mut symbol_pixels : Int64
  mut symbol_bytes : Int64
  mut exports : Int64
}

///|
fn Jbig2Budget::charge_pixels(
  self : Jbig2Budget,
  count : Int64,
) -> Unit raise CodecError {
  if count > self.pixel_work {
    raise LimitExceeded("JBIG2 pixel work")
  }
  self.pixel_work -= count
}

///|
priv struct Jbig2DecoderState {
  contexts : Map[Int64, BitmapContexts]
  tables : Map[Int64, Jbig2Huffman]
  patterns : Map[Int64, Array[Jbig2Bitmap]]
  regions : Map[Int64, (Jbig2Bitmap, Int32, Int32, Int32)]
  symbols : Map[Int64, Array[Jbig2Bitmap]]
  seen : Map[Int64, Int64]
  budget : Jbig2Budget
  mut page_number : Int64
  mut page : Jbig2Bitmap?
  mut page_unknown_height : Bool
  mut page_default_pixel : Int32
  pages : Array[BitImage]
  mut output_pixels : Int64
  mut output_bytes : Int64
  mut declared_pages : Int64?
  first_only : Bool
}

///|
fn Jbig2DecoderState::new(
  limits : Limits,
  first_only : Bool,
) -> Jbig2DecoderState {
  {
    contexts: Map([]),
    tables: Map([]),
    patterns: Map([]),
    regions: Map([]),
    symbols: Map([]),
    seen: Map([]),
    budget: {
      steps: limits.max_code_steps,
      pixel_work: limits.max_code_steps,
      symbol_pixels: limits.max_pixels,
      symbol_bytes: limits.max_output_bytes.to_int64(),
      exports: 1048576L,
    },
    page_number: 0L,
    page: None,
    page_unknown_height: false,
    page_default_pixel: 0,
    pages: [],
    output_pixels: 0L,
    output_bytes: 0L,
    declared_pages: None,
    first_only,
  }
}

///|
fn Jbig2DecoderState::check_page_size(
  self : Jbig2DecoderState,
  width : Int32,
  height : Int32,
  limits : Limits,
) -> Unit raise CodecError {
  let stride = checked_stride(width, height, limits)
  if width.to_int64() * height.to_int64() >
    limits.max_pixels - self.output_pixels ||
    stride.to_int64() * height.to_int64() >
    limits.max_output_bytes.to_int64() - self.output_bytes {
    raise LimitExceeded("JBIG2 cumulative page size")
  }
}

///|
fn Jbig2DecoderState::finish_page(
  self : Jbig2DecoderState,
  limits : Limits,
) -> Unit raise CodecError {
  guard self.page is Some(canvas) else {
    raise CorruptContainer("missing JBIG2 page")
  }
  let image = canvas.to_bitimage(limits)
  self.pages.push(image)
  self.output_pixels += image.width.to_int64() * image.height.to_int64()
  self.output_bytes += image.data.length().to_int64()
  self.page = None
}

///|
fn Jbig2DecoderState::ensure_page_height(
  self : Jbig2DecoderState,
  needed_height : Int32,
  limits : Limits,
) -> Unit raise CodecError {
  if !self.page_unknown_height {
    return
  }
  match self.page {
    Some(p) =>
      if needed_height > p.height {
        self.check_page_size(p.width, needed_height, limits)
        self.budget.charge_pixels(p.width.to_int64() * p.height.to_int64())
        self.page = Some(
          p.resize_height(needed_height, self.page_default_pixel, limits),
        )
      }
    None => ()
  }
}

///|
fn Jbig2DecoderState::import_symbols(
  self : Jbig2DecoderState,
  header : Jbig2SegmentHeader,
) -> (Array[Jbig2Bitmap], Array[Jbig2Huffman], Int64?) raise CodecError {
  let imported = []
  let custom = []
  let mut previous = None
  for reference in header.referred {
    if self.tables.get(reference) is Some(table) {
      custom.push(table)
      continue
    }
    previous = Some(reference)
    guard self.symbols.get(reference) is Some(dict) else {
      raise CorruptContainer("missing JBIG2 symbol dictionary")
    }
    if dict.length() > 65536 - imported.length() {
      raise LimitExceeded("JBIG2 imported symbols")
    }
    for symbol in dict {
      imported.push(symbol)
    }
  }
  (imported, custom, previous)
}

///|
fn Jbig2DecoderState::process_segment(
  self : Jbig2DecoderState,
  header : Jbig2SegmentHeader,
  payload : Bytes,
  limits : Limits,
  globals : Bool,
) -> Unit raise CodecError {
  if self.seen.contains(header.number) {
    raise CorruptContainer("duplicate JBIG2 segment number")
  }
  if self.seen.length() >= 65536 {
    raise LimitExceeded("JBIG2 segment count")
  }
  self.seen[header.number] = header.page_association
  for id in header.referred {
    guard self.seen.get(id) is Some(owner) &&
      (owner == 0L || owner == header.page_association) else {
      raise CorruptContainer("missing or cross-page JBIG2 segment reference")
    }
  }
  if globals && header.page_association != 0L {
    raise CorruptContainer("page segment in JBIG2Globals")
  }
  if header.page_association != 0L &&
    self.page is Some(_) &&
    header.page_association != self.page_number {
    raise CorruptContainer("inconsistent JBIG2 page association")
  }
  match header.seg_type {
    0 =>
      self.symbols[header.number] = self.decode_dictionary(
        header, payload, limits,
      )
    16 => {
      if !header.referred.is_empty() {
        raise CorruptContainer("unexpected pattern dictionary reference")
      }
      self.patterns[header.number] = decode_patterns(
        payload,
        self.budget,
        limits,
      )
    }
    4 | 6 | 7 | 20 | 22 | 23 | 36 | 38 | 39 | 40 | 42 | 43 => {
      let intermediate = (header.seg_type & 3) == 0
      if !intermediate && (self.page is None || header.page_association == 0L) {
        raise CorruptContainer("JBIG2 region without page information")
      }
      let (region, x, y, op) = if header.seg_type <= 7 {
        let (symbols, custom, _) = self.import_symbols(header)
        decode_jbig2_text_region(payload, self.budget, symbols, custom, limits)
      } else if header.seg_type < 36 {
        guard header.referred is [id] && self.patterns.get(id) is Some(patterns) else {
          raise CorruptContainer("expected one pattern dictionary")
        }
        decode_halftone(payload, patterns, self.budget, limits)
      } else if header.seg_type >= 40 {
        self.decode_refinement(header, payload, limits)
      } else {
        if !header.referred.is_empty() {
          raise CorruptContainer("unexpected JBIG2 generic region references")
        }
        decode_jbig2_generic_region(payload, self.budget, limits)
      }
      if intermediate {
        self.budget.reserve_bitmap(region.width, region.height)
        self.regions[header.number] = (region, x, y, op)
        self.budget.charge_pixels(
          region.width.to_int64() * region.height.to_int64(),
        )
        return
      }
      let bottom = y.to_int64() + region.height.to_int64()
      if bottom > limits.max_height.to_int64() {
        raise LimitExceeded("JBIG2 page height")
      }
      self.ensure_page_height(bottom.to_int(), limits)
      if self.page is Some(canvas) {
        canvas.compose(region, x, y, op, self.budget)
      }
    }
    48 => {
      if self.page is Some(_) || header.page_association <= self.page_number {
        raise CorruptContainer("invalid JBIG2 page information association")
      }
      self.page_number = header.page_association
      if payload.length() < 19 {
        raise CorruptContainer("truncated JBIG2 page information segment")
      }
      let width = jbig2_u32_be(payload, 0)
      let height = jbig2_u32_be(payload, 4)
      let page_flags = payload[16].to_int()
      let default_pixel = (page_flags >> 2) & 1
      if (page_flags & 0x80) != 0 {
        raise Unsupported("JBIG2 page flags")
      }
      let striping = jbig2_u16_be(payload, 17)
      let striped = (striping & 0x8000) != 0
      if width <= 0L || width > limits.max_width.to_int64() {
        raise LimitExceeded("JBIG2 page width")
      }
      let unknown_h = height == 0xFFFFFFFFL
      if !unknown_h && (height <= 0L || height > limits.max_height.to_int64()) {
        raise LimitExceeded("JBIG2 page height")
      }
      let init_h = if unknown_h { 0 } else { height.to_int() }
      self.check_page_size(width.to_int(), init_h, limits)
      let canvas = Jbig2Bitmap::new(
        width.to_int(),
        init_h,
        default_pixel,
        limits,
      )
      self.page = Some(canvas)
      if unknown_h && !striped {
        raise CorruptContainer("unknown JBIG2 height requires striping")
      }
      self.page_unknown_height = unknown_h
      self.page_default_pixel = default_pixel
    }
    49 => {
      if self.page is None ||
        header.page_association == 0L ||
        !payload.is_empty() {
        raise CorruptContainer("invalid JBIG2 end of page")
      }
      self.finish_page(limits)
    }
    50 => {
      // End of Stripe
      if self.page is None ||
        header.page_association == 0L ||
        payload.length() != 4 {
        raise CorruptContainer("truncated JBIG2 end-of-stripe segment")
      }
      let end_row = jbig2_u32_be(payload, 0)
      let needed = end_row + 1L
      if needed > limits.max_height.to_int64() {
        raise LimitExceeded("JBIG2 stripe height")
      }
      self.ensure_page_height(needed.to_int(), limits)
    }
    51 => () // End of File
    52 => () // Profiles (metadata)
    53 => {
      if !header.referred.is_empty() {
        raise CorruptContainer("unexpected Huffman table references")
      }
      self.tables[header.number] = custom_huffman(payload, self.budget, limits)
    }
    _ => raise Unsupported("JBIG2 segment type \{header.seg_type}")
  }
}

///|
// T.88 sections 7.2.7 and 7.4.6.4. Search after the region header,
// including its AT pixels, then substitute the actual row count.
fn read_unknown_jbig2_region(
  data : Bytes,
  start : Int32,
) -> (Bytes, Int32) raise CodecError {
  if start > data.length() - 18 {
    raise CorruptContainer("truncated JBIG2 region header")
  }
  let flags = data[start + 17].to_int()
  let mmr = (flags & 1) != 0
  let marker = if mmr { 0 } else { 0xFFAC }
  let at_bytes = if mmr { 0 } else if (flags & 6) == 0 { 8 } else { 2 }
  if start > data.length() - 18 - at_bytes - 6 {
    raise CorruptContainer("truncated JBIG2 variable-length region")
  }
  for pos in (start + 18 + at_bytes)..<(data.length() - 5) {
    if jbig2_u16_be(data, pos) == marker {
      let rows = jbig2_u32_be(data, pos + 2)
      if rows == 0L || rows > jbig2_u32_be(data, start + 4) {
        raise CorruptContainer("invalid JBIG2 region row count")
      }
      let payload = Bytes::makei(pos + 2 - start, i => {
        if i >= 4 && i < 8 {
          data[pos + 2 + (i - 4)]
        } else {
          data[start + i]
        }
      })
      return (payload, pos + 6)
    }
  }
  raise CorruptContainer("missing JBIG2 region row count")
}

///|
fn parse_jbig2_stream(
  state : Jbig2DecoderState,
  data : Bytes,
  limits : Limits,
  allow_file_header : Bool,
) -> Unit raise CodecError {
  if data.length() > limits.max_input_bytes {
    raise LimitExceeded("input bytes")
  }
  if data.is_empty() {
    return
  }
  let mut cursor = 0
  let mut random_access = false
  if allow_file_header && data.has_prefix(jbig2_file_magic[:]) {
    if data.length() < 9 {
      raise CorruptContainer("truncated JBIG2 file header")
    }
    let file_flags = data[8].to_int()
    if (file_flags & 0xFC) != 0 {
      raise Unsupported("JBIG2 file flags")
    }
    let sequential = (file_flags & 1) != 0
    let pages_unknown = (file_flags & 2) != 0
    random_access = !sequential
    cursor = 9
    if !pages_unknown {
      if data.length() < 13 {
        raise CorruptContainer("truncated JBIG2 page count")
      }
      state.declared_pages = Some(jbig2_u32_be(data, 9))
      cursor = 13
    }
  }
  if random_access {
    let headers : Array[Jbig2SegmentHeader] = []
    let mut references = 0
    while cursor < data.length() {
      let (header, next) = parse_jbig2_segment_header(data, cursor)
      cursor = next
      if headers.length() >= 65536 {
        raise LimitExceeded("JBIG2 segment count")
      }
      references += header.referred.length()
      if references > 1048576 {
        raise LimitExceeded("JBIG2 segment reference count")
      }
      headers.push(header)
      if header.seg_type == 51 {
        break
      }
    }
    if !(headers.last() is Some({ seg_type: 51, .. })) {
      raise CorruptContainer("missing random-access JBIG2 end-of-file header")
    }
    for header in headers {
      if header.seg_type == 51 {
        break
      }
      if header.data_length == 0xFFFFFFFFL {
        raise CorruptContainer(
          "unknown segment length is invalid in random-access JBIG2",
        )
      }
      let end = cursor.to_int64() + header.data_length
      if end > data.length().to_int64() {
        raise CorruptContainer("truncated JBIG2 segment payload")
      }
      let payload = data[cursor:end.to_int()].to_owned()
      cursor = end.to_int()
      state.process_segment(header, payload, limits, !allow_file_header)
      if state.first_only && !state.pages.is_empty() {
        break
      }
    }
  } else {
    while cursor < data.length() {
      let (header, next) = parse_jbig2_segment_header(data, cursor)
      cursor = next
      if header.seg_type == 51 {
        break
      }
      let payload = if header.data_length == 0xFFFFFFFFL {
        if header.seg_type != 38 && header.seg_type != 39 {
          raise CorruptContainer(
            "unknown segment length only allowed for immediate generic region",
          )
        }
        let (segment, next_segment) = read_unknown_jbig2_region(data, cursor)
        cursor = next_segment
        segment
      } else {
        let end = cursor.to_int64() + header.data_length
        if end > data.length().to_int64() {
          raise CorruptContainer("truncated JBIG2 segment payload")
        }
        let slice = data[cursor:end.to_int()].to_owned()
        cursor = end.to_int()
        slice
      }
      state.process_segment(header, payload, limits, !allow_file_header)
      if state.first_only && !state.pages.is_empty() {
        break
      }
    }
  }
}

///|
fn read_jbig2(
  data : Bytes,
  globals : Bytes,
  limits : Limits,
  first_only : Bool,
) -> Array[BitImage] raise CodecError {
  if data.is_empty() {
    raise CorruptContainer("empty JBIG2 stream")
  }
  if globals.length().to_int64() + data.length().to_int64() >
    limits.max_input_bytes.to_int64() {
    raise LimitExceeded("input bytes")
  }
  let state = Jbig2DecoderState::new(limits, first_only)
  if !globals.is_empty() {
    parse_jbig2_stream(state, globals, limits, false)
  }
  parse_jbig2_stream(state, data, limits, true)
  if state.page is Some(_) {
    state.finish_page(limits)
  }
  if state.pages.is_empty() {
    raise CorruptContainer("JBIG2 stream contains no page")
  }
  if !first_only &&
    state.declared_pages is Some(n) &&
    n != state.pages.length().to_int64() {
    raise CorruptContainer("JBIG2 page count mismatch")
  }
  state.pages
}

///|
/// Decode a standalone or embedded (PDF `/JBIG2Decode` with optional
/// `JBIG2Globals`) JBIG2 bilevel page into a canonical `BitImage`.
pub fn decode_jbig2(
  data : Bytes,
  globals~ : Bytes = b"",
  limits~ : Limits = Limits::default(),
) -> Result[BitImage, CodecError] {
  Ok(read_jbig2(data, globals, limits, true)[0]) catch {
    error => Err(error)
  }
}

///|
/// Decode all pages in order. Page pixels, packed bytes and coding steps
/// are limited cumulatively across the file and its optional PDF globals.
pub fn decode_jbig2_pages(
  data : Bytes,
  globals~ : Bytes = b"",
  limits~ : Limits = Limits::default(),
) -> Result[Array[BitImage], CodecError] {
  Ok(read_jbig2(data, globals, limits, false)) catch {
    error => Err(error)
  }
}
