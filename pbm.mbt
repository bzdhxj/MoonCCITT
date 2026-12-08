///|
fn pbm_space(byte : Byte) -> Bool {
  byte == b' ' || (byte >= b'\x09' && byte <= b'\x0d')
}

///|
fn pbm_comment(data : Bytes, start : Int32) -> Int32 {
  for index = start + 1; index < data.length(); index = index + 1 {
    if data[index] == b'\r' || data[index] == b'\n' {
      break index
    }
  } nobreak {
    data.length()
  }
}

///|
fn pbm_number(data : Bytes, offset : Int32) -> (Int32, Int32) raise CodecError {
  let mut start = offset
  while start < data.length() {
    if pbm_space(data[start]) {
      start += 1
    } else if data[start] == b'#' {
      start = pbm_comment(data, start)
    } else {
      break
    }
  }
  let mut end = start
  let mut value = 0
  while end < data.length() && data[end] >= b'0' && data[end] <= b'9' {
    let digit = data[end].to_int() - b'0'.to_int()
    if value > (2147483647 - digit) / 10 {
      raise LimitExceeded("PBM dimensions")
    }
    value = value * 10 + digit
    end += 1
  }
  if end == start ||
    value == 0 ||
    end == data.length() ||
    !(pbm_space(data[end]) || data[end] == b'#') {
    raise CorruptContainer("invalid PBM dimension or separator")
  }
  (value, end)
}

///|
/// Read a single raw PBM (P4) image, including header comments.
pub fn pbm_to_bitimage(
  data : Bytes,
  limits~ : Limits = Limits::default(),
) -> Result[BitImage, CodecError] {
  try {
    if data.length() > limits.max_input_bytes {
      raise LimitExceeded("input bytes")
    }
    if data.length() < 3 || data[0] != b'P' || data[1] != b'4' {
      raise Unsupported("expected a raw P4 PBM")
    }
    if !(pbm_space(data[2]) || data[2] == b'#') {
      raise CorruptContainer("missing PBM separator")
    }
    let (width, next) = pbm_number(data, 2)
    let (height, end) = pbm_number(data, next)
    let separator = if data[end] == b'#' { pbm_comment(data, end) } else { end }
    if separator == data.length() {
      raise CorruptContainer("missing PBM raster")
    }
    let mut raster = separator + 1
    if data[separator] == b'\r' && data.get(raster) == Some(b'\n') {
      raster += 1
    }
    let stride = checked_stride(width, height, limits)
    if data.length() - raster != stride * height {
      raise CorruptContainer("PBM raster length does not match dimensions")
    }
    let mask = tail_mask(width)
    let pixels = Bytes::makei(stride * height, index => {
      let value = data[raster + index]
      if index % stride == stride - 1 {
        value & mask
      } else {
        value
      }
    })
    Ok({ width, height, data: pixels, })
  } catch {
    error => Err(error)
  }
}

///|
/// Write a canonical single-image raw PBM (P4) file.
pub fn bitimage_to_pbm(
  image : BitImage,
  limits~ : Limits = Limits::default(),
) -> Result[Bytes, CodecError] {
  try {
    ignore(checked_stride(image.width, image.height, limits))
    let header = @utf8.encode("P4\n\{image.width} \{image.height}\n")
    if image.data.length() > limits.max_output_bytes - header.length() {
      raise LimitExceeded("PBM output bytes")
    }
    Ok(header + image.data)
  } catch {
    error => Err(error)
  }
}
