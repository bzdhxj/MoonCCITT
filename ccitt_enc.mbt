///|
fn write_run(
  writer : BitWriter,
  black : Bool,
  length : Int32,
) -> Unit raise CodecError {
  let book = if black { black_codes } else { white_codes }
  for remaining = length {
    if remaining < 64 {
      write_prefix(writer, book, remaining)
      break
    }
    let multiples = (remaining / 64).min(40)
    write_prefix(writer, book, 63 + multiples)
    continue remaining - multiples * 64
  }
}

///|
fn collect_changes(
  image : BitImage,
  row : Int32,
  stride : Int32,
  black_is_1 : Bool,
) -> Array[Int32] {
  let changes = []
  let start = row * stride
  for x = 0, black = false; x < image.width; {
    let byte = image.data[start + (x >> 3)].to_int()
    let uniform = if black == black_is_1 { 255 } else { 0 }
    if byte == uniform && (x & 7) == 0 && image.width - x >= 8 {
      continue x + 8, black
    }
    let is_one = (byte & (128 >> (x & 7))) != 0
    let next_black = is_one == black_is_1
    if next_black != black {
      changes.push(x)
    }
    continue x + 1, next_black
  }
  changes
}

///|
fn write_mh(
  writer : BitWriter,
  changes : Array[Int32],
  width : Int32,
) -> Unit raise CodecError {
  let mut left = 0
  for index in 0..<=changes.length() {
    let right = changes.get(index).unwrap_or(width)
    write_run(writer, (index & 1) != 0, right - left)
    left = right
  }
}

///|
fn write_2d(
  writer : BitWriter,
  changes : Array[Int32],
  reference : Array[Int32],
  width : Int32,
) -> Unit raise CodecError {
  for a0 = -1, index = 0; a0 < width; {
    let black = (index & 1) != 0
    let a1 = changes.get(index).unwrap_or(width)
    let (b1, b2) = reference_pair(reference, a0, black, width)
    if b2 < a1 {
      write_prefix(writer, mode_codes, 7)
      continue b2, index
    }
    let delta = a1 - b1
    if delta >= -3 && delta <= 3 {
      write_prefix(writer, mode_codes, delta + 3)
      continue a1, index + 1
    }
    let a2 = if a1 < width {
      changes.get(index + 1).unwrap_or(width)
    } else {
      width
    }
    write_prefix(writer, mode_codes, 8)
    write_run(writer, black, a1 - a0.max(0))
    write_run(writer, !black, a2 - a1)
    continue a2, index + 2
  }
}

///|
fn encode_bare(
  image : BitImage,
  params : FaxParams,
  limits : Limits,
  tiff : Bool,
) -> (Bytes, Int64) raise CodecError {
  ignore(validate_fax(params, limits))
  if image.width != params.columns ||
    (params.rows != 0 && image.height != params.rows) {
    raise InvalidParam("fax dimensions do not match bitmap")
  }
  let stride = checked_stride(image.width, image.height, limits)
  if image.data.length() > limits.max_input_bytes {
    raise LimitExceeded("input bytes")
  }
  let writer = BitWriter::new(params.lsb_first, limits)
  let tiff_filled_eol = tiff && params.end_of_line && params.encoded_byte_align
  let mut reference = []
  for row in 0..<image.height {
    let changes = collect_changes(image, row, stride, params.black_is_1)
    if params.end_of_line {
      if tiff_filled_eol {
        writer.put(0, padding(writer.offset + 12L))
      }
      writer.put(1, 12)
    }
    match params.encoding {
      G3_1D => write_mh(writer, changes, image.width)
      G4 => write_2d(writer, changes, reference, image.width)
      G3_2D(k) =>
        if row % k == 0 {
          writer.put(1, 1)
          write_mh(writer, changes, image.width)
        } else {
          writer.put(0, 1)
          write_2d(writer, changes, reference, image.width)
        }
    }
    if params.encoded_byte_align && !tiff_filled_eol {
      writer.align()
    }
    reference = changes
  }
  if params.end_of_block {
    let count = if params.encoding is G4 { 2 } else { 6 }
    for _ in 0..<count {
      writer.put(1, 12)
      if params.encoding is G3_2D(_) {
        writer.put(1, 1)
      }
    }
  }
  (writer.finish(), writer.offset)
}

///|
/// Encode a canonical packed bitmap into a deterministic bare T.4 or T.6 stream.
pub fn encode_ccitt(
  image : BitImage,
  params : FaxParams,
  limits~ : Limits = Limits::default(),
) -> Result[Bytes, CodecError] {
  Ok(encode_bare(image, params, limits, false).0) catch {
    error => Err(error)
  }
}
