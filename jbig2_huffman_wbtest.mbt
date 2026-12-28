///|
test "JBIG2 B.1 explicit standard prefixes and suffixes" {
  let table = standard_huffman(1)
  let reader = BitReader::new(
    b"\x0c\x03\x80\x00\x78\x00\x00\x00\x08",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [Some(1), Some(17), Some(273), Some(65809)]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.2 explicit standard prefixes and suffixes" {
  let table = standard_huffman(2)
  let reader = BitReader::new(
    b"\x5b\x8f\x81\xf8\x00\x00\x00\x07\xf0",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [
    Some(0),
    Some(1),
    Some(2),
    Some(4),
    Some(12),
    Some(76),
    None,
  ]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.3 explicit standard prefixes and suffixes" {
  let table = standard_huffman(3)
  let reader = BitReader::new(
    b"\xfe\x01\x5b\x8f\x81\xff\x00\x00\x00\x01\xfc\x00\x00\x00\x03\xf0",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [
    Some(-255),
    Some(0),
    Some(1),
    Some(2),
    Some(4),
    Some(12),
    Some(-258),
    Some(76),
    None,
  ]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.4 explicit standard prefixes and suffixes" {
  let table = standard_huffman(4)
  let reader = BitReader::new(
    b"\x5b\x8f\x81\xf8\x00\x00\x00\x08",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [
    Some(1),
    Some(2),
    Some(3),
    Some(5),
    Some(13),
    Some(77),
  ]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.5 explicit standard prefixes and suffixes" {
  let table = standard_huffman(5)
  let reader = BitReader::new(
    b"\xfc\x02\xb7\x1f\x03\xfc\x00\x00\x00\x07\xe0\x00\x00\x00\x10",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [
    Some(-254),
    Some(1),
    Some(2),
    Some(3),
    Some(5),
    Some(13),
    Some(-257),
    Some(77),
  ]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.6 explicit standard prefixes and suffixes" {
  let table = standard_huffman(6)
  let reader = BitReader::new(
    b"\xe0\x03\x00\x19\x01\xa0\x3d\x07\xc1\xb0\x80\x50\x16\x03\x80\x1d\x00\x7e\x00\x00\x00\x01\xfc\x00\x00\x00\x04",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [
    Some(-2047),
    Some(-1023),
    Some(-511),
    Some(-255),
    Some(-127),
    Some(-63),
    Some(-31),
    Some(1),
    Some(129),
    Some(257),
    Some(513),
    Some(1025),
    Some(-2050),
    Some(2049),
  ]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.7 explicit standard prefixes and suffixes" {
  let table = standard_huffman(7)
  let reader = BitReader::new(
    b"\x80\x08\x01\x90\x3a\x07\x61\xa0\xd8\x78\x1e\x83\x80\x48\x0a\x00\xb0\x07\xc0\x00\x00\x00\x3f\x00\x00\x00\x01",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [
    Some(-1023),
    Some(-511),
    Some(-255),
    Some(-127),
    Some(-63),
    Some(-31),
    Some(1),
    Some(33),
    Some(65),
    Some(129),
    Some(257),
    Some(513),
    Some(1025),
    Some(-1026),
    Some(2049),
  ]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.8 explicit standard prefixes and suffixes" {
  let table = standard_huffman(8)
  let reader = BitReader::new(
    b"\xfc\x3f\xcf\xef\xfb\xf2\x8e\xba\x83\xde\xc7\x03\xb0\x78\x07\xc0\x3f\x40\x7d\x00\x7f\xc0\x00\x00\x00\x3f\xf0\x00\x00\x00\x14",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [
    Some(-14),
    Some(-6),
    Some(-4),
    Some(-3),
    Some(-2),
    Some(-1),
    Some(1),
    Some(2),
    Some(3),
    Some(5),
    Some(21),
    Some(23),
    Some(39),
    Some(71),
    Some(135),
    Some(263),
    Some(391),
    Some(647),
    Some(-17),
    Some(1671),
    None,
  ]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.9 explicit standard prefixes and suffixes" {
  let table = standard_huffman(9)
  let reader = BitReader::new(
    b"\xfc\x1f\xe3\xfa\xff\x7f\x35\x57\xd7\xac\x0f\x6d\x87\x01\xd8\x1e\x00\xf8\x03\xf4\x03\xe8\x01\xff\x00\x00\x00\x00\xff\xc0\x00\x00\x00\x40",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [
    Some(-30),
    Some(-14),
    Some(-10),
    Some(-6),
    Some(-4),
    Some(-2),
    Some(0),
    Some(2),
    Some(4),
    Some(6),
    Some(8),
    Some(40),
    Some(44),
    Some(76),
    Some(140),
    Some(268),
    Some(524),
    Some(780),
    Some(1292),
    Some(-33),
    Some(3340),
    None,
  ]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.10 explicit standard prefixes and suffixes" {
  let table = standard_huffman(10)
  let reader = BitReader::new(
    b"\xf4\x3f\x9e\xf0\x39\xdb\xe7\xea\x0e\x83\xb8\x78\x07\x90\x3d\x00\xf6\x01\xf0\x01\xfa\x00\x7f\x80\x00\x00\x00\x7f\xc0\x00\x00\x00\x60",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [
    Some(-20),
    Some(-5),
    Some(-4),
    Some(-3),
    Some(-1),
    Some(2),
    Some(3),
    Some(4),
    Some(5),
    Some(7),
    Some(71),
    Some(103),
    Some(135),
    Some(199),
    Some(327),
    Some(583),
    Some(1095),
    Some(2119),
    Some(-23),
    Some(4167),
    None,
  ]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.11 explicit standard prefixes and suffixes" {
  let table = standard_huffman(11)
  let reader = BitReader::new(
    b"\x5c\xdf\x3d\x7c\x7d\x3e\xcf\xc1\xfa\x1f\xc0\xff\x00\x00\x00\x01",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [
    Some(1),
    Some(3),
    Some(4),
    Some(6),
    Some(8),
    Some(10),
    Some(14),
    Some(18),
    Some(22),
    Some(30),
    Some(46),
    Some(78),
    Some(142),
  ]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.12 explicit standard prefixes and suffixes" {
  let table = standard_huffman(12)
  let reader = BitReader::new(
    b"\x5b\xce\xfc\xfa\xf7\xf8\xfd\x3f\x87\xf8\x3f\xe0\x00\x00\x00\x20",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [
    Some(1),
    Some(2),
    Some(4),
    Some(5),
    Some(7),
    Some(9),
    Some(10),
    Some(12),
    Some(14),
    Some(18),
    Some(26),
    Some(42),
    Some(74),
  ]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.13 explicit standard prefixes and suffixes" {
  let table = standard_huffman(13)
  let reader = BitReader::new(
    b"\x4c\xe6\xe9\xeb\xdb\xe1\xf4\x7e\x0f\xe0\x7f\x80\x00\x00\x00\x80",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [
    Some(1),
    Some(2),
    Some(3),
    Some(4),
    Some(6),
    Some(8),
    Some(16),
    Some(18),
    Some(22),
    Some(30),
    Some(46),
    Some(78),
    Some(142),
  ]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.14 explicit standard prefixes and suffixes" {
  let table = standard_huffman(14)
  let reader = BitReader::new(b"\x95\xb8", false, Limits::default())
  let expected : Array[Int32?] = [Some(-2), Some(-1), Some(0), Some(1), Some(2)]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}

///|
test "JBIG2 B.15 explicit standard prefixes and suffixes" {
  let table = standard_huffman(15)
  let reader = BitReader::new(
    b"\xf8\x3e\x3c\xe4\x5d\xef\xd7\xe8\xfe\x00\x00\x00\x01\xfe\x00\x00\x00\x02",
    false,
    Limits::default(),
  )
  let expected : Array[Int32?] = [
    Some(-23),
    Some(-7),
    Some(-3),
    Some(-2),
    Some(-1),
    Some(0),
    Some(1),
    Some(2),
    Some(4),
    Some(6),
    Some(10),
    Some(-26),
    Some(26),
  ]
  for value in expected {
    assert_eq(table.decode(reader), value)
  }
}
