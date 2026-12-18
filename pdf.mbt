///|
/// PDF 32000-1 §7.4.6 `/CCITTFaxDecode` `/DecodeParms` dictionary values.
#derive(Eq, Debug)
pub(all) struct PdfCcittParams {
  k : Int32
  end_of_line : Bool
  encoded_byte_align : Bool
  columns : Int32
  rows : Int32
  end_of_block : Bool
  black_is_1 : Bool
  damaged_rows_before_error : Int32
}

///|
pub extend PdfCcittParams with Eq::{equal, not_equal}

///|
pub extend PdfCcittParams with @debug.Debug::{to_repr}

///|
/// Create PDF `/CCITTFaxDecode` parameters using ISO 32000-1 Table 11 defaults.
pub fn PdfCcittParams::new(
  k~ : Int32 = 0,
  end_of_line~ : Bool = false,
  encoded_byte_align~ : Bool = false,
  columns~ : Int32 = 1728,
  rows~ : Int32 = 0,
  end_of_block~ : Bool = true,
  black_is_1~ : Bool = false,
  damaged_rows_before_error~ : Int32 = 0,
) -> PdfCcittParams {
  {
    k,
    end_of_line,
    encoded_byte_align,
    columns,
    rows,
    end_of_block,
    black_is_1,
    damaged_rows_before_error,
  }
}

///|
/// Convert PDF `/CCITTFaxDecode` `/DecodeParms` into bare CCITT `FaxParams`.
pub fn PdfCcittParams::to_fax_params(self : PdfCcittParams) -> FaxParams {
  let encoding : FaxEncoding = if self.k < 0 {
    G4
  } else if self.k == 0 {
    G3_1D
  } else {
    G3_2D(self.k)
  }
  {
    encoding,
    columns: self.columns,
    rows: self.rows,
    black_is_1: self.black_is_1,
    encoded_byte_align: self.encoded_byte_align,
    end_of_line: self.end_of_line,
    end_of_block: self.end_of_block,
    lsb_first: false,
    damaged_rows_before_error: self.damaged_rows_before_error,
  }
}

///|
/// Decode a PDF `/CCITTFaxDecode` stream using its `/DecodeParms` directly.
pub fn decode_pdf_ccitt(
  data : Bytes,
  params~ : PdfCcittParams = PdfCcittParams::new(),
  limits~ : Limits = Limits::default(),
) -> Result[BitImage, CodecError] {
  decode_ccitt(data, params.to_fax_params(), limits~)
}

///|
/// PDF 32000-1 §7.4.7 `/JBIG2Decode` `/DecodeParms` dictionary values.
#derive(Eq, Debug)
pub(all) struct PdfJbig2Params {
  globals : Bytes
}

///|
pub extend PdfJbig2Params with Eq::{equal, not_equal}

///|
pub extend PdfJbig2Params with @debug.Debug::{to_repr}

///|
/// Create PDF `/JBIG2Decode` parameters with an optional `JBIG2Globals` stream.
pub fn PdfJbig2Params::new(globals~ : Bytes = b"") -> PdfJbig2Params {
  { globals, }
}

///|
/// Decode a PDF `/JBIG2Decode` stream using its `/DecodeParms` (`JBIG2Globals`).
pub fn decode_pdf_jbig2(
  data : Bytes,
  params~ : PdfJbig2Params = PdfJbig2Params::new(),
  limits~ : Limits = Limits::default(),
) -> Result[BitImage, CodecError] {
  decode_jbig2(data, globals=params.globals, limits~)
}
