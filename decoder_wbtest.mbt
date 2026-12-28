///|
test "the last representable record may end in a split CRLF" {
  // Start one record before the limit instead of allocating a multi-GB file.
  let decoder = Decoder()
  decoder.count = 2147483646
  assert_eq(decoder.feed("last\r"), [["last"]])
  assert_eq(decoder.feed("\n"), [])
  assert_eq(decoder.finish(), [])
  assert_eq(decoder.count, 2147483647)
  for extra in ["\n", "x", "\"", ","] {
    let next = Decoder()
    next.count = 2147483646
    ignore(next.feed("last\r"))
    let problem = try {
      ignore(next.feed("\n" + extra))
      None
    } catch {
      error => Some(error)
    }
    guard problem is Some(error) else { fail("accepted record 2147483648") }
    assert_true(error is TooManyRecords)
    assert_eq("\{error}", "input exceeds 2147483647 logical records")
    assert_eq(next.count, 2147483647)
  }
}
