///|
test "quoted line breaks and escapes survive roundtrip" {
  let input = "\uFEFFname,notes\r\n萤火虫,\"in, out\"\r\nabc,\"hello\r\n\"\"world\"\"\"\r\n"
  let rows = @csvview.parse(input)
  assert_eq(rows, [
    ["name", "notes"],
    ["萤火虫", "in, out"],
    ["abc", "hello\r\n\"world\""],
  ])
  assert_eq(@csvview.parse(@csvview.encode(rows)), rows)
}

///|
test "empty values and last unterminated record" {
  assert_eq(@csvview.parse(""), [])
  assert_eq(@csvview.parse("\n"), [[""]])
  assert_eq(@csvview.parse("\"\""), [[""]])
  assert_eq(@csvview.parse(",\ra,b\rc,"), [["", ""], ["a", "b"], ["c", ""]])
  let rows = [["a", "b"], ["x\ty", ""]]
  assert_eq(
    @csvview.parse(@csvview.encode(rows, delimiter='\t'), delimiter='\t'),
    rows,
  )
}

///|
test "quotes have to open and close at a field boundary" {
  for bad in ["a\"b", "\"x", "\"a\"oops", "a,b\n\"broken\nrecord"] {
    assert_true((Some(@csvview.parse(bad)) catch { _ => None }) is None)
  }
}

///|
test "preserve BOM data and empty single cells across encode and decode" {
  let rows = [["\uFEFFkey"], [""], ["\uFEFF"], ["\r\n"], ["a\"b"]]
  assert_eq(@csvview.parse(@csvview.encode(rows)), rows)
  for delimiter in ['\uFEFF', '\u0000', '\n', '\r', '"'] {
    assert_true(
      csv_problem(() => @csvview.encode(rows, delimiter~))
      is Some(@csvview.InvalidDelimiter),
    )
  }
  assert_true(
    csv_problem(() => @csvview.encode([[]])) is Some(@csvview.EmptyRecord),
  )
}
