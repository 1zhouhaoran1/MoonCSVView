///|
test "case folding, scope, column ordering and export" {
  let data = @csvview.table(
    @csvview.parse("id,name,city\n1,Ada,Oslo\n2,Oslo,Paris\n3,Li,OSLO\n"),
  )
  let rows = @csvview.select(
    data,
    columns=["name", "id"],
    search="oslo",
    scope="city",
    ignore_case=true,
  )
  assert_eq(@csvview.export_table(rows), "name,id\r\nAda,1\r\nLi,3\r\n")
  assert_true(
    @csvview.page(rows, offset=1, limit=1).contains("Rows 2–2 of 2"),
  )
  assert_false(@csvview.page(rows, offset=1, limit=1).contains("Ada"))
}

///|
test "guard shape, missing or duplicate columns and page limits" {
  assert_true(
    (Some(@csvview.table([["a"], ["b", "c"]])) catch { _ => None }) is None,
  )
  let table = @csvview.table([["a", "a"], ["1", "2"]])
  for name in ["a", "b"] {
    assert_true(
      (Some(@csvview.select(table, columns=[name])) catch { _ => None }) is None,
    )
  }
  assert_true((Some(@csvview.page(table, limit=0)) catch { _ => None }) is None)
  assert_true(
    (Some(@csvview.page(table, offset=2)) catch { _ => None }) is None,
  )
}

///|
test "headerless input and embedded control characters" {
  let table = @csvview.table([["ab\ncd", "\u001b[31mred"]], header=false)
  assert_eq(table.header, ["c1", "c2"])
  let text = @csvview.page(table)
  assert_true(text.contains("ab\\ncd"))
  assert_false(text.contains("\u001b"))
  assert_true(@csvview.export_table(table).contains("\u001b"))
}

///|
test "a cell that exactly fits keeps its final character" {
  let table = @csvview.table([["name"], ["1234"], ["12345"], ["杭州"]])
  let text = @csvview.page(table, max_width=4)
  assert_true(text.contains("name\n----\n1234\n123…\n杭州"))
}

///|
test "an entirely empty column still occupies its separator width" {
  let data = @csvview.table([["", "id"], ["", "1"]])
  assert_eq(@csvview.page(data), "  | id\n--+---\n  | 1\nRows 1–1 of 1")
  assert_true(
    csv_problem(() => @csvview.window([], [], 0, 0))
    is Some(@csvview.EmptyInput),
  )
}

///|
test "a precompiled projection checks rows that match and rows that do not" {
  let plan = @csvview.selector(
    ["id", "city"],
    columns=["id"],
    scope="city",
    search="east",
    ignore_case=true,
  )
  assert_eq(plan.header, ["id"])
  assert_eq(plan.project(["11", "EAST"], 43), Some(["11"]))
  assert_eq(plan.project(["12", "west"], 44), None)
  assert_true((Some(plan.project(["bad"], 45)) catch { _ => None }) is None)
}

///|
test "rendering a retained window is identical to slicing a whole table" {
  let records = [["id"], ["first"], ["second"], ["third"]]
  let page = @csvview.page(@csvview.table(records), offset=1, limit=1)
  assert_eq(@csvview.window(["id"], [["second"]], 1, 3), page)
  assert_true(
    (Some(@csvview.window(["id"], [["x", "y"]], 0, 1)) catch { _ => None })
    is None,
  )
  assert_true(
    (Some(@csvview.window(["id"], [["x"]], 2, 2)) catch { _ => None }) is None,
  )
}

///|
test "empty windows at EOF have no visible row range" {
  let data = @csvview.table([["id"], ["one"], ["two"]])
  assert_true(@csvview.page(data, offset=2).has_suffix("Rows 0–0 of 2"))
  data.rows[1].push("extra")
  assert_true(
    csv_problem(() => @csvview.export_table(data))
    is Some(@csvview.WidthMismatch(record=3, expected=1, actual=2)),
  )
}

///|
test "display width keeps combining marks and truncates complete escape sequences" {
  let data = @csvview.table([
    ["name"],
    ["123e\u0301"],
    ["123e\u0301x"],
    ["👍🏽好"],
    ["ab\t"],
    ["ab\rx"],
    ["abc好"],
    ["好好好"],
  ])
  assert_eq(
    @csvview.page(data, max_width=4),
    "name\n----\n123e\u0301\n123…\n👍🏽好\nab\\t\nab…\nabc…\n好…\nRows 1–7 of 7",
  )
}

///|
test "Unicode line separators and direction overrides cannot rearrange a page" {
  let data = @csvview.table([["text"], ["a\u2028b\u2029c\u202ed\u009be"]])
  assert_true(@csvview.page(data).contains("a?b?c?d?e"))
  assert_true(@csvview.export_table(data).contains(data.rows[0][0]))
  let joined = @csvview.table([["icon"], ["👩\u200d💻"]])
  assert_true(@csvview.page(joined, max_width=4).contains("👩\u200d💻"))
  assert_true(
    csv_problem(() => @csvview.window(["text"], [], 0, 0, max_width=3))
    is Some(@csvview.InvalidPage(_)),
  )
}
