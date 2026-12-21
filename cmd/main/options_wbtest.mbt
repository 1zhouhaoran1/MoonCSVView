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
