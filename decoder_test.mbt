///|
test "any cut inside CRLF, escaped quotes, Unicode and trailing delimiters" {
  let source = "\uFEFFa,b,c\r\n1,\"a\"\"b\nc\r\nd\",🎧\r\n2,结束,"
  let expected = [
    ["a", "b", "c"],
    ["1", "a\"b\nc\r\nd", "🎧"],
    ["2", "结束", ""],
  ]
  let chars = source.to_array()
  for i in 0..<=chars.length() {
    let decoder = @csvview.Decoder()
    let all = decoder.feed(String::from_array(chars[:i]))
    all.append(decoder.feed(""))
    all.append(decoder.feed(String::from_array(chars[i:])))
    all.append(decoder.finish())
    assert_eq(all, expected)
  }
}

///|
test "only complete records are emitted, even with one-character TSV chunks" {
  let decoder = @csvview.Decoder(delimiter='\t')
  let rows = []
  for ch in "a\tb\r\n\"1\n2\"\t\"\"" {
    rows.append(decoder.feed(ch.to_string()))
  }
  assert_eq(rows, [["a", "b"]])
  rows.append(decoder.finish())
  assert_eq(rows, [["a", "b"], ["1\n2", ""]])
  assert_true((Some(decoder.feed("bad")) catch { _ => None }) is None)
  assert_true((Some(decoder.finish()) catch { _ => None }) is None)
}

///|
test "a malformed stream fails at the logical record and cannot resume" {
  let decoder = @csvview.Decoder()
  ignore(decoder.feed("name,notes\r"))
  ignore(decoder.feed("\nfoo,\"x\nmore"))
  let message = try {
    ignore(decoder.finish())
    ""
  } catch {
    e => "\{e}"
  }
  assert_true(message.contains("record 2, column 2"))
  let other = @csvview.Decoder()
  ignore(other.feed("a,\"x\""))
  assert_true((Some(other.feed("oops")) catch { _ => None }) is None)
  assert_true((Some(other.feed("\n")) catch { _ => None }) is None)
}
