///|
// Integer procedures have separate adaptive contexts but share one MQ
// stream. In Huffman mode only refinement bitmaps start a nested MQ stream.
priv enum SymbolStream {
  Arithmetic(MqDecoder, Jbig2IaidDecoder, Map[String, Jbig2IntDecoder])
  Prefix(BitReader, Map[String, Jbig2Huffman], Int32)
}

///|
fn symbol_stream(
  seg : Bytes,
  start : Int32,
  count : Int32,
  huffman : Bool,
  dictionary : Bool,
  flags : Int32,
  custom : Array[Jbig2Huffman],
  budget : Jbig2Budget,
  limits : Limits,
) -> SymbolStream raise CodecError {
  let bits = jbig2_ceil_log2(count)
  if !huffman {
    if !custom.is_empty() {
      raise CorruptContainer("unexpected JBIG2 custom table")
    }
    return Arithmetic(
      MqDecoder::new(seg, start, budget),
      Jbig2IaidDecoder::new(bits, limits),
      Map([]),
    )
  }
  let reader = BitReader::new(seg[start:].to_owned(), false, {
    ..limits,
    max_code_steps: budget.steps,
  })
  let tables : Map[String, Jbig2Huffman] = Map([])
  let mut next = 0
  fn select(
    name : String,
    selector : Int32,
    base : Int32,
  ) -> Unit raise CodecError {
    if selector == 3 {
      if next >= custom.length() {
        raise CorruptContainer("missing JBIG2 custom table")
      }
      let table = custom[next]
      if table.oob != (name == "DW" || name == "DS") {
        raise CorruptContainer("wrong JBIG2 table OOB flag")
      }
      next += 1
      tables[name] = table
    } else {
      if selector == 2 && name != "DS" && name != "DT" {
        raise CorruptContainer("reserved JBIG2 Huffman selector")
      }
      tables[name] = standard_huffman(base + selector)
    }
  }
  if dictionary {
    select("DH", (flags >> 2) & 3, 4)
    select("DW", (flags >> 4) & 3, 2)
    select("BMSIZE", ((flags >> 6) & 1) * 3, 1)
    select("AI", ((flags >> 7) & 1) * 3, 1)
    select("EX", 0, 1)
  } else {
    tables["ID"] = symbol_codes(reader, count)
  }
  // T.88 Table 17 fixes the coding tables for aggregate symbols.
  let text = if dictionary { 0x1540 } else { flags }
  select("FS", text & 3, 6)
  select("DS", (text >> 2) & 3, 8)
  select("DT", (text >> 4) & 3, 11)
  for i, name in ["RDW", "RDH", "RDX", "RDY"] {
    select(name, (text >> (6 + 2 * i)) & 3, 14)
  }
  select("RSIZE", ((text >> 14) & 1) * 3, 1)
  if next != custom.length() {
    raise CorruptContainer("unused JBIG2 custom table")
  }
  Prefix(reader, tables, if bits == 0 { 1 } else { bits })
}

///|
fn SymbolStream::read(
  self : SymbolStream,
  name : String,
  raw~ : Int32 = 0,
) -> Int32? raise CodecError {
  match self {
    Arithmetic(mq, iaid, decoders) => {
      if name == "ID" {
        return Some(iaid.decode(mq))
      }
      if !decoders.contains(name) {
        decoders[name] = Jbig2IntDecoder::new()
      }
      decoders[name].decode(mq)
    }
    Prefix(reader, tables, bits) => {
      if raw > 0 {
        return Some(reader.unsigned(raw).to_int())
      }
      if name == "ID" && !tables.contains(name) {
        return Some(reader.unsigned(bits).to_int())
      }
      guard tables.get(name) is Some(table) else {
        raise CorruptContainer("missing JBIG2 integer table")
      }
      table.decode(reader)
    }
  }
}

///|
fn SymbolStream::integer(
  self : SymbolStream,
  name : String,
  raw~ : Int32 = 0,
) -> Int32 raise CodecError {
  guard self.read(name, raw~) is Some(n) else {
    raise CorruptContainer("unexpected JBIG2 OOB")
  }
  n
}

///|
fn SymbolStream::finish(
  self : SymbolStream,
  budget : Jbig2Budget,
) -> Unit raise CodecError {
  if self is Prefix(reader, _, _) {
    if reader.offset > budget.steps {
      raise LimitExceeded("JBIG2 Huffman steps")
    }
    budget.steps -= reader.offset
  }
}

///|
fn BitReader::block(self : BitReader, size : Int32) -> Bytes raise CodecError {
  self.advance(padding(self.offset))
  let start = (self.offset >> 3).to_int()
  if size < 0 || size > self.data.length() - start {
    raise CorruptContainer("invalid JBIG2 bitmap size")
  }
  let end = start + size
  self.offset = end.to_int64() * 8L
  if self.offset > self.limit {
    raise LimitExceeded("JBIG2 bitmap steps")
  }
  self.data[start:end].to_owned()
}

///|
fn SymbolStream::refine(
  self : SymbolStream,
  reference : Jbig2Bitmap,
  width : Int32,
  height : Int32,
  dw : Int32,
  dh : Int32,
  t : RefinementTemplate,
  contexts : FixedArray[Int32],
  budget : Jbig2Budget,
  limits : Limits,
) -> Jbig2Bitmap raise CodecError {
  let dx = (dw.to_int64() >> 1) + self.integer("RDX").to_int64()
  let dy = (dh.to_int64() >> 1) + self.integer("RDY").to_int64()
  let mq = match self {
    Arithmetic(mq, _, _) => mq
    Prefix(reader, _, _) =>
      MqDecoder::new(reader.block(self.integer("RSIZE")), 0, budget)
  }
  budget.charge_pixels(width.to_int64() * height.to_int64())
  refine_bitmap(
    mq, contexts, t, false, reference, dx, dy, width, height, limits,
  )
}
