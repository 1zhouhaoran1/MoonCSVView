///|
fn[T] csv_problem(run : () -> T raise @csvview.CsvError) -> @csvview.CsvError? {
  try {
    ignore(run())
    None
  } catch {
    err => Some(err)
  }
}

///|
test "a bounded scan counts every match and emits the requested window once" {
  let source = "\uFEFFid,city,note\r\n1,杭州,\"a\nb\"\r\n2,杭州湾,x\r\n3,杭州,\"\"\"tea\"\"\"\r\n4,杭州,c"
  let chars = source.to_array()
  for cut in 0..<=chars.length() {
    let scanner = @csvview.Scanner(
      scope="city",
      search="杭州",
      exact=true,
      columns=["note", "id"],
      offset=1,
      limit=1,
    )
    assert_eq(scanner.header(), None)
    let rows = scanner.feed(String::from_array(chars[:cut]))
    rows.append(scanner.feed(""))
    rows.append(scanner.feed(String::from_array(chars[cut:])))
    rows.append(scanner.finish())
    assert_eq(scanner.header(), Some(["note", "id"]))
    assert_eq(rows, [["\"tea\"", "3"]])
    assert_eq(scanner.matched(), 3)
  }
}

///|
test "headerless TSV keeps the first record and snapshots the requested columns" {
  let columns = ["c2", "c1"]
  let scanner = @csvview.Scanner(
    delimiter='\t',
    header=false,
    columns~,
    scope="c2",
    search="math",
    ignore_case=true,
    exact=true,
  )
  columns[1] = "c3"
  assert_eq(scanner.feed("Ada\tMATH\nEmil\tmaths\n林\tmath"), [["MATH", "Ada"]])
  guard scanner.header() is Some(names) else { fail("expected a header") }
  names[0] = "changed"
  assert_eq(scanner.header(), Some(["c2", "c1"]))
  assert_eq(scanner.finish(), [["math", "林"]])
  assert_eq(scanner.matched(), 2)
  assert_true(csv_problem(() => scanner.finish()) is Some(@csvview.Closed))
  assert_true(csv_problem(() => scanner.feed("")) is Some(@csvview.Closed))
}

///|
test "an exact search distinguishes empty fields, unfiltered input and whitespace" {
  let data = @csvview.table(@csvview.parse("id,x\n1,\n2, \n3,abc\n4,a"))
  assert_eq(@csvview.select(data, exact=true).rows, data.rows)
  assert_eq(@csvview.select(data, search="").rows, data.rows)
  assert_eq(@csvview.select(data, search="", exact=true).rows, [["1", ""]])
  assert_eq(@csvview.select(data, search=" ", exact=true).rows, [["2", " "]])
  assert_eq(@csvview.select(data, search="a").rows, [["3", "abc"], ["4", "a"]])
  assert_eq(@csvview.select(data, search="a", exact=true).rows, [["4", "a"]])
}

///|
test "the first record can arrive at EOF and a zero-match scan keeps its header" {
  let scanner = @csvview.Scanner(columns=["y"], search="none")
  assert_eq(scanner.feed("x,y"), [])
  assert_eq(scanner.header(), None)
  assert_eq(scanner.finish(), [])
  assert_eq(scanner.header(), Some(["y"]))
  assert_eq(scanner.matched(), 0)
  let single = @csvview.Scanner(header=false)
  assert_eq(single.feed("\"a,b\""), [])
  assert_eq(single.finish(), [["a,b"]])
  assert_eq(single.header(), Some(["c1"]))
}

///|
test "a full page still validates logical records, even when not selected" {
  let scan = @csvview.Scanner(search="keep", limit=1)
  assert_eq(scan.feed("id,memo\n1,\"keep\nme\"\n2,omit\n"), [["1", "keep\nme"]])
  assert_true(
    csv_problem(() => scan.feed("bad\n"))
    is Some(@csvview.WidthMismatch(record=4, expected=2, actual=1)),
  )
  assert_true(csv_problem(() => scan.finish()) is Some(@csvview.Closed))
  let broken = @csvview.Scanner(header=false, limit=1)
  ignore(broken.feed("1,ok\r\n2,\"broken\r\n"))
  assert_true(
    csv_problem(() => broken.finish())
    is Some(@csvview.InvalidQuote(record=2, column=2, ..)),
  )
}

///|
test "invalid configuration and unresolved columns produce typed errors" {
  assert_true(
    csv_problem(() => @csvview.Scanner(offset=-1))
    is Some(@csvview.InvalidPage(_)),
  )
  assert_true(
    csv_problem(() => @csvview.Scanner(limit=0))
    is Some(@csvview.InvalidPage(_)),
  )
  assert_true(
    csv_problem(() => @csvview.Scanner(delimiter='"'))
    is Some(@csvview.InvalidDelimiter),
  )
  let empty = @csvview.Scanner()
  ignore(empty.feed("\uFEFF"))
  assert_true(csv_problem(() => empty.finish()) is Some(@csvview.EmptyInput))
  let unknown = @csvview.Scanner(scope="missing")
  assert_true(
    csv_problem(() => unknown.feed("id,name\n"))
    is Some(@csvview.UnknownColumn("missing")),
  )
  assert_true(csv_problem(() => unknown.feed("more")) is Some(@csvview.Closed))
  let ambiguous = @csvview.Scanner(columns=["id"])
  ignore(ambiguous.feed("id,id"))
  assert_true(
    csv_problem(() => ambiguous.finish())
    is Some(@csvview.AmbiguousColumn("id")),
  )
  let past = @csvview.Scanner(offset=2)
  ignore(past.feed("id\n1"))
  assert_true(csv_problem(() => past.finish()) is Some(@csvview.InvalidPage(_)))
}

///|
test "error messages identify malformed data without source locations" {
  guard csv_problem(() => @csvview.parse("x", delimiter='\n')) is Some(bad) else {
    fail("invalid delimiter accepted")
  }
  assert_true("\{bad}".contains("delimiter"))
  let scanner = @csvview.Scanner()
  ignore(scanner.feed("a,b\r\n\"two\nlines\",2\r\none"))
  guard csv_problem(() => scanner.finish()) is Some(err) else {
    fail("ragged row accepted")
  }
  assert_eq("\{err}", "record 3: expected 2 columns, found 1")
  guard csv_problem(() => @csvview.encode([[]])) is Some(zero) else {
    fail("encoded an unrepresentable row")
  }
  assert_eq("\{zero}", "cannot represent a zero-column record")
  guard csv_problem(() => @csvview.selector(["id"], scope="city"))
    is Some(missing) else {
    fail("accepted a missing column")
  }
  assert_eq("\{missing}", "unknown column: city")
  let errors : Array[(@csvview.CsvError, String)] = [
    (@csvview.EmptyInput, "empty input"),
    (@csvview.AmbiguousColumn("id"), "ambiguous column: id"),
    (@csvview.Closed, "decoder is closed"),
    (@csvview.InvalidPage("invalid offset"), "invalid offset"),
  ]
  for entry in errors {
    let (error, expected) = entry
    assert_eq("\{error}", expected)
  }
}
