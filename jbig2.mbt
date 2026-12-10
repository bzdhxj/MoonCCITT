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
  if start + 6 > len {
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
    if cursor + 3 > len {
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
  if cursor + page_size + 4 > len {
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
priv struct Jbig2DecoderState {
  symbols : Map[Int64, Array[Jbig2Bitmap]]
  regions : Map[Int64, Jbig2Bitmap]
  mut page : Jbig2Bitmap?
  mut page_unknown_height : Bool
  mut page_default_pixel : Int32
  mut page_default_comb_op : Int32
  mut page_ended : Bool
}

///|
fn Jbig2DecoderState::new() -> Jbig2DecoderState {
  {
    symbols: Map([]),
    regions: Map([]),
    page: None,
    page_unknown_height: false,
    page_default_pixel: 0,
    page_default_comb_op: 0,
    page_ended: false,
  }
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
        self.page = Some(
          p.resize_height(needed_height, self.page_default_pixel, limits),
        )
      }
    None => ()
  }
}

///|
fn Jbig2DecoderState::process_segment(
  self : Jbig2DecoderState,
  header : Jbig2SegmentHeader,
  payload : Bytes,
  limits : Limits,
) -> Unit raise CodecError {
  match header.seg_type {
    0 => {
      // Symbol Dictionary
      let imported : Array[Jbig2Bitmap] = []
      for ref_num in header.referred {
        match self.symbols.get(ref_num) {
          Some(dict) =>
            for s in dict {
              imported.push(s)
            }
          None =>
            raise CorruptContainer(
              "JBIG2 symbol dictionary references missing segment \{ref_num}",
            )
        }
      }
      let exported = decode_jbig2_symbol_dictionary(payload, imported, limits)
      self.symbols[header.number] = exported
    }
    4 | 6 | 7 => {
      // Text Region (4=intermediate, 6=immediate, 7=immediate lossless)
      let syms : Array[Jbig2Bitmap] = []
      for ref_num in header.referred {
        match self.symbols.get(ref_num) {
          Some(dict) =>
            for s in dict {
              syms.push(s)
            }
          None =>
            raise CorruptContainer(
              "JBIG2 text region references missing symbol dictionary \{ref_num}",
            )
        }
      }
      let (region, x, y, comb_op) = decode_jbig2_text_region(
        payload, syms, limits,
      )
      if header.seg_type == 4 {
        self.regions[header.number] = region
      } else {
        let bottom = y.to_int64() + region.height.to_int64()
        if bottom > limits.max_height.to_int64() {
          raise LimitExceeded("JBIG2 page height")
        }
        self.ensure_page_height(bottom.to_int(), limits)
        match self.page {
          Some(p) => p.compose(region, x, y, comb_op)
          None =>
            raise CorruptContainer(
              "JBIG2 text region before page information segment",
            )
        }
      }
    }
    36 | 38 | 39 => {
      // Generic Region (36=intermediate, 38=immediate, 39=immediate lossless)
      let (region, x, y, comb_op) = decode_jbig2_generic_region(payload, limits)
      if header.seg_type == 36 {
        self.regions[header.number] = region
      } else {
        let bottom = y.to_int64() + region.height.to_int64()
        if bottom > limits.max_height.to_int64() {
          raise LimitExceeded("JBIG2 page height")
        }
        self.ensure_page_height(bottom.to_int(), limits)
        match self.page {
          Some(p) => p.compose(region, x, y, comb_op)
          None =>
            raise CorruptContainer(
              "JBIG2 generic region before page information segment",
            )
        }
      }
    }
    48 => {
      // Page Information
      if payload.length() < 19 {
        raise CorruptContainer("truncated JBIG2 page information segment")
      }
      let width = jbig2_u32_be(payload, 0)
      let height = jbig2_u32_be(payload, 4)
      let page_flags = payload[16].to_int()
      let default_pixel = (page_flags >> 2) & 1
      let default_comb_op = (page_flags >> 3) & 3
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
      let canvas = Jbig2Bitmap::new(
        width.to_int(),
        init_h,
        default_pixel,
        limits,
      )
      self.page = Some(canvas)
      self.page_unknown_height = unknown_h || striped
      self.page_default_pixel = default_pixel
      self.page_default_comb_op = default_comb_op
      self.page_ended = false
    }
    49 => self.page_ended = true
    50 => {
      // End of Stripe
      if payload.length() < 4 {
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
    16 => raise Unsupported("JBIG2 pattern dictionary segment (type 16)")
    20 | 22 | 23 =>
      raise Unsupported(
        "JBIG2 halftone region segment (type \{header.seg_type})",
      )
    40 | 42 | 43 =>
      raise Unsupported(
        "JBIG2 generic refinement region segment (type \{header.seg_type})",
      )
    53 => raise Unsupported("JBIG2 custom Huffman tables segment (type 53)")
    _ => raise Unsupported("JBIG2 segment type \{header.seg_type}")
  }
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
    let sequential = (file_flags & 1) != 0
    let pages_unknown = (file_flags & 2) != 0
    random_access = !sequential
    cursor = 9
    if !pages_unknown {
      if data.length() < 13 {
        raise CorruptContainer("truncated JBIG2 page count")
      }
      cursor = 13
    }
  }
  if random_access {
    let headers : Array[Jbig2SegmentHeader] = []
    while cursor < data.length() {
      let (header, next) = parse_jbig2_segment_header(data, cursor)
      cursor = next
      headers.push(header)
      if header.seg_type == 51 {
        break
      }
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
      state.process_segment(header, payload, limits)
      if state.page_ended {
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
        // Immediate generic region with unknown length: consume remaining stream.
        if header.seg_type != 38 && header.seg_type != 39 {
          raise CorruptContainer(
            "unknown segment length only allowed for immediate generic region",
          )
        }
        let rest = data[cursor:].to_owned()
        cursor = data.length()
        rest
      } else {
        let end = cursor.to_int64() + header.data_length
        if end > data.length().to_int64() {
          raise CorruptContainer("truncated JBIG2 segment payload")
        }
        let slice = data[cursor:end.to_int()].to_owned()
        cursor = end.to_int()
        slice
      }
      state.process_segment(header, payload, limits)
      if state.page_ended {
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
) -> BitImage raise CodecError {
  if data.is_empty() {
    raise CorruptContainer("empty JBIG2 stream")
  }
  if globals.length().to_int64() + data.length().to_int64() >
    limits.max_input_bytes.to_int64() {
    raise LimitExceeded("input bytes")
  }
  let state = Jbig2DecoderState::new()
  if !globals.is_empty() {
    parse_jbig2_stream(state, globals, limits, false)
  }
  parse_jbig2_stream(state, data, limits, true)
  match state.page {
    Some(p) => p.to_bitimage(limits)
    None => raise CorruptContainer("JBIG2 stream contains no page")
  }
}

///|
/// Decode a standalone or embedded (PDF `/JBIG2Decode` with optional
/// `JBIG2Globals`) JBIG2 bilevel page into a canonical `BitImage`.
pub fn decode_jbig2(
  data : Bytes,
  globals~ : Bytes = b"",
  limits~ : Limits = Limits::default(),
) -> Result[BitImage, CodecError] {
  Ok(read_jbig2(data, globals, limits)) catch {
    error => Err(error)
  }
}
