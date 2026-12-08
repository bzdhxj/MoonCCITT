///|
fn main {
  let params = @fax.FaxParams::new(8, 1, end_of_block=false)
  guard @fax.decode_ccitt(b"", { ..params, columns: 2147483647, })
    is Err(LimitExceeded(_)) else {
    abort("width limit was not enforced")
  }
  guard @fax.decode_ccitt(b"\x00", params) is Err(InvalidCodeword(_, 0)) else {
    abort("invalid prefix was not rejected")
  }
  guard @fax.decode_ccitt(b"", params) is Err(UnexpectedEof(0L, 0)) else {
    abort("missing line was not rejected")
  }
  let limits = { ..@fax.Limits::default(), max_code_steps: 0L, }
  guard @fax.decode_ccitt(b"\x80", params, limits~) is Err(LimitExceeded(_)) else {
    abort("step limit was not enforced")
  }
  println("Malformed inputs returned all four expected structured errors")
}
