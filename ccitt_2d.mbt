///|
// Strictly to the right of a0. The initial imaginary a0 is -1.
fn next_change_index(changes : Array[Int32], a0 : Int32) -> Int32 {
  for low = 0, high = changes.length(); low < high; {
    let middle = low + (high - low) / 2
    if changes[middle] <= a0 {
      continue middle + 1, high
    }
    continue low, middle
  } nobreak {
    low
  }
}

///|
fn reference_pair(
  changes : Array[Int32],
  a0 : Int32,
  black : Bool,
  width : Int32,
) -> (Int32, Int32) {
  let parity = if black { 1 } else { 0 }
  let first = next_change_index(changes, a0)
  let index = first + ((first & 1) ^ parity)
  if index >= changes.length() {
    (width, width)
  } else {
    (changes[index], changes.get(index + 1).unwrap_or(width))
  }
}

///|
fn read_2d(
  reader : BitReader,
  reference : Array[Int32],
  width : Int32,
) -> Array[Int32] raise CodecError {
  let changes = []
  for a0 = -1, black = false; a0 < width; {
    let start = reader.offset
    let mode = read_prefix(reader, mode_codes)
    let position = a0.max(0)
    match mode {
      7 => {
        let (_, b2) = reference_pair(reference, a0, black, width)
        if b2 <= position {
          raise InvalidCodeword(start, reader.row)
        }
        continue b2, black
      }
      8 => {
        let a1 = position + read_run(reader, black, width - position)
        let a2 = a1 + read_run(reader, !black, width - a1)
        if a2 <= position ||
          (a1 == position && a0 >= 0) ||
          (a2 == a1 && a1 != width) {
          raise InvalidCodeword(start, reader.row)
        }
        if a1 < width {
          changes.push(a1)
        }
        if a2 < width {
          changes.push(a2)
        }
        continue a2, black
      }
      9 => raise Unsupported("CCITT uncompressed mode")
      _ => {
        let (b1, _) = reference_pair(reference, a0, black, width)
        let a1 = b1.to_int64() + (mode - 3).to_int64()
        if a1 <= a0.to_int64() || a1 > width.to_int64() {
          raise InvalidCodeword(start, reader.row)
        }
        let next = a1.to_int()
        if next < width {
          changes.push(next)
        }
        continue next, !black
      }
    }
  }
  changes
}
