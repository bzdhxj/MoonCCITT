///|
// T.88 Annex B canonical prefix tree, stored by depth. Each level has
// contiguous leaf codes starting at first, in table line order.
priv struct Jbig2Huffman {
  levels : Array[(Int64, Array[(Int32, Int32)])]
  oob : Bool
}

///|
fn make_huffman(
  lines : Array[(Int32, Int32, Int32)],
) -> Jbig2Huffman raise CodecError {
  let buckets : Array[Array[(Int32, Int32)]] = []
  let mut oob = false
  for line in lines {
    let (depth, bits, base) = line
    if depth == 0 {
      continue
    }
    if depth > 32 {
      raise CorruptContainer("JBIG2 Huffman prefix length")
    }
    while buckets.length() < depth {
      buckets.push([])
    }
    if bits == -1 {
      oob = true
    }
    buckets[depth - 1].push((bits, base))
  }
  if buckets.is_empty() {
    raise CorruptContainer("empty JBIG2 Huffman table")
  }
  let levels = []
  let mut first = 0L
  for depth, group in buckets {
    levels.push((first, group))
    let next = first + group.length().to_int64()
    if next > 1L << (depth + 1) {
      raise CorruptContainer("oversubscribed JBIG2 Huffman prefix")
    }
    first = next << 1
  }
  { levels, oob, }
}

///|
fn BitReader::unsigned(
  self : BitReader,
  count : Int32,
) -> Int64 raise CodecError {
  let mut value = 0L
  for _ in 0..<count {
    value = (value << 1) | self.bit().to_int64()
  }
  value
}

///|
fn Jbig2Huffman::decode(
  self : Jbig2Huffman,
  reader : BitReader,
) -> Int32? raise CodecError {
  let mut code = 0L
  for level in self.levels {
    let (first, group) = level
    code = (code << 1) | reader.bit().to_int64()
    let i = code - first
    if i >= 0L && i < group.length().to_int64() {
      let (bits, base) = group[i.to_int()]
      if bits == -1 {
        return None
      }
      let delta = if bits == -32 {
        -reader.unsigned(32)
      } else {
        reader.unsigned(bits)
      }
      let value = base.to_int64() + delta
      if value < -2147483648L || value > 2147483647L {
        raise CorruptContainer("JBIG2 Huffman integer overflow")
      }
      return Some(value.to_int())
    }
  }
  raise CorruptContainer("unknown JBIG2 Huffman prefix")
}

///|
fn custom_huffman(
  seg : Bytes,
  budget : Jbig2Budget,
  limits : Limits,
) -> Jbig2Huffman raise CodecError {
  if seg.length() < 10 {
    raise CorruptContainer("truncated JBIG2 table")
  }
  let flags = seg[0].to_int()
  let low = jbig2_u32_be(seg, 1).to_int().to_int64()
  let high = jbig2_u32_be(seg, 5).to_int().to_int64()
  if flags >= 128 || low >= high {
    raise CorruptContainer("invalid JBIG2 table bounds or flags")
  }
  let ps = ((flags >> 1) & 7) + 1
  let rs = ((flags >> 4) & 7) + 1
  let reader = BitReader::new(seg[9:].to_owned(), false, {
    ..limits,
    max_code_steps: budget.steps,
  })
  let lines = []
  let mut base = low
  while base < high {
    if lines.length() >= 65536 {
      raise LimitExceeded("JBIG2 Huffman lines")
    }
    let depth = reader.unsigned(ps).to_int()
    let bits = reader.unsigned(rs).to_int()
    if bits > 32 {
      raise CorruptContainer("invalid JBIG2 Huffman range")
    }
    lines.push((depth, bits, base.to_int()))
    base += 1L << bits
  }
  let lower = reader.unsigned(ps).to_int()
  if lower != 0 && low == -2147483648L {
    raise CorruptContainer("JBIG2 lower range overflow")
  }
  lines.push((lower, -32, (low - 1L).to_int()))
  lines.push((reader.unsigned(ps).to_int(), 32, high.to_int()))
  if (flags & 1) != 0 {
    let depth = reader.unsigned(ps).to_int()
    if depth == 0 {
      raise CorruptContainer("missing JBIG2 OOB prefix")
    }
    lines.push((depth, -1, 0))
  }
  if reader.end() - reader.offset >= 8L {
    raise CorruptContainer("trailing JBIG2 table data")
  }
  budget.steps -= reader.offset
  let count = lines.length().to_int64()
  if count > budget.exports {
    raise LimitExceeded("JBIG2 retained Huffman lines")
  }
  budget.exports -= count
  make_huffman(lines)
}

///|
fn symbol_codes(
  reader : BitReader,
  count : Int32,
) -> Jbig2Huffman raise CodecError {
  let runs = []
  for i in 0..<35 {
    runs.push((reader.unsigned(4).to_int(), 0, i))
  }
  let codes = make_huffman(runs)
  let lines = []
  let mut length = 0
  while lines.length() < count {
    guard codes.decode(reader) is Some(run) else {
      raise CorruptContainer("invalid JBIG2 run")
    }
    let repeat = match run {
      32 => {
        if lines.is_empty() {
          raise CorruptContainer("no previous symbol code")
        }
        reader.unsigned(2).to_int() + 3
      }
      33 => {
        length = 0
        reader.unsigned(3).to_int() + 3
      }
      34 => {
        length = 0
        reader.unsigned(7).to_int() + 11
      }
      _ => {
        length = run
        1
      }
    }
    if repeat > count - lines.length() {
      raise CorruptContainer("JBIG2 symbol code run overflow")
    }
    for _ in 0..<repeat {
      lines.push((length, 0, lines.length()))
    }
  }
  reader.advance(padding(reader.offset))
  make_huffman(lines)
}

///|
// (prefix length, suffix length, base). -32 subtracts the suffix,
// -1 denotes OOB. Entries follow the normative order in T.88 Annex B.
fn standard_huffman(number : Int32) -> Jbig2Huffman raise CodecError {
  let lines = match number {
    1 => [(1, 4, 0), (2, 8, 16), (3, 16, 272), (3, 32, 65808)]
    2 =>
      [
        (1, 0, 0),
        (2, 0, 1),
        (3, 0, 2),
        (4, 3, 3),
        (5, 6, 11),
        (6, 32, 75),
        (6, -1, 0),
      ]
    3 =>
      [
        (8, 8, -256),
        (1, 0, 0),
        (2, 0, 1),
        (3, 0, 2),
        (4, 3, 3),
        (5, 6, 11),
        (8, -32, -257),
        (7, 32, 75),
        (6, -1, 0),
      ]
    4 => [(1, 0, 1), (2, 0, 2), (3, 0, 3), (4, 3, 4), (5, 6, 12), (5, 32, 76)]
    5 =>
      [
        (7, 8, -255),
        (1, 0, 1),
        (2, 0, 2),
        (3, 0, 3),
        (4, 3, 4),
        (5, 6, 12),
        (7, -32, -256),
        (6, 32, 76),
      ]
    6 =>
      [
        (5, 10, -2048),
        (4, 9, -1024),
        (4, 8, -512),
        (4, 7, -256),
        (5, 6, -128),
        (5, 5, -64),
        (4, 5, -32),
        (2, 7, 0),
        (3, 7, 128),
        (3, 8, 256),
        (4, 9, 512),
        (4, 10, 1024),
        (6, -32, -2049),
        (6, 32, 2048),
      ]
    7 =>
      [
        (4, 9, -1024),
        (3, 8, -512),
        (4, 7, -256),
        (5, 6, -128),
        (5, 5, -64),
        (4, 5, -32),
        (4, 5, 0),
        (5, 5, 32),
        (5, 6, 64),
        (4, 7, 128),
        (3, 8, 256),
        (3, 9, 512),
        (3, 10, 1024),
        (5, -32, -1025),
        (5, 32, 2048),
      ]
    8 =>
      [
        (8, 3, -15),
        (9, 1, -7),
        (8, 1, -5),
        (9, 0, -3),
        (7, 0, -2),
        (4, 0, -1),
        (2, 1, 0),
        (5, 0, 2),
        (6, 0, 3),
        (3, 4, 4),
        (6, 1, 20),
        (4, 4, 22),
        (4, 5, 38),
        (5, 6, 70),
        (5, 7, 134),
        (6, 7, 262),
        (7, 8, 390),
        (6, 10, 646),
        (9, -32, -16),
        (9, 32, 1670),
        (2, -1, 0),
      ]
    9 =>
      [
        (8, 4, -31),
        (9, 2, -15),
        (8, 2, -11),
        (9, 1, -7),
        (7, 1, -5),
        (4, 1, -3),
        (3, 1, -1),
        (3, 1, 1),
        (5, 1, 3),
        (6, 1, 5),
        (3, 5, 7),
        (6, 2, 39),
        (4, 5, 43),
        (4, 6, 75),
        (5, 7, 139),
        (5, 8, 267),
        (6, 8, 523),
        (7, 9, 779),
        (6, 11, 1291),
        (9, -32, -32),
        (9, 32, 3339),
        (2, -1, 0),
      ]
    10 =>
      [
        (7, 4, -21),
        (8, 0, -5),
        (7, 0, -4),
        (5, 0, -3),
        (2, 2, -2),
        (5, 0, 2),
        (6, 0, 3),
        (7, 0, 4),
        (8, 0, 5),
        (2, 6, 6),
        (5, 5, 70),
        (6, 5, 102),
        (6, 6, 134),
        (6, 7, 198),
        (6, 8, 326),
        (6, 9, 582),
        (6, 10, 1094),
        (7, 11, 2118),
        (8, -32, -22),
        (8, 32, 4166),
        (2, -1, 0),
      ]
    11 =>
      [
        (1, 0, 1),
        (2, 1, 2),
        (4, 0, 4),
        (4, 1, 5),
        (5, 1, 7),
        (5, 2, 9),
        (6, 2, 13),
        (7, 2, 17),
        (7, 3, 21),
        (7, 4, 29),
        (7, 5, 45),
        (7, 6, 77),
        (7, 32, 141),
      ]
    12 =>
      [
        (1, 0, 1),
        (2, 0, 2),
        (3, 1, 3),
        (5, 0, 5),
        (5, 1, 6),
        (6, 1, 8),
        (7, 0, 10),
        (7, 1, 11),
        (7, 2, 13),
        (7, 3, 17),
        (7, 4, 25),
        (8, 5, 41),
        (8, 32, 73),
      ]
    13 =>
      [
        (1, 0, 1),
        (3, 0, 2),
        (4, 0, 3),
        (5, 0, 4),
        (4, 1, 5),
        (3, 3, 7),
        (6, 1, 15),
        (6, 2, 17),
        (6, 3, 21),
        (6, 4, 29),
        (6, 5, 45),
        (7, 6, 77),
        (7, 32, 141),
      ]
    14 => [(3, 0, -2), (3, 0, -1), (1, 0, 0), (3, 0, 1), (3, 0, 2)]
    15 =>
      [
        (7, 4, -24),
        (6, 2, -8),
        (5, 1, -4),
        (4, 0, -2),
        (3, 0, -1),
        (1, 0, 0),
        (3, 0, 1),
        (4, 0, 2),
        (5, 1, 3),
        (6, 2, 5),
        (7, 4, 9),
        (7, -32, -25),
        (7, 32, 25),
      ]
    _ => raise CorruptContainer("unknown JBIG2 Huffman table")
  }
  make_huffman(lines)
}
