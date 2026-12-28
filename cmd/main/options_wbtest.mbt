///|
test "separate input delimiter, output format and destination" {
  let args = parse_options("export", "scores.TSV", [
    "--output", "results.csv", "--in", "subject", "--exact", "--search", "", "--column",
    "name", "--column", "score",
  ])
  assert_eq(args.delimiter, '\t')
  assert_true(args.action is Save("results.csv", delimiter=','))
  assert_eq(args.search, Some(""))
  assert_eq(args.scope, Some("subject"))
  assert_true(args.exact)
  assert_eq(args.columns, ["name", "score"])
  let explicit = parse_options("export", "-", [
    "--output-format", "tsv", "--output", "results.csv",
  ])
  assert_true(explicit.action is Save("results.csv", delimiter='\t'))
  let pipe = parse_options("export", "-", ["--stream", "--tsv", "--output", "-"])
  assert_true(pipe.action is Export(delimiter='\t', stream=true))
}

///|
test "nonpositive limits and overflowing or nondecimal offsets fail before I/O" {
  assert_eq(decimal("021"), Some(21))
  assert_eq(decimal("2147483647"), Some(2147483647))
  for value in ["-1", "2147483648", "", "0x10", "1_000", "1.0"] {
    assert_eq(decimal(value), None)
  }
  for
    args in [
      ["--limit", "0"],
      ["--limit", "1001"],
      ["--width", "3"],
      ["--width", "201"],
      ["--offset", "-1"],
      ["--offset", "4294967296"],
      ["--output", "x"],
      ["--stream"],
      ["--in"],
    ] {
    assert_true(
      (Some(parse_options("view", "-", args)) catch { _ => None }) is None,
    )
  }
}

///|
test "browse options preserve the filter and the initial page" {
  let opts = parse_options("browse", "orders.csv", [
    "--rescan", "--limit", "10", "--offset", "20", "--width", "12", "--no-header",
    "--in", "c1", "--ignore-case", "--search", " tea ",
  ])
  assert_true(opts.action is Browse(rescan=true))
  assert_eq(opts.limit, 10)
  assert_eq(opts.offset, 20)
  assert_eq(opts.width, 12)
  assert_eq(opts.search, Some(" tea "))
  assert_false(opts.header)
  assert_true(opts.ignore_case)
  assert_eq(diagnostic("a\u001b\nb\u202ec"), "csvview: a??b?c\n")
}

///|
test "filters are independent of search and projection" {
  let opts = parse_options("browse", "x", [
    "--where", "city", "eq", "杭州", "--where", "score", "ge", "-.5", "--record-column",
    "source", "--column", "name", "--in", "note", "--search", " gift ", "--rescan",
  ])
  assert_eq(opts.columns, ["name"])
  assert_eq(opts.record_column, Some("source"))
  assert_eq(opts.filters.length(), 2)
  assert_true(opts.filters[0].op is Eq)
  assert_eq(opts.filters[0].column, "city")
  assert_eq(opts.filters[0].value, "杭州")
  assert_true(opts.filters[1].op is Ge)
  assert_eq(opts.search, Some(" gift "))
  assert_eq(opts.scope, Some("note"))
}

///|
test "count uses the input delimiter and groups only on explicit keys" {
  let plain = parse_options("count", "-", ["--tsv", "--where", "x", "eq", ""])
  assert_true(plain.action is Count)
  let grouped = parse_options("count", "x.TSV", ["--by", "b", "--by", "a"])
  assert_true(grouped.action is CountBy(delimiter='\t'))
  assert_eq(grouped.columns, ["b", "a"])
  let converted = parse_options("count", "x.tsv", [
    "--by", "id", "--output-format", "csv",
  ])
  assert_true(converted.action is CountBy(delimiter=','))
  for
    args in [
      ["--limit", "1"],
      ["--record-column", "x"],
      ["--column", "x"],
      ["--output-format", "csv"],
      ["--by", "a", "--by", "a"],
      ["--where", "a", "ge"],
      ["--where", "x", "lt", "bad"],
      ["--where", "y", "unexpected", "1"],
    ] {
    assert_true(
      (Some(parse_options("count", "-", args)) catch { _ => None }) is None,
    )
  }
}

///|
test "interactive conditions preserve the full value and describe fixed filters" {
  let condition = interactive_filter("note eq  gift, large ")
  assert_eq(condition.value, " gift, large ")
  assert_eq(interactive_filter("note eq ").value, "")
  let quoted = interactive_filter("\"full \"\"name\"\"\" eq Ada Lovelace")
  assert_eq(quoted.column, "full \"name\"")
  assert_eq(quoted.value, "Ada Lovelace")
  for
    invalid in [
      "note", "note eq", "x  abc", "amount gt bad", "\"name eq x", "\"name\"eq x",
    ] {
    assert_true((Some(interactive_filter(invalid)) catch { _ => None }) is None)
  }
  let opts = parse_options("browse", "x", [
    "--where", "city", "eq", "杭州", "--in", "name", "--search", "x\u001b\n", "--ignore-case",
  ])
  let active = describe_filters(
    { ..opts, filters: [opts.filters[0], condition], },
    1,
  )
  assert_true(active.contains("fixed \"city\" eq \"杭州\""))
  assert_true(active.contains("added \"note\" eq \" gift, large \""))
  assert_true(active.contains("search \"name\" contains"))
  assert_false(active.contains("\u001b"))
}

///|
test "every advertised operator is parsed and displayed without changing it" {
  for op in ["eq", "ne", "contains", "prefix", "suffix", "lt", "le", "gt", "ge"] {
    let opts = parse_options("browse", "x", ["--where", "n", op, "1"])
    assert_eq(describe_filters(opts, 1), "fixed \"n\" \{op} \"1\"\n")
  }
}
