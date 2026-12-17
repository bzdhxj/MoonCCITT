///|
/// ITU-T T.88 Table E.1 MQ arithmetic coder probability estimation table.
let mq_qe : FixedArray[UInt32] = [
  0x5601U, 0x3401U, 0x1801U, 0x0AC1U, 0x0521U, 0x0221U, 0x5601U, 0x5401U, 0x4801U,
  0x3801U, 0x3001U, 0x2401U, 0x1C01U, 0x1601U, 0x5601U, 0x5401U, 0x5101U, 0x4801U,
  0x3801U, 0x3401U, 0x3001U, 0x2801U, 0x2401U, 0x2201U, 0x1C01U, 0x1801U, 0x1601U,
  0x1401U, 0x1201U, 0x1101U, 0x0AC1U, 0x09C1U, 0x08A1U, 0x0521U, 0x0441U, 0x02A1U,
  0x0221U, 0x0141U, 0x0111U, 0x0085U, 0x0049U, 0x0025U, 0x0015U, 0x0009U, 0x0005U,
  0x0001U, 0x5601U,
]

///|
let mq_nmps : FixedArray[Int32] = [
  1, 2, 3, 4, 5, 38, 7, 8, 9, 10, 11, 12, 13, 29, 15, 16, 17, 18, 19, 20, 21, 22,
  23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42,
  43, 44, 45, 45, 46,
]

///|
let mq_nlps : FixedArray[Int32] = [
  1, 6, 9, 12, 29, 33, 6, 14, 14, 14, 17, 18, 20, 21, 14, 14, 15, 16, 17, 18, 19,
  19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38,
  39, 40, 41, 42, 43, 46,
]

///|
let mq_switch : FixedArray[Bool] = [
  true, false, false, false, false, false, true, false, false, false, false, false,
  false, false, true, false, false, false, false, false, false, false, false, false,
  false, false, false, false, false, false, false, false, false, false, false, false,
  false, false, false, false, false, false, false, false, false, false, false,
]

///|
/// ITU-T T.88 Annex E MQ arithmetic decoder with bounded step accounting.
priv struct MqDecoder {
  data : Bytes
  end : Int32
  mut pos : Int32
  mut c : UInt32
  mut a : UInt32
  mut ct : Int32
  budget : Jbig2Budget
}

///|
fn MqDecoder::byte_at(self : MqDecoder, index : Int32) -> UInt32 {
  if index >= 0 && index < self.end {
    self.data[index].to_int().reinterpret_as_uint()
  } else {
    0xFFU
  }
}

///|
fn MqDecoder::bytein(self : MqDecoder) -> Unit {
  let b = self.byte_at(self.pos)
  if b == 0xFFU {
    let b1 = self.byte_at(self.pos + 1)
    if b1 > 0x8FU {
      self.c = self.c + 0xFF00U
      self.ct = 8
    } else {
      self.pos += 1
      self.c = self.c + (b1 << 9)
      self.ct = 7
    }
  } else {
    self.pos += 1
    let b1 = self.byte_at(self.pos)
    self.c = self.c + (b1 << 8)
    self.ct = 8
  }
}

///|
fn MqDecoder::new(
  data : Bytes,
  start : Int32,
  budget : Jbig2Budget,
) -> MqDecoder raise CodecError {
  let end = data.length()
  // Annex E permits virtual fill bits only after the arithmetic terminator.
  if end - start < 2 || data[end - 2] != b'\xff' || data[end - 1] != b'\xac' {
    raise CorruptContainer("missing JBIG2 MQ terminator")
  }
  let dec : MqDecoder = {
    data,
    end,
    pos: start,
    c: 0U,
    a: 0x8000U,
    ct: 0,
    budget,
  }
  dec.c = dec.byte_at(dec.pos) << 16
  dec.bytein()
  dec.c = dec.c << 7
  dec.ct = dec.ct - 7
  dec.a = 0x8000U
  dec
}

///|
fn MqDecoder::renorme(self : MqDecoder) -> Unit {
  while (self.a & 0x8000U) == 0U {
    if self.ct == 0 {
      self.bytein()
    }
    self.a = self.a << 1
    self.c = self.c << 1
    self.ct -= 1
  }
}

///|
fn MqDecoder::decode_bit(
  self : MqDecoder,
  contexts : FixedArray[Int32],
  index : Int32,
) -> Int32 raise CodecError {
  if self.budget.steps <= 0L {
    raise LimitExceeded("JBIG2 MQ decode steps")
  }
  self.budget.steps -= 1L
  let entry = contexts[index]
  let state = entry & 0x7F
  let mps = (entry >> 7) & 1
  let qe = mq_qe[state]
  self.a = self.a - qe
  if self.c >> 16 < qe {
    // LPS exchange
    let d = if self.a < qe {
      let next_state = mq_nmps[state]
      contexts[index] = (mps << 7) | next_state
      mps
    } else {
      let next_mps = if mq_switch[state] { 1 - mps } else { mps }
      let next_state = mq_nlps[state]
      contexts[index] = (next_mps << 7) | next_state
      1 - mps
    }
    self.a = qe
    self.renorme()
    d
  } else {
    self.c = self.c - (qe << 16)
    if (self.a & 0x8000U) == 0U {
      // MPS exchange
      let d = if self.a < qe {
        let next_mps = if mq_switch[state] { 1 - mps } else { mps }
        let next_state = mq_nlps[state]
        contexts[index] = (next_mps << 7) | next_state
        1 - mps
      } else {
        let next_state = mq_nmps[state]
        contexts[index] = (mps << 7) | next_state
        mps
      }
      self.renorme()
      d
    } else {
      mps
    }
  }
}

///|
/// ITU-T T.88 Annex A arithmetic integer decoding procedure.
priv struct Jbig2IntDecoder {
  contexts : FixedArray[Int32]
}

///|
fn Jbig2IntDecoder::new() -> Jbig2IntDecoder {
  { contexts: FixedArray::make(512, 0), }
}

///|
fn Jbig2IntDecoder::decode_bits(
  self : Jbig2IntDecoder,
  mq : MqDecoder,
  prev : Int32,
  count : Int32,
) -> (Int32, Int64) raise CodecError {
  let mut p = prev
  let mut v = 0L
  for _ in 0..<count {
    let bit = mq.decode_bit(self.contexts, p)
    p = if p < 256 { (p << 1) | bit } else { (((p << 1) | bit) & 511) | 256 }
    v = (v << 1) | bit.to_int64()
  }
  (p, v)
}

///|
/// Decode a signed integer; returns `None` for OOB (S=1, V=0).
fn Jbig2IntDecoder::decode(
  self : Jbig2IntDecoder,
  mq : MqDecoder,
) -> Int32? raise CodecError {
  let mut prev = 1
  let s = mq.decode_bit(self.contexts, prev)
  prev = (prev << 1) | s
  let b1 = mq.decode_bit(self.contexts, prev)
  prev = (prev << 1) | b1
  let v : Int64 = if b1 == 0 {
    let (_, bits) = self.decode_bits(mq, prev, 2)
    bits
  } else {
    let b2 = mq.decode_bit(self.contexts, prev)
    prev = (prev << 1) | b2
    if b2 == 0 {
      let (_, bits) = self.decode_bits(mq, prev, 4)
      bits + 4L
    } else {
      let b3 = mq.decode_bit(self.contexts, prev)
      prev = (prev << 1) | b3
      if b3 == 0 {
        let (_, bits) = self.decode_bits(mq, prev, 6)
        bits + 20L
      } else {
        let b4 = mq.decode_bit(self.contexts, prev)
        prev = (prev << 1) | b4
        if b4 == 0 {
          let (_, bits) = self.decode_bits(mq, prev, 8)
          bits + 84L
        } else {
          let b5 = mq.decode_bit(self.contexts, prev)
          prev = (prev << 1) | b5
          if b5 == 0 {
            let (_, bits) = self.decode_bits(mq, prev, 12)
            bits + 340L
          } else {
            let (_, bits) = self.decode_bits(mq, prev, 32)
            bits + 4436L
          }
        }
      }
    }
  }
  if s == 0 {
    if v > 2147483647L {
      raise CorruptContainer("JBIG2 integer overflow")
    }
    Some(v.to_int())
  } else if v == 0L {
    None
  } else {
    let neg = -v
    if neg < -2147483648L {
      raise CorruptContainer("JBIG2 integer underflow")
    }
    Some(neg.to_int())
  }
}

///|
/// ITU-T T.88 Annex A.3 IAID symbol ID arithmetic decoder.
priv struct Jbig2IaidDecoder {
  code_len : Int32
  contexts : FixedArray[Int32]
}

///|
fn Jbig2IaidDecoder::new(
  code_len : Int32,
  limits : Limits,
) -> Jbig2IaidDecoder raise CodecError {
  if code_len < 0 || code_len > 20 {
    raise LimitExceeded("JBIG2 IAID code length")
  }
  let size = 1 << code_len
  if size > limits.max_output_bytes {
    raise LimitExceeded("JBIG2 IAID context table")
  }
  { code_len, contexts: FixedArray::make(size, 0), }
}

///|
fn Jbig2IaidDecoder::decode(
  self : Jbig2IaidDecoder,
  mq : MqDecoder,
) -> Int32 raise CodecError {
  let mut prev = 1
  for _ in 0..<self.code_len {
    let bit = mq.decode_bit(self.contexts, prev)
    prev = (prev << 1) | bit
  }
  prev - (1 << self.code_len)
}
