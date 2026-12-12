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
