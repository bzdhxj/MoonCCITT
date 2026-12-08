///|
priv struct BitReader {
  data : Bytes
  lsb : Bool
  limit : Int64
  mut offset : Int64
  mut row : Int32
}

///|
fn BitReader::new(
  data : Bytes,
  lsb : Bool,
  limits : Limits,
) -> BitReader raise CodecError {
  if data.length() > limits.max_input_bytes {
    raise LimitExceeded("input bytes")
  }
  { data, lsb, limit: limits.max_code_steps, offset: 0L, row: 0, }
}

///|
fn BitReader::next_row(self : BitReader) -> Unit {
  self.row += 1
}

///|
fn bit_shift(lsb : Bool, position : Int32) -> Int32 {
  if lsb {
    position
  } else {
    7 - position
  }
}

///|
fn BitReader::at(self : BitReader, offset : Int64) -> Int32 {
  let index = (offset >> 3).to_int()
  let shift = bit_shift(self.lsb, (offset & 7L).to_int())
  (self.data[index].to_int() >> shift) & 1
}

///|
fn BitReader::end(self : BitReader) -> Int64 {
  self.data.length().to_int64() * 8L
}

///|
fn BitReader::peek(self : BitReader, skip : Int32, count : Int32) -> Int32? {
  let start = self.offset + skip.to_int64()
  if start + count.to_int64() > self.end() {
    return None
  }
  let mut value = 0
  for index in 0..<count {
    value = (value << 1) | self.at(start + index.to_int64())
  }
  Some(value)
}

///|
fn BitReader::advance(self : BitReader, count : Int32) -> Unit raise CodecError {
  let next = self.offset + count.to_int64()
  if next > self.end() {
    raise UnexpectedEof(self.end(), self.row)
  }
  if next > self.limit {
    raise LimitExceeded("coded bit steps")
  }
  self.offset = next
}

///|
fn BitReader::bit(self : BitReader) -> Int32 raise CodecError {
  let current = self.offset
  self.advance(1)
  self.at(current)
}

///|
fn padding(offset : Int64) -> Int32 {
  (-offset & 7L).to_int()
}

///|
fn BitReader::align(self : BitReader) -> Unit raise CodecError {
  let count = padding(self.offset)
  if self.peek(0, count) is Some(value) && value != 0 {
    raise InvalidCodeword(self.offset, self.row)
  }
  self.advance(count)
}

///|
priv struct BitWriter {
  bytes : @buffer.Buffer
  lsb : Bool
  limits : Limits
  mut pending : Int32
  mut offset : Int64
}

///|
fn BitWriter::new(lsb : Bool, limits : Limits) -> BitWriter {
  { bytes: @buffer.new(), lsb, limits, pending: 0, offset: 0L, }
}

///|
fn BitWriter::flush(self : BitWriter) -> Unit raise CodecError {
  if self.bytes.length() >= self.limits.max_output_bytes {
    raise LimitExceeded("encoded bytes")
  }
  self.bytes.write_byte(self.pending.to_byte())
  self.pending = 0
}

///|
fn BitWriter::put(
  self : BitWriter,
  value : Int32,
  count : Int32,
) -> Unit raise CodecError {
  if self.offset + count.to_int64() > self.limits.max_code_steps {
    raise LimitExceeded("coded bit steps")
  }
  for remaining = count; remaining > 0; remaining = remaining - 1 {
    let bit = (value >> (remaining - 1)) & 1
    let shift = bit_shift(self.lsb, (self.offset & 7L).to_int())
    self.pending = self.pending | (bit << shift)
    self.offset += 1L
    if (self.offset & 7L) == 0L {
      self.flush()
    }
  }
}

///|
fn BitWriter::align(self : BitWriter) -> Unit raise CodecError {
  self.put(0, padding(self.offset))
}

///|
fn BitWriter::finish(self : BitWriter) -> Bytes raise CodecError {
  if (self.offset & 7L) != 0L {
    self.flush()
  }
  self.bytes.to_bytes()
}
