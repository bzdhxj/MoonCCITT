///|
/// Single-strip compression modes supported by the TIFF adapter.
pub(all) enum TiffCompression {
  Rle
  Group3
  Group3_2D(Int32)
  Group4
}

///|
/// Output settings for a classic, little-endian, single-strip TIFF.
pub(all) struct TiffOptions {
  compression : TiffCompression
  lsb_first : Bool
  black_is_1 : Bool
  g3_fill_bits : Bool
}

///|
/// Create TIFF settings with standard bilevel defaults.
pub fn TiffOptions::new(
  compression~ : TiffCompression = Group4,
  lsb_first~ : Bool = false,
  black_is_1~ : Bool = true,
  g3_fill_bits~ : Bool = false,
) -> TiffOptions {
  { compression, lsb_first, black_is_1, g3_fill_bits, }
}

///|
/// A decoded TIFF image with the compression and representation of its strip.
pub struct TiffPage {
  image : BitImage
  compression : Int32
  two_dimensional : Bool
  lsb_first : Bool
  black_is_1 : Bool
  strip_bytes : Int32
}

///|
fn tiff_number(
  data : Bytes,
  offset : Int32,
  size : Int32,
  big_endian : Bool,
) -> Int64 {
  let mut value = 0L
  for index in 0..<size {
    let at = offset + (if big_endian { index } else { size - 1 - index })
    value = (value << 8) | data[at].to_int().to_int64()
  }
  value
}

///|
fn tiff_required(
  fields : Map[Int32, Int64],
  tag : Int32,
) -> Int64 raise CodecError {
  match fields.get(tag) {
    Some(value) => value
    None => raise CorruptContainer("missing TIFF tag \{tag}")
  }
}

///|
fn read_tiff_header(
  data : Bytes,
  limits : Limits,
) -> (Bool, Int64) raise CodecError {
  if data.length() > limits.max_input_bytes {
    raise LimitExceeded("input bytes")
  }
  if data.length() < 8 {
    raise CorruptContainer("truncated TIFF header")
  }
  let big_endian = match (data[0], data[1]) {
    (b'I', b'I') => false
    (b'M', b'M') => true
    _ => raise CorruptContainer("invalid TIFF byte order")
  }
  let magic = tiff_number(data, 2, 2, big_endian)
  if magic == 43L {
    raise Unsupported("BigTIFF")
  }
  if magic != 42L {
    raise CorruptContainer("invalid TIFF magic")
  }
  (big_endian, tiff_number(data, 4, 4, big_endian))
}

///|
fn read_tiff_ifd(
  data : Bytes,
  ifd : Int64,
  big_endian : Bool,
  limits : Limits,
  reject_next_ifd : Bool,
) -> (TiffPage, Int64) raise CodecError {
  let capacity = data.length().to_int64()
  if ifd < 8L || ifd + 2L > capacity {
    raise CorruptContainer("TIFF IFD offset is outside input")
  }
  let count = tiff_number(data, ifd.to_int(), 2, big_endian).to_int()
  let ifd_end = ifd + 6L + count.to_int64() * 12L
  if ifd_end > capacity {
    raise CorruptContainer("truncated TIFF IFD")
  }
  let next_ifd = tiff_number(data, (ifd_end - 4L).to_int(), 4, big_endian)
  if reject_next_ifd && next_ifd != 0L {
    raise Unsupported("multiple TIFF pages")
  }
  let fields : Map[Int32, Int64] = Map([])
  for index in 0..<count {
    let entry = ifd.to_int() + 2 + index * 12
    let tag = tiff_number(data, entry, 2, big_endian).to_int()
    match tag {
      322 | 323 | 324 | 325 => raise Unsupported("tiled TIFF")
      256
      | 257
      | 258
      | 259
      | 262
      | 266
      | 273
      | 274
      | 277
      | 278
      | 279
      | 284
      | 292
      | 293 => {
        let entries = tiff_number(data, entry + 4, 4, big_endian)
        if entries > 1L && (tag == 273 || tag == 279) {
          raise Unsupported("multiple TIFF strips")
        }
        let field_type = tiff_number(data, entry + 2, 2, big_endian)
        if entries != 1L || (field_type != 3L && field_type != 4L) {
          raise CorruptContainer("invalid TIFF scalar tag \{tag}")
        }
        if fields.contains(tag) {
          raise CorruptContainer("duplicate TIFF tag \{tag}")
        }
        let size = if field_type == 3L { 2 } else { 4 }
        fields[tag] = tiff_number(data, entry + 8, size, big_endian)
      }
      _ => ()
    }
  }
  let width = tiff_required(fields, 256)
  let height = tiff_required(fields, 257)
  if width == 0L || height == 0L {
    raise CorruptContainer("empty TIFF image")
  }
  if width > limits.max_width.to_int64() ||
    height > limits.max_height.to_int64() {
    raise LimitExceeded("TIFF dimensions")
  }
  if fields.get(258).unwrap_or(1L) != 1L ||
    fields.get(277).unwrap_or(1L) != 1L ||
    fields.get(284).unwrap_or(1L) != 1L {
    raise Unsupported("TIFF must have one bilevel sample")
  }
  if fields.get(274).unwrap_or(1L) != 1L {
    raise Unsupported("TIFF orientation")
  }
  if fields.get(278).unwrap_or(4294967295L) < height {
    raise Unsupported("multiple TIFF strips")
  }
  let photo = tiff_required(fields, 262)
  if photo != 0L && photo != 1L {
    raise Unsupported("TIFF photometric interpretation")
  }
  let fill = fields.get(266).unwrap_or(1L)
  if fill != 1L && fill != 2L {
    raise CorruptContainer("invalid TIFF FillOrder")
  }
  let compression = fields.get(259).unwrap_or(1L)
  let group3_options = fields.get(292).unwrap_or(0L)
  let encoding = match compression {
    2L => G3_1D
    3L => {
      if (group3_options & 5L) != group3_options {
        raise Unsupported("TIFF T4Options")
      }
      // A TIFF strip supplies line tags but does not carry an explicit K.
      if (group3_options & 1L) == 0L {
        G3_1D
      } else {
        G3_2D(1)
      }
    }
    4L => {
      if fields.get(293).unwrap_or(0L) != 0L {
        raise Unsupported("TIFF T6Options")
      }
      G4
    }
    _ => raise Unsupported("TIFF compression \{compression}")
  }
  let offset = tiff_required(fields, 273)
  let length = tiff_required(fields, 279)
  let strip_end = offset + length
  if offset < 8L ||
    length == 0L ||
    strip_end > capacity ||
    (offset < ifd_end && strip_end > ifd) {
    raise CorruptContainer("TIFF strip is outside image data")
  }
  let params = FaxParams::new(
    width.to_int(),
    height.to_int(),
    encoding~,
    black_is_1=photo == 0L,
    lsb_first=fill == 2L,
    encoded_byte_align=compression == 2L ||
      (compression == 3L && (group3_options & 4L) != 0L),
    end_of_line=compression == 3L,
    end_of_block=false,
  )
  let strip = data[offset.to_int():strip_end.to_int()].to_owned()
  let image = decode_bare(strip, params, limits, true)
  let page : TiffPage = {
    image,
    compression: compression.to_int(),
    two_dimensional: !(encoding is G3_1D),
    lsb_first: params.lsb_first,
    black_is_1: params.black_is_1,
    strip_bytes: length.to_int(),
  }
  (page, next_ifd)
}

///|
fn read_tiff(data : Bytes, limits : Limits) -> TiffPage raise CodecError {
  let (big_endian, ifd) = read_tiff_header(data, limits)
  let (page, _) = read_tiff_ifd(data, ifd, big_endian, limits, true)
  page
}

///|
fn read_tiff_pages(
  data : Bytes,
  limits : Limits,
) -> Array[TiffPage] raise CodecError {
  let (big_endian, first_ifd) = read_tiff_header(data, limits)
  let pages : Array[TiffPage] = []
  let visited : Map[Int64, Bool] = Map([])
  let mut ifd = first_ifd
  let mut total_pixels = 0L
  let mut total_bytes = 0L
  while ifd != 0L {
    if visited.contains(ifd) {
      raise CorruptContainer("cyclic TIFF IFD chain")
    }
    visited[ifd] = true
    let (page, next_ifd) = read_tiff_ifd(data, ifd, big_endian, limits, false)
    let page_pixels = page.image.width.to_int64() * page.image.height.to_int64()
    total_pixels += page_pixels
    total_bytes += page.image.data.length().to_int64()
    if total_pixels > limits.max_pixels {
      raise LimitExceeded("multi-page TIFF pixels")
    }
    if total_bytes > limits.max_output_bytes.to_int64() {
      raise LimitExceeded("multi-page TIFF bitmap bytes")
    }
    pages.push(page)
    ifd = next_ifd
  }
  if pages.is_empty() {
    raise CorruptContainer("TIFF has no pages")
  }
  pages
}

///|
/// Decode a classic single-page TIFF with one bilevel CCITT strip.
pub fn decode_tiff_bilevel(
  data : Bytes,
  limits~ : Limits = Limits::default(),
) -> Result[TiffPage, CodecError] {
  Ok(read_tiff(data, limits)) catch {
    error => Err(error)
  }
}

///|
/// Decode a classic single-page or multi-page TIFF with one bilevel CCITT strip per page.
pub fn decode_tiff_pages(
  data : Bytes,
  limits~ : Limits = Limits::default(),
) -> Result[Array[TiffPage], CodecError] {
  Ok(read_tiff_pages(data, limits)) catch {
    error => Err(error)
  }
}

///|
fn write_tiff(
  image : BitImage,
  options : TiffOptions,
  limits : Limits,
) -> Bytes raise CodecError {
  let (compression, encoding, group3_flag) = match options.compression {
    Rle => (2, G3_1D, 0)
    Group3 => (3, G3_1D, 0)
    Group3_2D(k) => (3, G3_2D(k), 1)
    Group4 => (4, G4, 0)
  }
  let fill_eol = compression == 3 && options.g3_fill_bits
  let params = FaxParams::new(
    image.width,
    image.height,
    encoding~,
    black_is_1=options.black_is_1,
    lsb_first=options.lsb_first,
    encoded_byte_align=compression == 2 || fill_eol,
    end_of_line=compression == 3,
    end_of_block=compression == 4,
  )
  let strip = encode_bare(image, params, limits, true)
  // SHORT and LONG singletons are inline in a classic TIFF IFD.
  let tags : Array[(Int32, Int32, Int32)] = [
    (256, 4, image.width),
    (257, 4, image.height),
    (258, 3, 1),
    (259, 3, compression),
    (262, 3, if options.black_is_1 { 0 } else { 1 }),
    (266, 3, if options.lsb_first { 2 } else { 1 }),
    (273, 4, 0),
    (277, 3, 1),
    (278, 4, image.height),
    (279, 4, strip.length()),
  ]
  if compression == 3 {
    tags.push((292, 4, group3_flag | (if fill_eol { 4 } else { 0 })))
  }
  let offset = 8 + 2 + tags.length() * 12 + 4
  if strip.length() > limits.max_output_bytes - offset {
    raise LimitExceeded("TIFF output bytes")
  }
  let out = Buffer(size_hint=offset + strip.length())
  out.write_bytes(b"II\x2a\x00"[:])
  out.write_int_le(8)
  out.write_uint16_le(tags.length().to_uint16())
  for entry in tags {
    let (tag, field_type, value) = entry
    out.write_uint16_le(tag.to_uint16())
    out.write_uint16_le(field_type.to_uint16())
    out.write_int_le(1)
    out.write_int_le(if tag == 273 { offset } else { value })
  }
  out.write_int_le(0)
  out.write_bytes(strip[:])
  out.to_bytes()
}

///|
/// Encode a single-page TIFF with one bilevel CCITT strip.
pub fn encode_tiff_bilevel(
  image : BitImage,
  options~ : TiffOptions = TiffOptions::new(),
  limits~ : Limits = Limits::default(),
) -> Result[Bytes, CodecError] {
  Ok(write_tiff(image, options, limits)) catch {
    error => Err(error)
  }
}

///|
/// Encode a single-page Group 4 TIFF with default representation.
pub fn encode_tiff_g4(
  image : BitImage,
  limits~ : Limits = Limits::default(),
) -> Result[Bytes, CodecError] {
  encode_tiff_bilevel(image, limits~)
}

///|
fn write_tiff_pages(
  images : Array[BitImage],
  options : TiffOptions,
  limits : Limits,
) -> Bytes raise CodecError {
  if images.is_empty() {
    raise InvalidParam("at least one image is required")
  }
  let (compression, encoding, group3_flag) = match options.compression {
    Rle => (2, G3_1D, 0)
    Group3 => (3, G3_1D, 0)
    Group3_2D(k) => (3, G3_2D(k), 1)
    Group4 => (4, G4, 0)
  }
  let fill_eol = compression == 3 && options.g3_fill_bits
  let strips : Array[Bytes] = []
  let tag_count = if compression == 3 { 11 } else { 10 }
  let ifd_size = 2 + tag_count * 12 + 4
  let mut total_size = 8L
  for image in images {
    let params = FaxParams::new(
      image.width,
      image.height,
      encoding~,
      black_is_1=options.black_is_1,
      lsb_first=options.lsb_first,
      encoded_byte_align=compression == 2 || fill_eol,
      end_of_line=compression == 3,
      end_of_block=compression == 4,
    )
    let strip = encode_bare(image, params, limits, true)
    total_size += ifd_size.to_int64() + strip.length().to_int64()
    if total_size > limits.max_output_bytes.to_int64() {
      raise LimitExceeded("multi-page TIFF output bytes")
    }
    strips.push(strip)
  }
  let out = Buffer(size_hint=total_size.to_int())
  out.write_bytes(b"II\x2a\x00"[:])
  out.write_int_le(8)
  let mut cursor = 8
  for index in 0..<images.length() {
    let image = images[index]
    let strip = strips[index]
    let strip_offset = cursor + ifd_size
    let next_ifd = if index + 1 < images.length() {
      strip_offset + strip.length()
    } else {
      0
    }
    let tags : Array[(Int32, Int32, Int32)] = [
      (256, 4, image.width),
      (257, 4, image.height),
      (258, 3, 1),
      (259, 3, compression),
      (262, 3, if options.black_is_1 { 0 } else { 1 }),
      (266, 3, if options.lsb_first { 2 } else { 1 }),
      (273, 4, strip_offset),
      (277, 3, 1),
      (278, 4, image.height),
      (279, 4, strip.length()),
    ]
    if compression == 3 {
      tags.push((292, 4, group3_flag | (if fill_eol { 4 } else { 0 })))
    }
    out.write_uint16_le(tags.length().to_uint16())
    for entry in tags {
      let (tag, field_type, value) = entry
      out.write_uint16_le(tag.to_uint16())
      out.write_uint16_le(field_type.to_uint16())
      out.write_int_le(1)
      out.write_int_le(value)
    }
    out.write_int_le(next_ifd)
    out.write_bytes(strip[:])
    cursor = strip_offset + strip.length()
  }
  out.to_bytes()
}

///|
/// Encode one or more bilevel images into a classic multi-page TIFF.
pub fn encode_tiff_pages(
  images : Array[BitImage],
  options~ : TiffOptions = TiffOptions::new(),
  limits~ : Limits = Limits::default(),
) -> Result[Bytes, CodecError] {
  Ok(write_tiff_pages(images, options, limits)) catch {
    error => Err(error)
  }
}
