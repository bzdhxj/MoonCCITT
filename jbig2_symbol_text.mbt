///|
/// Decode a JBIG2 Symbol Dictionary segment payload (type 0).
fn decode_jbig2_symbol_dictionary(
  seg : Bytes,
  budget : Jbig2Budget,
  imported_syms : Array[Jbig2Bitmap],
  limits : Limits,
) -> Array[Jbig2Bitmap] raise CodecError {
  if seg.length() < 10 {
    raise CorruptContainer("truncated JBIG2 symbol dictionary header")
  }
  let flags = jbig2_u16_be(seg, 0)
  let sdhuff = (flags & 1) != 0
  let sdrefagg = (flags & 2) != 0
  let sdtemplate = (flags >> 10) & 3
  let context_used = (flags & 0x0100) != 0
  let context_retained = (flags & 0x0200) != 0
  if sdhuff {
    raise Unsupported("JBIG2 Huffman symbol dictionary")
  }
  if sdrefagg {
    raise Unsupported("JBIG2 symbol dictionary refinement/aggregate coding")
  }
  if context_used || context_retained {
    raise Unsupported("JBIG2 retained symbol dictionary contexts")
  }
  let at_count = if sdtemplate == 0 { 4 } else { 1 }
  let mut cursor = 2
  if seg.length() < cursor + at_count * 2 + 8 {
    raise CorruptContainer("truncated JBIG2 symbol dictionary parameters")
  }
  let at : Array[(Int32, Int32)] = []
  for i in 0..<at_count {
    let ax = jbig2_i8(seg[cursor + i * 2])
    let ay = jbig2_i8(seg[cursor + i * 2 + 1])
    at.push(jbig2_template_pixel(ax, ay))
  }
  cursor += at_count * 2
  let num_ex_syms = jbig2_u32_be(seg, cursor)
  let num_new_syms = jbig2_u32_be(seg, cursor + 4)
  cursor += 8
  if num_new_syms + imported_syms.length().to_int64() > 65536L ||
    num_ex_syms > budget.exports ||
    num_ex_syms > imported_syms.length().to_int64() + num_new_syms {
    raise LimitExceeded("JBIG2 symbol dictionary symbol count")
  }
  let mq = MqDecoder::new(seg, cursor, budget)
  let iadh = Jbig2IntDecoder::new()
  let iadw = Jbig2IntDecoder::new()
  let iaex = Jbig2IntDecoder::new()
  let gb_contexts = FixedArray::make(jbig2_gb_context_size(sdtemplate), 0)
  let new_syms : Array[Jbig2Bitmap] = []
  let mut hc_height = 0
  budget.exports -= num_ex_syms
  while new_syms.length().to_int64() < num_new_syms {
    let dh = match iadh.decode(mq) {
      Some(v) => v
      None => raise CorruptContainer("unexpected OOB in JBIG2 IADH")
    }
    let next_h = hc_height.to_int64() + dh.to_int64()
    if next_h <= 0L || next_h > limits.max_height.to_int64() {
      raise CorruptContainer("invalid JBIG2 symbol height class")
    }
    hc_height = next_h.to_int()
    let first_symbol = new_syms.length()
    let mut sym_width = 0
    while true {
      match iadw.decode(mq) {
        None => break
        Some(dw) => {
          if new_syms.length().to_int64() >= num_new_syms {
            raise CorruptContainer(
              "JBIG2 symbol dictionary exceeded SDNUMNEWSYMS",
            )
          }
          let next_w = sym_width.to_int64() + dw.to_int64()
          if next_w <= 0L || next_w > limits.max_width.to_int64() {
            raise CorruptContainer("invalid JBIG2 symbol width")
          }
          sym_width = next_w.to_int()
          let pixels = sym_width.to_int64() * hc_height.to_int64()
          let bytes = (sym_width.to_int64() + 7L) / 8L * hc_height.to_int64()
          if pixels > budget.symbol_pixels || bytes > budget.symbol_bytes {
            raise LimitExceeded("JBIG2 symbol dictionary size")
          }
          budget.symbol_pixels -= pixels
          budget.symbol_bytes -= bytes
          let sym = decode_generic_region_mq_with(
            mq, gb_contexts, sym_width, hc_height, sdtemplate, false, at, limits,
          )
          new_syms.push(sym)
        }
      }
    }
    if new_syms.length() == first_symbol {
      raise CorruptContainer("empty JBIG2 height class")
    }
  }
  let all_syms : Array[Jbig2Bitmap] = []
  for s in imported_syms {
    all_syms.push(s)
  }
  for s in new_syms {
    all_syms.push(s)
  }
  let exported : Array[Jbig2Bitmap] = []
  let mut ex_flag = false
  let mut idx = 0
  while idx < all_syms.length() {
    let run = match iaex.decode(mq) {
      Some(v) => v
      None => raise CorruptContainer("unexpected OOB in JBIG2 IAEX")
    }
    if run < 0 || idx.to_int64() + run.to_int64() > all_syms.length().to_int64() {
      raise CorruptContainer("JBIG2 IAEX run out of range")
    }
    if ex_flag {
      for k in 0..<run {
        exported.push(all_syms[idx + k])
      }
    }
    idx += run
    ex_flag = !ex_flag
  }
  if exported.length().to_int64() != num_ex_syms {
    raise CorruptContainer("JBIG2 exported symbol count mismatch")
  }
  exported
}

///|
fn jbig2_ceil_log2(n : Int32) -> Int32 {
  if n <= 1 {
    return 0
  }
  let mut bits = 0
  let mut v = n - 1
  while v > 0 {
    bits += 1
    v = v >> 1
  }
  bits
}

///|
/// Decode a JBIG2 Text Region segment payload (types 4, 6, 7).
fn decode_jbig2_text_region(
  seg : Bytes,
  budget : Jbig2Budget,
  syms : Array[Jbig2Bitmap],
  limits : Limits,
) -> (Jbig2Bitmap, Int32, Int32, Int32) raise CodecError {
  if seg.length() < 23 {
    raise CorruptContainer("truncated JBIG2 text region header")
  }
  let width = jbig2_u32_be(seg, 0)
  let height = jbig2_u32_be(seg, 4)
  let x = jbig2_u32_be(seg, 8)
  let y = jbig2_u32_be(seg, 12)
  let ext_comb_op = jbig2_region_operator(seg[16])
  if width <= 0L || height <= 0L {
    raise CorruptContainer("invalid JBIG2 text region dimensions")
  }
  if width > limits.max_width.to_int64() ||
    height > limits.max_height.to_int64() {
    raise LimitExceeded("JBIG2 text region dimensions")
  }
  if x > 2147483647L || y > 2147483647L {
    raise LimitExceeded("JBIG2 text region offset")
  }
  let flags = jbig2_u16_be(seg, 17)
  let sbhuff = (flags & 1) != 0
  let sbrefine = (flags & 2) != 0
  let log_sb_strips = (flags >> 2) & 3
  let sb_strips = 1 << log_sb_strips
  let ref_corner = (flags >> 4) & 3
  let transposed = (flags & 0x0040) != 0
  let sb_comb_op = (flags >> 7) & 3
  let sb_def_pixel = (flags >> 9) & 1
  let raw_ds_offset = (flags >> 10) & 0x1F
  let sb_ds_offset = if raw_ds_offset >= 16 {
    raw_ds_offset - 32
  } else {
    raw_ds_offset
  }
  if sbhuff {
    raise Unsupported("JBIG2 Huffman text region")
  }
  if sbrefine {
    raise Unsupported("JBIG2 text region refinement")
  }
  let num_instances = jbig2_u32_be(seg, 19)
  if num_instances > 1000000L {
    raise LimitExceeded("JBIG2 text region symbol instances")
  }
  if num_instances > 0L && syms.is_empty() {
    raise CorruptContainer("JBIG2 text region references no symbols")
  }
  let region = Jbig2Bitmap::new(
    width.to_int(),
    height.to_int(),
    sb_def_pixel,
    limits,
  )
  let mq = MqDecoder::new(seg, 23, budget)
  let iadt = Jbig2IntDecoder::new()
  let iafs = Jbig2IntDecoder::new()
  let iads = Jbig2IntDecoder::new()
  let iait = Jbig2IntDecoder::new()
  let sym_code_len = jbig2_ceil_log2(syms.length())
  let iaid = Jbig2IaidDecoder::new(sym_code_len, limits)
  let initial_t = match iadt.decode(mq) {
    Some(v) => v
    None => raise CorruptContainer("unexpected OOB in initial JBIG2 IADT")
  }
  let mut strip_t = -initial_t.to_int64() * sb_strips.to_int64()
  let mut first_s = 0L
  let mut instances = 0L
  while instances < num_instances {
    let dt = match iadt.decode(mq) {
      Some(v) => v
      None => raise CorruptContainer("unexpected OOB in JBIG2 IADT")
    }
    strip_t += dt.to_int64() * sb_strips.to_int64()
    let mut first_in_strip = true
    let mut cur_s = 0L
    while true {
      if first_in_strip {
        let dfs = match iafs.decode(mq) {
          Some(v) => v
          None => raise CorruptContainer("unexpected OOB in JBIG2 IAFS")
        }
        first_s += dfs.to_int64()
        cur_s = first_s
        first_in_strip = false
      } else {
        match iads.decode(mq) {
          None => break
          Some(ids) => cur_s += ids.to_int64() + sb_ds_offset.to_int64()
        }
      }
      if instances >= num_instances {
        raise CorruptContainer("JBIG2 text region exceeded SBNUMINSTANCES")
      }
      let cur_t = if sb_strips == 1 {
        0L
      } else {
        match iait.decode(mq) {
          Some(v) => v.to_int64()
          None => raise CorruptContainer("unexpected OOB in JBIG2 IAIT")
        }
      }
      if cur_t < 0L || cur_t >= sb_strips.to_int64() {
        raise CorruptContainer("JBIG2 symbol outside text strip")
      }
      let t = strip_t + cur_t
      let sym_id = iaid.decode(mq)
      if sym_id < 0 || sym_id >= syms.length() {
        raise CorruptContainer("JBIG2 text region symbol ID out of range")
      }
      let sym = syms[sym_id]
      let wi = sym.width.to_int64()
      let hi = sym.height.to_int64()
      if !transposed && (ref_corner == 2 || ref_corner == 3) {
        cur_s += wi - 1L
      } else if transposed && (ref_corner == 0 || ref_corner == 2) {
        cur_s += hi - 1L
      }
      let (px, py) = if !transposed {
        match ref_corner {
          0 => (cur_s, t - (hi - 1L)) // BOTTOMLEFT
          1 => (cur_s, t) // TOPLEFT
          2 => (cur_s - (wi - 1L), t - (hi - 1L)) // BOTTOMRIGHT
          _ => (cur_s - (wi - 1L), t) // TOPRIGHT
        }
      } else {
        match ref_corner {
          0 => (t, cur_s - (hi - 1L)) // BOTTOMLEFT
          1 => (t, cur_s) // TOPLEFT
          2 => (t - (wi - 1L), cur_s - (hi - 1L)) // BOTTOMRIGHT
          _ => (t - (wi - 1L), cur_s) // TOPRIGHT
        }
      }
      if px >= -2147483648L &&
        px <= 2147483647L &&
        py >= -2147483648L &&
        py <= 2147483647L {
        region.compose(sym, px.to_int(), py.to_int(), sb_comb_op, budget)
      }
      if !transposed && (ref_corner == 0 || ref_corner == 1) {
        cur_s += wi - 1L
      } else if transposed && (ref_corner == 1 || ref_corner == 3) {
        cur_s += hi - 1L
      }
      instances += 1L
    }
  }
  (region, x.to_int(), y.to_int(), ext_comb_op)
}
