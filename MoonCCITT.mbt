///|
/// A row-packed bitmap. Each row starts at a byte boundary, with the leftmost
/// pixel in the high bit, black represented by one, and unused bits zero.
#derive(Eq, Debug)
pub struct BitImage {
  width : Int32
  height : Int32
  data : Bytes
}

///|
pub extend BitImage with Eq::{equal, not_equal}

///|
pub extend BitImage with @debug.Debug::{to_repr}

///|
/// The ITU-T compression mode and (for MR encoding) the interval between MH rows.
#derive(Eq, Debug)
pub(all) enum FaxEncoding {
  G3_1D
  G3_2D(Int32)
  G4
}

///|
pub extend FaxEncoding with Eq::{equal, not_equal}

///|
pub extend FaxEncoding with @debug.Debug::{to_repr}

///|
/// Parameters for a bare CCITT stream. When end_of_block is set, the decoder
/// gets the height from the end marker. The bitmap always uses black as one.
#derive(Eq, Debug)
pub(all) struct FaxParams {
  encoding : FaxEncoding
  columns : Int32
  rows : Int32
  black_is_1 : Bool
  encoded_byte_align : Bool
  end_of_line : Bool
  end_of_block : Bool
  lsb_first : Bool
  damaged_rows_before_error : Int32
}

///|
pub extend FaxParams with Eq::{equal, not_equal}

///|
pub extend FaxParams with @debug.Debug::{to_repr}

///|
/// Create parameters for a bare stream. Raw bit order is MSB-first by default.
pub fn FaxParams::new(
  columns : Int32,
  rows : Int32,
  encoding~ : FaxEncoding = G4,
  black_is_1~ : Bool = true,
  encoded_byte_align~ : Bool = false,
  end_of_line~ : Bool = false,
  end_of_block~ : Bool = true,
  lsb_first~ : Bool = false,
) -> FaxParams {
  {
    encoding,
    columns,
    rows,
    black_is_1,
    encoded_byte_align,
    end_of_line,
    end_of_block,
    lsb_first,
    damaged_rows_before_error: 0,
  }
}

///|
/// Resource limits apply to the whole operation, including prefix decoding.
#derive(Eq, Debug)
pub(all) struct Limits {
  max_width : Int32
  max_height : Int32
  max_pixels : Int64
  max_input_bytes : Int32
  max_output_bytes : Int32
  max_code_steps : Int64
}

///|
pub extend Limits with Eq::{equal, not_equal}

///|
pub extend Limits with @debug.Debug::{to_repr}

///|
/// Default budgets for document-sized images.
pub fn Limits::default() -> Limits {
  {
    max_width: 65536,
    max_height: 65536,
    max_pixels: 100000000L,
    max_input_bytes: 64 * 1024 * 1024,
    max_output_bytes: 64 * 1024 * 1024,
    max_code_steps: 600000000L,
  }
}

///|
/// Failed codec operations provide a category and, for bitstream errors, a
/// zero-based bit offset and row within the bare stream.
#derive(Eq, Debug)
pub suberror CodecError {
  InvalidParam(String)
  LimitExceeded(String)
  InvalidCodeword(Int64, Int32)
  UnexpectedEof(Int64, Int32)
  CorruptContainer(String)
  Unsupported(String)
}

///|
pub extend CodecError with Eq::{equal, not_equal}

///|
pub extend CodecError with @debug.Debug::{to_repr}

///|
fn checked_stride(
  width : Int32,
  height : Int32,
  limits : Limits,
) -> Int32 raise CodecError {
  if width <= 0 || height < 0 {
    raise InvalidParam("width must be positive and height nonnegative")
  }
  if width > limits.max_width ||
    height > limits.max_height ||
    width.to_int64() * height.to_int64() > limits.max_pixels {
    raise LimitExceeded("image dimensions")
  }
  let stride = (width.to_int64() + 7L) / 8L
  if stride > limits.max_output_bytes.to_int64() ||
    stride * height.to_int64() > limits.max_output_bytes.to_int64() {
    raise LimitExceeded("bitmap bytes")
  }
  stride.to_int()
}

///|
fn tail_mask(width : Int32) -> Byte {
  let remainder = width % 8
  if remainder == 0 {
    b'\xff'
  } else {
    (255 << (8 - remainder)).to_byte()
  }
}

///|
/// Create a canonical bitmap and clear any unused bits at the end of a row.
pub fn BitImage::new(
  width : Int32,
  height : Int32,
  data : Bytes,
  limits~ : Limits = Limits::default(),
) -> Result[BitImage, CodecError] {
  try {
    if height == 0 {
      raise InvalidParam("bitmap height must be positive")
    }
    let stride = checked_stride(width, height, limits)
    if data.length() != stride * height {
      raise InvalidParam("bitmap length does not match dimensions")
    }
    let mask = tail_mask(width)
    let canonical = if mask == b'\xff' {
      data
    } else {
      Bytes::makei(data.length(), index => {
        if index % stride == stride - 1 {
          data[index] & mask
        } else {
          data[index]
        }
      })
    }
    Ok({ width, height, data: canonical, })
  } catch {
    error => Err(error)
  }
}
