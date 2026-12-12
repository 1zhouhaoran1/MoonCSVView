///|
pub struct Table {
  header : Array[String]
  rows : Array[Array[String]]
}

///|
/// Validate a rectangular table. When header is false, columns are named c1, c2, ...
pub fn table(
  records : Array[Array[String]],
  header~ : Bool = true,
) -> Table raise {
  guard !records.is_empty() && !records[0].is_empty() else {
    fail("empty input")
  }
  let width = records[0].length()
  let names = if header {
    records[0]
  } else {
    Array::makei(width, i => "c\{i+1}")
  }
  for i, row in records {
    guard row.length() == width else {
      fail("record \{i+1}: expected \{width} columns, found \{row.length()}")
    }
  }
  {
    header: names,
    rows: if header {
      records[1:].to_owned()
    } else {
      records
    },
  }
}

///|
fn index_of(header : Array[String], name : String) -> Int32 raise {
  let mut index = -1
  for i, column in header {
    if column == name {
      guard index < 0 else { fail("ambiguous column: \{name}") }
      index = i
    }
  }
  guard index >= 0 else { fail("unknown column: \{name}") }
  index
}

///|
/// Bind the projection and filter once to the input header, before reading rows.
pub struct Selector {
  header : Array[String]
  priv size : Int32
  priv indexes : Array[Int32]
  priv position : Int32?
  priv needle : String
  priv ignore_case : Bool
}

///|
pub fn selector(
  header : Array[String],
  columns~ : Array[String] = [],
  search~ : String = "",
  scope? : String,
  ignore_case~ : Bool = false,
) -> Selector raise {
  guard !header.is_empty() else { fail("empty header") }
  let indexes = columns.map(name => index_of(header, name))
  let position = match scope {
    Some(field) => Some(index_of(header, field))
    None => None
  }
  let needle = if ignore_case { search.to_lower() } else { search }
  {
    header: if columns.is_empty() {
      header.copy()
    } else {
      columns.copy()
    },
    size: header.length(),
    indexes,
    position,
    needle,
    ignore_case,
  }
}

///|
/// Check the width of every record, including those that the filter drops.
pub fn Selector::project(
  self : Selector,
  row : Array[String],
  record : Int32,
) -> Array[String]? raise {
  guard row.length() == self.size else {
    fail(
      "record \{record}: expected \{self.size} columns, found \{row.length()}",
    )
  }
  fn matches(value : String) -> Bool {
    if self.ignore_case {
      value.to_lower().contains(self.needle)
    } else {
      value.contains(self.needle)
    }
  }
  let found = if self.needle.is_empty() {
    true
  } else {
    match self.position {
      Some(i) => matches(row[i])
      None => row.any(matches)
    }
  }
  if !found {
    return None
  }
  Some(
    if self.indexes.is_empty() {
      row
    } else {
      self.indexes.map(i => row[i])
    },
  )
}

///|
/// Search original rows before projection, so matches can use a hidden column.
pub fn select(
  data : Table,
  columns~ : Array[String] = [],
  search~ : String = "",
  scope? : String,
  ignore_case~ : Bool = false,
) -> Table raise {
  let plan = selector(data.header, columns~, search~, scope?, ignore_case~)
  let selected = []
  for i, row in data.rows {
    if plan.project(row, i + 2) is Some(result) {
      selected.push(result)
    }
  }
  { header: plan.header, rows: selected, }
}

///|
pub fn export_table(data : Table, delimiter~ : Char = ',') -> String raise {
  let records = [data.header]
  for row in data.rows {
    records.push(row)
  }
  encode(records, delimiter~)
}

///|
/// Approximate terminal display width for common CJK and emoji characters.
fn width(ch : Char) -> Int32 {
  let cp = ch.to_int()
  if (cp >= 0x0300 && cp <= 0x036f) || cp == 0xfe0f || cp == 0x200d {
    return 0
  }
  if (cp >= 0x2e80 && cp <= 0xa4cf) ||
    (cp >= 0xac00 && cp <= 0xd7a3) ||
    (cp >= 0xf900 && cp <= 0xfaff) ||
    (cp >= 0xff01 && cp <= 0xff60) ||
    (cp >= 0x1f300 && cp <= 0x1faff) ||
    (cp >= 0x20000 && cp <= 0x3fffd) {
    2
  } else {
    1
  }
}

///|
fn visible(cell : String, limit : Int32) -> (String, Int32) {
  let buffer = StringBuilder()
  let mut n = 0
  let mut consumed = 0
  for ch in cell {
    consumed += ch.utf16_len()
    let value = match ch {
      '\n' => "\\n"
      '\r' => "\\r"
      '\t' => "\\t"
      _ => if ch.is_control() { "?" } else { ch.to_string() }
    }
    let w = if value.length() == 2 && ch.is_ascii_control() {
      2
    } else {
      width(ch)
    }
    if n + w > limit || (n + w == limit && consumed < cell.length()) {
      buffer.write_string("…")
      n += 1
      break
    }
    buffer.write_string(value)
    n += w
  }
  (buffer.to_string(), n)
}

///|
/// Render only the current window. Newlines in a quoted field occupy one row.
pub fn page(
  data : Table,
  offset~ : Int32 = 0,
  limit~ : Int32 = 20,
  max_width~ : Int32 = 28,
) -> String raise {
  guard offset >= 0 && offset <= data.rows.length() else {
    fail("page offset out of range")
  }
  guard limit >= 1 && limit <= 1000 && max_width >= 4 && max_width <= 200 else {
    fail("limit must be 1–1000 and width 4–200")
  }
  let stop = offset + (data.rows.length() - offset).min(limit)
  window(
    data.header,
    data.rows[offset:stop],
    offset,
    data.rows.length(),
    max_width~,
  )
}

///|
/// Render an already selected page without keeping earlier or later rows.
pub fn window(
  header : Array[String],
  rows : ArrayView[Array[String]],
  offset : Int32,
  total : Int32,
  max_width~ : Int32 = 28,
) -> String raise {
  guard offset >= 0 && offset <= total && rows.length() <= total - offset else {
    fail("page offset out of range")
  }
  guard max_width >= 4 && max_width <= 200 && rows.length() <= 1000 else {
    fail("invalid page dimensions")
  }
  let stop = offset + rows.length()
  let widths = Array::make(header.length(), 0)
  let table = []
  for i in -1..<(stop - offset) {
    let row = if i < 0 { header } else { rows[i] }
    guard row.length() == widths.length() else {
      fail("inconsistent page width")
    }
    let cells = []
    for j, cell in row {
      let (text, w) = visible(cell, max_width)
      widths[j] = widths[j].max(w)
      cells.push((text, w))
    }
    table.push(cells)
  }
  let lines = []
  for i, row in table {
    let parts = []
    for j, cell in row {
      let pad = if j + 1 == row.length() { 0 } else { widths[j] - cell.1 }
      parts.push(cell.0 + " ".repeat(pad))
    }
    lines.push(parts.join(" | "))
    if i == 0 {
      lines.push(widths.map(n => "-".repeat(n.max(1))).join("-+-"))
    }
  }
  let first = if offset == stop { 0 } else { offset + 1 }
  lines.push("Rows \{first}–\{stop} of \{total}")
  lines.join("\n")
}
