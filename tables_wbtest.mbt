///|
test "T.4 Huffman tables have every terminating and makeup code" {
  for book in [white_codes, black_codes] {
    assert_eq(book.words.length(), 104)
    for index in 0..<book.words.length() {
      let (value, length) = book.words[index]
      let writer = BitWriter::new(false, Limits::default())
      writer.put(value, length)
      let reader = BitReader::new(writer.finish(), false, Limits::default())
      assert_eq(read_prefix(reader, book), index)
      assert_eq(reader.offset, length.to_int64())
    }
  }
}

///|
test "T.4 codes match known terminating and extended values" {
  assert_eq(white_codes.words[0], (0b00110101, 8))
  assert_eq(black_codes.words[60], (0b000000101100, 12))
  assert_eq(white_codes.words[103], (0b000000011111, 12))
}
