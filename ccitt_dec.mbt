///|
fn validate_fax(params : FaxParams, limits : Limits) -> Int32 raise CodecError {
  if params.encoding is G3_2D(k) && k <= 0 {
    raise InvalidParam("Group 3 2D requires positive K")
  }
  if params.encoding is G4 && params.end_of_line {
    raise InvalidParam("Group 4 has no scanline EOL")
  }
  if params.rows == 0 && !params.end_of_block {
    raise InvalidParam("rows or an end marker are required")
  }
  if params.damaged_rows_before_error != 0 {
    raise Unsupported("damaged row recovery")
  }
  checked_stride(params.columns, params.rows, limits)
}

///|
fn read_run(
  reader : BitReader,
  black : Bool,
  remaining : Int32,
) -> Int32 raise CodecError {
  let book = if black { black_codes } else { white_codes }
  for total = 0 {
    let start = reader.offset
    let index = read_prefix(reader, book)
    let length = if index < 64 { index } else { (index - 63) * 64 }
    if length > remaining - total {
      raise InvalidCodeword(start, reader.row)
    }
    if index < 64 {
      break total + length
    }
    continue total + length
  }
}

///|
fn read_mh(reader : BitReader, width : Int32) -> Array[Int32] raise CodecError {
  let changes = []
  for position = 0, black = false; position < width; {
    let start = reader.offset
    let length = read_run(reader, black, width - position)
    if length == 0 && (position != 0 || black) {
      raise InvalidCodeword(start, reader.row)
    }
    let next = position + length
    if next < width {
      changes.push(next)
    }
    continue next, !black
  }
  changes
}

///|
fn read_eol(reader : BitReader) -> Unit raise CodecError {
  let start = reader.offset
  while reader.bit() == 0 {

  }
  if reader.offset - start < 12L {
    raise InvalidCodeword(start, reader.row)
  }
}

///|
fn read_eofb(reader : BitReader) -> Unit raise CodecError {
  for _ in 0..<2 {
    let offset = reader.offset
    let word = reader.peek(0, 12)
    reader.advance(12)
    if word != Some(1) {
      raise InvalidCodeword(offset, reader.row)
    }
  }
}

///|
fn finish_rtc(reader : BitReader, mixed : Bool) -> Unit raise CodecError {
  // The first EOL has already been consumed at the scanline boundary.
  for index in 0..<6 {
    if index != 0 {
      read_eol(reader)
    }
    if mixed && reader.bit() != 1 {
      raise InvalidCodeword(reader.offset - 1L, reader.row)
    }
  }
}

///|
fn starts_rtc_tail(reader : BitReader, mixed : Bool) -> Bool {
  if mixed {
    reader.peek(0, 12) == Some(0x800)
  } else {
    reader.peek(0, 11) == Some(0)
  }
}

///|
fn fill_black(line : FixedArray[Byte], start : Int32, end : Int32) -> Unit {
  let mut x = start
  while x < end && (x & 7) != 0 {
    line[x >> 3] = line[x >> 3] | (128 >> (x & 7)).to_byte()
    x += 1
  }
  while end - x >= 8 {
    line[x >> 3] = b'\xff'
    x += 8
  }
  while x < end {
    line[x >> 3] = line[x >> 3] | (128 >> (x & 7)).to_byte()
    x += 1
  }
}

///|
fn append_row(
  output : @buffer.Buffer,
  changes : Array[Int32],
  params : FaxParams,
  stride : Int32,
) -> Unit {
  let width = params.columns
  let line = FixedArray::make(stride, b'\x00')
  let start_index = if params.black_is_1 { 0 } else { 1 }
  let mut left = 0
  for index in 0..<=changes.length() {
    let right = changes.get(index).unwrap_or(width)
    if (index & 1) != start_index {
      fill_black(line, left, right)
    }
    left = right
  }
  output.write_bytesview(Bytes::from_array(line[:])[:])
}

///|
fn decode_bare(
  data : Bytes,
  params : FaxParams,
  limits : Limits,
  tiff : Bool,
) -> (BitImage, Int64) raise CodecError {
  let stride = validate_fax(params, limits)
  let reader = BitReader::new(data, params.lsb_first, limits)
  let output = Buffer()
  let tiff_filled_eol = tiff && params.end_of_line && params.encoded_byte_align
  let mut reference = []
  while params.end_of_block || reader.row < params.rows {
    let initial_zeros = reader.peek(0, 11) == Some(0)
    if params.end_of_block && params.encoding is G4 && initial_zeros {
      read_eofb(reader)
      break
    }
    if !(params.encoding is G4) &&
      (params.end_of_line || (!tiff && initial_zeros)) {
      read_eol(reader)
      if tiff_filled_eol && (reader.offset & 7L) != 0L {
        raise InvalidCodeword(reader.offset, reader.row)
      }
      let mixed = params.encoding is G3_2D(_)
      if params.end_of_block && starts_rtc_tail(reader, mixed) {
        finish_rtc(reader, mixed)
        break
      }
    }
    if reader.row == 2147483647 {
      raise LimitExceeded("image height")
    }
    if params.end_of_block {
      ignore(checked_stride(params.columns, reader.row + 1, limits))
    }
    let changes = match params.encoding {
      G3_1D => read_mh(reader, params.columns)
      G4 => read_2d(reader, reference, params.columns)
      G3_2D(_) =>
        if reader.bit() == 1 {
          read_mh(reader, params.columns)
        } else {
          if reader.row == 0 {
            raise InvalidCodeword(reader.offset - 1L, reader.row)
          }
          read_2d(reader, reference, params.columns)
        }
    }
    if params.encoded_byte_align && !tiff_filled_eol {
      reader.align()
    }
    append_row(output, changes, params, stride)
    reference = changes
    reader.next_row()
  }
  if reader.row == 0 {
    raise InvalidParam("fax stream has no scanlines")
  }
  (
    { width: params.columns, height: reader.row, data: output.to_bytes(), },
    reader.offset,
  )
}

///|
/// Decode a bare T.4 or T.6 stream into a canonical packed bitmap.
pub fn decode_ccitt(
  data : Bytes,
  params : FaxParams,
  limits~ : Limits = Limits::default(),
) -> Result[BitImage, CodecError] {
  Ok(decode_bare(data, params, limits, false).0) catch {
    error => Err(error)
  }
}
