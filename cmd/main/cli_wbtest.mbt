///|
/// Exercise the command dispatcher with real byte streams, including EOF,
/// without redirecting the test runner's own input or output.
async fn command(
  args : Array[String],
  input~ : String = "",
) -> (Int32, String, String) {
  let dir = @fs.tmpdir(prefix="csvview-io")
  defer @fs.remove(dir, recursive=true)
  @fs.write_text(dir + "/in", input)
  let code = {
    let source = @fs.open(dir + "/in", mode=ReadOnly)
    defer source.close()
    let out = @fs.create(dir + "/out")
    defer out.close()
    let err = @fs.create(dir + "/err")
    defer err.close()
    execute(args, {
      input: @io.Utf8Reader(source),
      output: @io.Utf8Writer(out),
      errors: @io.Utf8Writer(err),
    })
  }
  (code, @fs.read_text(dir + "/out"), @fs.read_text(dir + "/err"))
}

///|
async test "bad invocations report status 2 before opening files" {
  for
    args in [
      ["view"],
      ["unknown"],
      ["unknown", "-"],
      ["browse", "-"],
      ["export", "--stream"],
      ["export", "-", "--output", ""],
      ["count", "-", "--by", "x", "--output-format", "json"],
      ["view", "-", "--record-column", ""],
    ] {
    let (code, out, err) = command(args)
    assert_eq(code, 2)
    assert_eq(out, "")
    assert_true(err.has_prefix("csvview: "))
  }
  assert_eq(command(["view", "--help"]), (0, usage + "\n", ""))
  let (status, version, diagnostics) = command(["-V"])
  assert_eq(status, 0)
  assert_true(version.has_prefix("MoonCSVView "))
  assert_eq(diagnostics, "")
}

///|
async test "paged and grouped output check every input row before writing" {
  let source = "count,count_,id\r\na,x,3\r\nb,x,4\r\na,x,5"
  let grouped = ["count", "-", "--by", "count", "--by", "count_"]
  assert_eq(
    command(grouped, input=source),
    (0, "count,count_,count__\r\na,x,2\r\nb,x,1\r\n", ""),
  )
  let page = ["view", "-", "--limit", "1", "--column", "id"]
  assert_eq(
    command(page, input=source),
    (0, "id\n--\n3\nRows 1–1 of 3\n", ""),
  )
  let count = [
    "count", "-", "--where", "id", "le", "4", "--where", "id", "ne", "3",
  ]
  assert_eq(command(count, input=source), (0, "1\n", ""))
  for args in [grouped, count, page, ["export", "-"]] {
    assert_eq(
      command(args, input=source + "\r\nbad"),
      (1, "", "csvview: record 5: expected 3 columns, found 1\n"),
    )
  }
}

///|
async test "file export validates before publication and preserves existing files" {
  let dir = @fs.tmpdir(prefix="csvview-export")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/result.txt"
  let staged = path + ".csvview.part"
  let input = "a\tb\n1\t2"
  let args = ["export", "-", "--tsv", "--output", path, "--stream"]
  let (code, out, _) = command(args, input=input + "\n3")
  assert_eq(code, 1)
  assert_eq(out, "")
  assert_false(@fs.exists(path))
  assert_false(@fs.exists(staged))
  @fs.write_text(staged, "other job")
  assert_eq(
    command(args, input~),
    (1, "", "csvview: file already exists: \{staged}\n"),
  )
  assert_eq(@fs.read_text(staged), "other job")
  @fs.remove(staged)
  assert_eq(command(args, input~), (0, "", ""))
  assert_eq(
    command(args, input="other"),
    (1, "", "csvview: file already exists: \{path}\n"),
  )
  assert_eq(@fs.read_text(path), "a\tb\r\n1\t2\r\n")
  assert_false(@fs.exists(staged))
  assert_eq(command(["export", path, "--tsv"]), (0, "a\tb\r\n1\t2\r\n", ""))
}

///|
async test "malformed UTF-8 never publishes a partially validated file" {
  let dir = @fs.tmpdir(prefix="csvview-invalid")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/input.csv"
  let output = dir + "/new.csv"
  @fs.write_binary(path, b"id\n1\n\xF0\x9F")
  for
    args in [
      ["browse", path],
      ["browse", path, "--rescan"],
      ["export", path, "--output", output],
    ] {
    assert_eq(command(args), (1, "", "csvview: invalid UTF-8 input\n"))
  }
  assert_false(@fs.exists(output))
  assert_false(@fs.exists(output + ".csvview.part"))
}

///|
async test "a group batch includes one header and keeps first-seen order" {
  let ids = Array::makei(256, i => i.to_string())
  let input = "id\n" + ids.join("\n") + "\n0"
  let expected = "id,count\r\n0,2\r\n" +
    ids[1:].map(id => id + ",1\r\n").join("")
  assert_eq(command(["count", "-", "--by", "id"], input~), (0, expected, ""))
}

///|
async test "interactive errors and undo keep the last valid selection in both modes" {
  let dir = @fs.tmpdir(prefix="csvview-pages")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/data.csv"
  @fs.write_text(path, "id,city\n1,杭州\n2,上海\n3,杭州\n")
  let mut previous = None
  for rescan in [false, true] {
    let args = ["browse", path, "--limit", "1", "--record-column", "src"]
    if rescan {
      args.push("--rescan")
    }
    let target = "\{dir}/copy \{rescan}.tsv"
    let input = [
      "filters",
      "n",
      "p",
      "last",
      "first",
      "g 2",
      "g 0",
      "?",
      "/杭州",
      "filters",
      "where id ne 1",
      "where city contains 州",
      "filters",
      "where typo eq a",
      "where id",
      "undo",
      "undo",
      "undo",
      "n",
      "w " + target,
      "w " + target,
      "q",
    ].join("\r\n")
    let (code, out, err) = command(args, input~)
    assert_eq(code, 0)
    if previous is Some(expected) {
      assert_eq(out, expected)
    }
    previous = Some(out)
    assert_true(out.has_suffix("Rows 2–2 of 2\n"))
    for
      text in [
        "No active filters", "No such row", "Unknown command", "search any column",
        "added \"id\" ne \"1\"", "added \"city\" contains \"州\"", "unknown column: typo",
        "expected where", "No added filter", "Saved 2 rows", "file already exists",
      ] {
      assert_true(err.contains(text))
    }
    assert_eq(
      @fs.read_text(target),
      "src\tid\tcity\r\n2\t1\t杭州\r\n4\t3\t杭州\r\n",
    )
  }
}
