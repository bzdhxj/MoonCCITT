///|
test "bitstream checks both byte orders across byte boundaries" {
  for lsb in [false, true] {
    let writer = BitWriter::new(lsb, Limits::default())
    writer.put(0b1011001110, 10)
    let data = writer.finish()
    assert_eq(data, if lsb { b"\xcd\x01" } else { b"\xb3\x80" })
    let reader = BitReader::new(data, lsb, Limits::default())
    assert_eq(reader.peek(0, 5), Some(0b10110))
    for bit in [1, 0, 1, 1, 0, 0, 1, 1, 1, 0] {
      assert_eq(reader.bit(), bit)
    }
    reader.align()
    assert_eq(reader.offset, 16L)
  }
}

///|
test "bitstream EOF has the row and exact offset" {
  let reader = BitReader::new(b"", false, Limits::default())
  reader.next_row()
  let result = Ok(reader.bit()) catch { error => Err(error) }
  assert_true(result is Err(UnexpectedEof(0L, 1)))
}

///|
test "bitstream budget covers padding and final output bytes" {
  let limits = { ..Limits::default(), max_output_bytes: 1, max_code_steps: 9L, }
  let writer = BitWriter::new(false, limits)
  writer.put(0, 9)
  let result = Ok(writer.finish()) catch { error => Err(error) }
  assert_true(result is Err(LimitExceeded(_)))
  let reader = BitReader::new(b"\x00\x00", false, limits)
  reader.advance(9)
  let result = Ok(reader.align()) catch { error => Err(error) }
  assert_true(result is Err(LimitExceeded(_)))
}
