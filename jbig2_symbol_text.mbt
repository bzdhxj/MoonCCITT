///|
priv struct BitmapContexts {
  mode : Int32
  at : Bytes
  generic : FixedArray[Int32]
  refinement : FixedArray[Int32]
}

///|
fn Jbig2DecoderState::decode_dictionary(
  self : Jbig2DecoderState,
  header : Jbig2SegmentHeader,
  seg : Bytes,
  limits : Limits,
) -> Array[Jbig2Bitmap] raise CodecError {
  let (symbols, custom, previous) = self.import_symbols(header)
  if seg.length() < 10 {
    raise CorruptContainer("truncated JBIG2 symbol dictionary header")
  }
  let budget = self.budget
  let flags = jbig2_u16_be(seg, 0)
  let huffman = (flags & 1) != 0
  let aggregate = (flags & 2) != 0
  let template = (flags >> 10) & 3
  let compact = (flags & 4096) != 0
  if flags >= 8192 ||
    (!huffman && (flags & 252) != 0) ||
    (huffman && template != 0) ||
    (
      !aggregate &&
      (compact || (flags & 128) != 0 || (huffman && (flags & 768) != 0))
    ) {
    raise CorruptContainer("invalid JBIG2 dictionary flags")
  }
  let count = if huffman { 0 } else if template == 0 { 4 } else { 1 }
  let mut pos = 2 + count * 2
  let at = []
  if pos > seg.length() - 8 {
    raise CorruptContainer("truncated JBIG2 dictionary AT")
  }
  for i in 0..<count {
    at.push(
      jbig2_template_pixel(jbig2_i8(seg[2 + 2 * i]), jbig2_i8(seg[3 + 2 * i])),
    )
  }
  let t = refinement_template(seg, pos, !aggregate || compact)
  if !t.compact {
    pos += 4
  }
  if pos > seg.length() - 8 {
    raise CorruptContainer("missing JBIG2 symbol counts")
  }
  let exported_count = jbig2_u32_be(seg, pos)
  let new_count = jbig2_u32_be(seg, pos + 4)
  let total = new_count + symbols.length().to_int64()
  if total > 65536L || exported_count > budget.exports || exported_count > total {
    raise LimitExceeded("JBIG2 symbol dictionary symbol count")
  }
  budget.exports -= exported_count
  let stream = symbol_stream(
    seg,
    pos + 8,
    total.to_int(),
    huffman,
    true,
    flags,
    custom,
    budget,
    limits,
  )
  let mode = flags & 0x1C03
  let offsets = seg[2:pos].to_owned()
  let generic_size = if huffman || aggregate {
    0
  } else {
    jbig2_gb_context_size(template)
  }
  let refine_size = if !aggregate { 0 } else if compact { 1024 } else { 8192 }
  if (flags & 512) != 0 {
    let bytes = (generic_size + refine_size).to_int64() * 4L
    if bytes > budget.symbol_bytes {
      raise LimitExceeded("retained JBIG2 coding contexts")
    }
    budget.symbol_bytes -= bytes
  }
  let contexts : BitmapContexts = if (flags & 256) != 0 {
    guard previous is Some(id) &&
      self.contexts.get(id) is Some(old) &&
      old.mode == mode &&
      old.at == offsets else {
      raise CorruptContainer("incompatible JBIG2 coding contexts")
    }
    {
      mode,
      at: offsets,
      generic: old.generic.copy(),
      refinement: old.refinement.copy(),
    }
  } else {
    {
      mode,
      at: offsets,
      generic: FixedArray::make(generic_size, 0),
      refinement: FixedArray::make(refine_size, 0),
    }
  }
  let mut height = 0L
  while symbols.length() < total.to_int() {
    height += stream.integer("DH").to_int64()
    if height <= 0L || height > limits.max_height.to_int64() {
      raise CorruptContainer("invalid JBIG2 symbol height")
    }
    let h = height.to_int()
    let mut width = 0L
    let mut combined = 0L
    let widths : Array[Int32] = []
    let start = symbols.length()
    while stream.read("DW") is Some(dw) {
      if start + widths.length() >= total.to_int() {
        raise CorruptContainer("exceeded SDNUMNEWSYMS")
      }
      width += dw.to_int64()
      if width <= 0L || width > limits.max_width.to_int64() {
        raise CorruptContainer("invalid JBIG2 symbol width")
      }
      let w = width.to_int()
      budget.reserve_bitmap(w, h)
      widths.push(w)
      combined += width
      if aggregate {
        let n = stream.integer("AI")
        if n <= 0 || n > 1000000 {
          raise CorruptContainer("invalid JBIG2 aggregate size")
        }
        if n == 1 {
          let id = stream.integer("ID")
          if id < 0 || id >= symbols.length() {
            raise CorruptContainer("invalid refinement symbol ID")
          }
          symbols.push(
            stream.refine(
              symbols[id],
              w,
              h,
              0,
              0,
              t,
              contexts.refinement,
              budget,
              limits,
            ),
          )
        } else {
          symbols.push(
            decode_instances(
              stream,
              symbols,
              w,
              h,
              0x12,
              n.to_int64(),
              t,
              contexts.refinement,
              budget,
              limits,
            ),
          )
        }
      } else if stream is Arithmetic(mq, _, _) {
        symbols.push(
          decode_generic_region_mq_with(
            mq,
            contexts.generic,
            w,
            h,
            template,
            false,
            at,
            limits,
          ),
        )
      }
    }
    if widths.is_empty() {
      raise CorruptContainer("empty JBIG2 height class")
    }
    if !aggregate && stream is Prefix(reader, _, _) {
      if combined > limits.max_width.to_int64() {
        raise LimitExceeded("JBIG2 collective width")
      }
      let size = stream.integer("BMSIZE")
      let w = combined.to_int()
      let stride = checked_stride(w, h, limits)
      budget.charge_pixels(combined * height)
      let collective = if size == 0 {
        Jbig2Bitmap::from_bitimage({
          width: w,
          height: h,
          data: reader.block(stride * h),
        })
      } else {
        jbig2_mmr(reader.block(size), w, h, budget, limits).0
      }
      let mut x = 0
      for sw in widths {
        symbols.push(collective.crop(x, 0, sw, h, limits))
        x += sw
      }
    }
  }
  let exported = []
  let mut export_run = false
  let mut idx = 0
  let mut previous_zero = false
  while idx < symbols.length() {
    let run = stream.integer("EX")
    if run < 0 || run > symbols.length() - idx || (previous_zero && run == 0) {
      raise CorruptContainer("invalid JBIG2 export run")
    }
    previous_zero = run == 0
    if export_run {
      for k in 0..<run {
        exported.push(symbols[idx + k])
      }
    }
    idx += run
    export_run = !export_run
  }
  if exported.length().to_int64() != exported_count {
    raise CorruptContainer("JBIG2 exported symbol count mismatch")
  }
  stream.finish(budget)
  if (flags & 512) != 0 {
    self.contexts[header.number] = contexts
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
fn decode_jbig2_text_region(
  seg : Bytes,
  budget : Jbig2Budget,
  syms : Array[Jbig2Bitmap],
  custom : Array[Jbig2Huffman],
  limits : Limits,
) -> (Jbig2Bitmap, Int32, Int32, Int32) raise CodecError {
  if seg.length() < 23 {
    raise CorruptContainer("truncated JBIG2 text header")
  }
  let (w, h, x, y, op) = jbig2_region_header(seg, limits)
  let flags = jbig2_u16_be(seg, 17)
  let huffman = (flags & 1) != 0
  let refine = (flags & 2) != 0
  let selectors = if huffman { jbig2_u16_be(seg, 19) } else { 0 }
  if selectors >= 32768 || (!refine && selectors >= 64) {
    raise CorruptContainer("invalid JBIG2 text selectors")
  }
  let mut pos = if huffman { 21 } else { 19 }
  let t = refinement_template(seg, pos, !refine || (flags & 32768) != 0)
  if !t.compact {
    pos += 4
  }
  if pos > seg.length() - 4 {
    raise CorruptContainer("missing JBIG2 instance count")
  }
  let n = jbig2_u32_be(seg, pos)
  if n > 1000000L {
    raise LimitExceeded("JBIG2 text region symbol instances")
  }
  if n > 0L && syms.is_empty() {
    raise CorruptContainer("JBIG2 text region references no symbols")
  }
  let stream = symbol_stream(
    seg,
    pos + 4,
    syms.length(),
    huffman,
    false,
    selectors,
    custom,
    budget,
    limits,
  )
  let contexts = FixedArray::make(
    if !refine {
      0
    } else if t.compact {
      1024
    } else {
      8192
    },
    0,
  )
  let bitmap = decode_instances(
    stream, syms, w, h, flags, n, t, contexts, budget, limits,
  )
  stream.finish(budget)
  (bitmap, x, y, op)
}

///|
fn decode_instances(
  stream : SymbolStream,
  syms : Array[Jbig2Bitmap],
  width : Int32,
  height : Int32,
  flags : Int32,
  num_instances : Int64,
  template : RefinementTemplate,
  contexts : FixedArray[Int32],
  budget : Jbig2Budget,
  limits : Limits,
) -> Jbig2Bitmap raise CodecError {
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
  let region = Jbig2Bitmap::new(width, height, sb_def_pixel, limits)
  let initial_t = stream.integer("DT")
  let mut strip_t = -initial_t.to_int64() * sb_strips.to_int64()
  let mut first_s = 0L
  let mut instances = 0L
  while instances < num_instances {
    let dt = match stream.read("DT") {
      Some(v) => v
      None => raise CorruptContainer("unexpected OOB in JBIG2 IADT")
    }
    strip_t += dt.to_int64() * sb_strips.to_int64()
    let mut first_in_strip = true
    let mut cur_s = 0L
    while true {
      if first_in_strip {
        let dfs = match stream.read("FS") {
          Some(v) => v
          None => raise CorruptContainer("unexpected OOB in JBIG2 IAFS")
        }
        first_s += dfs.to_int64()
        cur_s = first_s
        first_in_strip = false
      } else {
        match stream.read("DS") {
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
        match stream.read("IT", raw=log_sb_strips) {
          Some(v) => v.to_int64()
          None => raise CorruptContainer("unexpected OOB in JBIG2 IAIT")
        }
      }
      if cur_t < 0L || cur_t >= sb_strips.to_int64() {
        raise CorruptContainer("JBIG2 symbol outside text strip")
      }
      let t = strip_t + cur_t
      let sym_id = stream.integer("ID")
      if sym_id < 0 || sym_id >= syms.length() {
        raise CorruptContainer("JBIG2 text region symbol ID out of range")
      }
      let base = syms[sym_id]
      let ri = if (flags & 2) != 0 { stream.integer("RI", raw=1) } else { 0 }
      let sym = match ri {
        0 => base
        1 => {
          let dw = stream.integer("RDW")
          let dh = stream.integer("RDH")
          let w = base.width.to_int64() + dw.to_int64()
          let h = base.height.to_int64() + dh.to_int64()
          if w <= 0L ||
            h <= 0L ||
            w > limits.max_width.to_int64() ||
            h > limits.max_height.to_int64() {
            raise CorruptContainer("invalid refined symbol dimensions")
          }
          stream.refine(
            base,
            w.to_int(),
            h.to_int(),
            dw,
            dh,
            template,
            contexts,
            budget,
            limits,
          )
        }
        _ => raise CorruptContainer("invalid JBIG2 refinement indicator")
      }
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
  region
}
