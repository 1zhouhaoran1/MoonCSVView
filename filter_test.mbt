///|
test "combine conditions on hidden fields with case-insensitive scoped search" {
  let data = @csvview.table([
    ["order", "city", "item", "note"],
    ["A101", "杭州", "Black Tea", "gift"],
    ["A102", "杭州湾", "tea", "gift"],
    ["A103", "杭州", "tea", "regular"],
    ["A104", "杭州", "coffee", "tea gift"],
  ])
  let filters = [
    @csvview.Filter("city", Eq, "杭州"),
    @csvview.Filter("item", Suffix, "TEA"),
    @csvview.Filter("order", Prefix, "a1"),
    @csvview.Filter("note", Ne, "REGULAR"),
    @csvview.Filter("item", Contains, "ack "),
  ]
  let result = @csvview.select(
    data,
    columns=["order"],
    filters~,
    search="GIFT",
    scope="note",
    ignore_case=true,
    exact=true,
    record_column="source",
  )
  assert_eq(result.header, ["source", "order"])
  assert_eq(result.rows, [["2", "A101"]])
  assert_eq(@csvview.select(data, filters~).rows, [])
  assert_eq(data.header, ["order", "city", "item", "note"])
}

///|
test "decimal ranges are exact for long values, zeros and negative fractions" {
  let data = @csvview.table([
    ["x"],
    ["-120"],
    ["-0.50"],
    ["-.49"],
    ["-0."],
    ["+0"],
    [" .003 "],
    ["0.03"],
    ["9007199254740992"],
    ["9007199254740993"],
    ["9007199254740993.00000000000000001"],
    ["N/A"],
    [""],
  ])
  let small = @csvview.select(data, filters=[
    @csvview.Filter("x", Gt, "-00.5"),
    @csvview.Filter("x", Le, "+.0030"),
  ])
  assert_eq(small.rows, [["-.49"], ["-0."], ["+0"], [" .003 "]])
  let large = @csvview.select(data, filters=[
    @csvview.Filter("x", Ge, "9007199254740993"),
    @csvview.Filter("x", Lt, "9007199254740993.00000000000000001"),
  ])
  assert_eq(large.rows, [["9007199254740993"]])
  let negative = @csvview.select(data, filters=[
    @csvview.Filter("x", Lt, "-.49"),
  ])
  assert_eq(negative.rows, [["-120"], ["-0.50"]])
}

///|
test "text preserves leading zeros, whitespace and empty fields" {
  let data = @csvview.table([["id"], ["01"], ["1"], [" 1"], [""]])
  assert_eq(
    @csvview.select(data, filters=[@csvview.Filter("id", Eq, "01")]).rows,
    [["01"]],
  )
  assert_eq(
    @csvview.select(data, filters=[@csvview.Filter("id", Eq, "")]).rows,
    [[""]],
  )
  assert_eq(
    @csvview.select(data, filters=[@csvview.Filter("id", Ne, "1")]).rows,
    [["01"], [" 1"], [""]],
  )
}

///|
test "decimal bounds and cells trim Unicode whitespace only at the edges" {
  let data = @csvview.table([
    ["n"],
    ["\u3000+2.50\u00A0"],
    ["\u20092.5\u202F"],
    ["2\u00A0.5"],
    ["2.49999"],
  ])
  let bound = @csvview.Filter("n", Ge, "\u00A02.5\u3000")
  assert_eq(@csvview.select(data, filters=[bound]).rows, [
    ["\u3000+2.50\u00A0"],
    ["\u20092.5\u202F"],
  ])
  assert_eq(@csvview.select(data, search="2.5", exact=true).rows, [])
}

///|
test "chained selections preserve the source record even if numbered later" {
  for header in [true, false] {
    let text = "a,\"two\nlines\"\rb,keep\rc,drop\rd,keep"
    let records = @csvview.parse(if header { "c1,c2\r" + text } else { text })
    let data = @csvview.table(records, header~)
    let kept = @csvview.select(data, search="keep", columns=["c1"])
    let projected = @csvview.select(kept, columns=["c1"])
    let result = @csvview.select(projected, search="d", record_column="src")
    assert_eq(result.rows, [[if header { "5" } else { "4" }, "d"]])
    let first = @csvview.select(@csvview.select(data), record_column="id")
    assert_eq(first.rows[0][0], if header { "2" } else { "1" })
    kept.rows[1].push("extra")
    guard csv_problem(() => @csvview.export_table(kept))
      is Some(@csvview.WidthMismatch(record~, ..)) else {
      fail("expected a width error")
    }
    assert_eq(record, if header { 5 } else { 4 })
  }
}

///|
test "malformed bounds are errors, malformed cells never pass an inequality" {
  for
    bad in [
      "", "   ", "-", ".", "+.", "1.2.3", "1e2", "1 2", "NaN", "∞", "1_000", "１０",
    ] {
    let problem = try {
      ignore(@csvview.Filter("x", Le, bad))
      None
    } catch {
      err => Some(err)
    }
    guard problem is Some(@csvview.InvalidThreshold(column~, value~)) else {
      fail("accepted invalid decimal threshold")
    }
    assert_eq(column, "x")
    assert_eq(value, bad)
    let plan = @csvview.selector(["x"], filters=[
      @csvview.Filter("x", Lt, "5000"),
    ])
    assert_false(plan.matches([bad], 2))
  }
}

///|
test "record numbers survive projection, quoted line breaks, chunking and page offsets" {
  let source = "id,score,note\r\n1,95,\"a\nb\"\r\n2,70,x\r\n3,91,y\r\n4,96,z"
  let filters = [@csvview.Filter("score", Ge, "90")]
  let cached = @csvview.select(
    @csvview.table(@csvview.parse(source)),
    filters~,
    columns=["id", "id"],
    record_column="record",
  )
  assert_eq(cached.rows, [["2", "1", "1"], ["4", "3", "3"], ["5", "4", "4"]])
  let reader = @csvview.Scanner(
    filters~,
    columns=["id", "id"],
    record_column="record",
    offset=1,
    limit=1,
  )
  filters.clear()
  let rows = []
  for ch in source {
    rows.append(reader.feed(ch.to_string()))
  }
  rows.append(reader.finish())
  assert_eq(reader.header(), Some(cached.header))
  assert_eq(rows, [cached.rows[1]])
  assert_eq(reader.matched(), 3)
}

///|
test "headerless cached and streamed tables number from the first input record" {
  let source = "x,88\ny,99\nz,90"
  let filters = [@csvview.Filter("c2", Ge, "90")]
  let data = @csvview.table(@csvview.parse(source), header=false)
  let result = @csvview.select(data, filters~, record_column="source")
  assert_eq(result.header, ["source", "c1", "c2"])
  assert_eq(result.rows, [["2", "y", "99"], ["3", "z", "90"]])
  let scan = @csvview.Scanner(header=false, filters~, record_column="source")
  let rows = scan.feed(source)
  rows.append(scan.finish())
  assert_eq(rows, result.rows)
  assert_eq(data.rows[1], ["y", "99"])
  ignore(data.rows[0].pop())
  assert_true(
    csv_problem(() => @csvview.select(data, filters~))
    is Some(@csvview.WidthMismatch(record=1, expected=2, actual=1)),
  )
}

///|
test "check every column and row even if another condition rejects all records" {
  let filters = [@csvview.Filter("x", Eq, "no"), @csvview.Filter("y", Ge, "6")]
  assert_true(
    csv_problem(() => @csvview.selector(["x"], filters~))
    is Some(@csvview.UnknownColumn("y")),
  )
  assert_true(
    csv_problem(() => @csvview.selector(["x", "y", "y"], filters~))
    is Some(@csvview.AmbiguousColumn("y")),
  )
  assert_true(
    csv_problem(() => {
      @csvview.selector(["x", "y"], columns=["x"], record_column="y")
    })
    is Some(@csvview.AmbiguousColumn("y")),
  )
  let selector = @csvview.selector(["x", "y"], filters~, record_column="n")
  assert_eq(selector.project(["no", "6"], 99), Some(["99", "no", "6"]))
  assert_true(
    csv_problem(() => selector.project(["yes"], 9))
    is Some(@csvview.WidthMismatch(record=9, ..)),
  )
}
