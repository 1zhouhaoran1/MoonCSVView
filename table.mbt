///|
pub struct Table {
  header : Array[String]
  rows : Array[Array[String]]
}

///|
fn names_for(first : Array[String], header : Bool) -> Array[String] {
  if header {
    first
  } else {
    Array::makei(first.length(), i => "c\{i+1}")
  }
}

///|
fn check_width(
  record : Int32,
  expected : Int32,
  actual : Int32,
) -> Unit raise CsvError {
  guard actual == expected else {
    raise WidthMismatch(record~, expected~, actual~)
  }
}

///|
/// Validate a rectangular table. When header is false, columns are named c1, c2, ...
pub fn table(
  records : Array[Array[String]],
  header~ : Bool = true,
) -> Table raise CsvError {
  guard !records.is_empty() && !records[0].is_empty() else { raise EmptyInput }
  let width = records[0].length()
  for i, row in records {
    check_width(i + 1, width, row.length())
  }
  {
    header: names_for(records[0], header),
    rows: if header {
      records[1:].to_owned()
    } else {
      records
    },
  }
}

///|
fn index_of(header : Array[String], name : String) -> Int32 raise CsvError {
  let mut index = -1
  for i, column in header {
    if column == name {
      guard index < 0 else { raise AmbiguousColumn(name) }
      index = i
    }
  }
  guard index >= 0 else { raise UnknownColumn(name) }
  index
}

///|
/// Bind the projection and filter once to the input header, before reading rows.
pub struct Selector {
  header : Array[String]
  priv size : Int32
  priv indexes : Array[Int32]
  priv position : Int32?
  priv needle : String?
  priv ignore_case : Bool
  priv exact : Bool
}

///|
/// Match a substring by default, or an entire field with exact=true. An
/// omitted search matches every row. An exact empty search finds empty cells.
pub fn selector(
  header : Array[String],
  columns~ : Array[String] = [],
  search? : String,
  scope? : String,
  ignore_case~ : Bool = false,
  exact~ : Bool = false,
) -> Selector raise CsvError {
  guard !header.is_empty() else { raise EmptyInput }
  let indexes = columns.map(name => index_of(header, name))
  let position = match scope {
    Some(field) => Some(index_of(header, field))
    None => None
  }
  let needle = match search {
    Some("") if !exact => None
    Some(text) if ignore_case => Some(text.to_lower())
    _ => search
  }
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
    exact,
  }
}

///|
/// Check the width even when the filter rejects a row. A caller counting
/// matches can use this without allocating a projected row.
pub fn Selector::matches(
  self : Selector,
  row : Array[String],
  record : Int32,
) -> Bool raise CsvError {
  check_width(record, self.size, row.length())
  guard self.needle is Some(needle) else { return true }
  fn test_field(value : String) -> Bool {
    let text = if self.ignore_case { value.to_lower() } else { value }
    if self.exact {
      text == needle
    } else {
      text.contains(needle)
    }
  }
  match self.position {
    Some(i) => test_field(row[i])
    None => row.any(test_field)
  }
}

///|
fn Selector::cells(self : Selector, row : Array[String]) -> Array[String] {
  if self.indexes.is_empty() {
    row
  } else {
    self.indexes.map(i => row[i])
  }
}

///|
/// Validate and filter the original row, then return only the requested cells.
pub fn Selector::project(
  self : Selector,
  row : Array[String],
  record : Int32,
) -> Array[String]? raise CsvError {
  if self.matches(row, record) {
    Some(self.cells(row))
  } else {
    None
  }
}

///|
/// Search original rows before projection, so matches can use a hidden column.
pub fn select(
  data : Table,
  columns~ : Array[String] = [],
  search? : String,
  scope? : String,
  ignore_case~ : Bool = false,
  exact~ : Bool = false,
) -> Table raise CsvError {
  let plan = selector(
    data.header,
    columns~,
    search?,
    scope?,
    ignore_case~,
    exact~,
  )
  let selected = []
  for i, row in data.rows {
    if plan.project(row, i + 2) is Some(result) {
      selected.push(result)
    }
  }
  { header: plan.header, rows: selected, }
}

///|
/// Write the header followed by all rows, preserving the selected column order.
pub fn export_table(
  data : Table,
  delimiter~ : Char = ',',
) -> String raise CsvError {
  let records = [data.header]
  for i, row in data.rows {
    check_width(i + 2, data.header.length(), row.length())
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
) -> String raise CsvError {
  guard offset >= 0 && offset <= data.rows.length() else {
    raise InvalidPage("page offset out of range")
  }
  guard limit >= 1 && limit <= 1000 && max_width >= 4 && max_width <= 200 else {
    raise InvalidPage("limit must be 1–1000 and width 4–200")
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
) -> String raise CsvError {
  guard offset >= 0 && offset <= total && rows.length() <= total - offset else {
    raise InvalidPage("page offset out of range")
  }
  guard max_width >= 4 && max_width <= 200 && rows.length() <= 1000 else {
    raise InvalidPage("invalid page dimensions")
  }
  let stop = offset + rows.length()
  let widths = Array::make(header.length(), 0)
  let table = []
  for i in -1..<(stop - offset) {
    let row = if i < 0 { header } else { rows[i] }
    guard row.length() == widths.length() else {
      raise InvalidPage("inconsistent page width")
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
  if rows.is_empty() {
    lines.push("Rows 0–0 of \{total}")
  } else {
    lines.push("Rows \{offset+1}–\{stop} of \{total}")
  }
  lines.join("\n")
}
