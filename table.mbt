///|
pub struct Table {
  header : Array[String]
  rows : Array[Array[String]]
  priv first_record : Int32
  priv source_records : Array[Int32]?
}

///|
/// An unfiltered table has contiguous record numbers. A selection can have
/// gaps, even if the record column was not requested in the first projection.
fn Table::record_at(self : Table, index : Int32) -> Int32 {
  match self.source_records {
    Some(numbers) if index < numbers.length() => numbers[index]
    _ => self.first_record + index
  }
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
    source_records: None,
    first_record: if header {
      2
    } else {
      1
    },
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
  priv filters : Array[(Int32, Filter)]
  priv include_record : Bool
  priv position : Int32?
  priv needle : String?
  priv ignore_case : Bool
  priv exact : Bool
}

///|
/// Match a substring by default, or an entire field with exact=true. An
/// omitted search matches every row. An exact empty search finds empty cells.
/// All filters apply before projection. Set record_column to prepend the
/// logical record number supplied to project, using a fresh column name.
pub fn selector(
  header : Array[String],
  columns~ : Array[String] = [],
  search? : String,
  scope? : String,
  ignore_case~ : Bool = false,
  exact~ : Bool = false,
  filters~ : Array[Filter] = [],
  record_column? : String,
) -> Selector raise CsvError {
  guard !header.is_empty() else { raise EmptyInput }
  let indexes = columns.map(name => index_of(header, name))
  let names = if columns.is_empty() { header.copy() } else { columns.copy() }
  if record_column is Some(name) {
    guard !header.contains(name) else { raise AmbiguousColumn(name) }
    names.insert(0, name)
  }
  let filters = filters.map(filter => (index_of(header, filter.column), filter))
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
    header: names,
    size: header.length(),
    indexes,
    filters,
    include_record: record_column is Some(_),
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
  for pair in self.filters {
    let (index, filter) = pair
    if !(filter.accepts)(row[index], self.ignore_case) {
      return false
    }
  }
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
fn Selector::cells(
  self : Selector,
  row : Array[String],
  record : Int32,
) -> Array[String] {
  if !self.include_record && self.indexes.is_empty() {
    return row
  }
  let result = Array(capacity=self.header.length())
  if self.include_record {
    result.push(record.to_string())
  }
  if self.indexes.is_empty() {
    result.append(row)
  } else {
    for i in self.indexes {
      result.push(row[i])
    }
  }
  result
}

///|
/// Validate and filter the original row, then return only the requested cells.
pub fn Selector::project(
  self : Selector,
  row : Array[String],
  record : Int32,
) -> Array[String]? raise CsvError {
  if self.matches(row, record) {
    Some(self.cells(row, record))
  } else {
    None
  }
}

///|
/// Search original rows before projection, so matches can use a hidden column.
/// Record numbers refer to the original table even across repeated selections.
/// With a header, data starts at 2. Keep the order and length of rows intact
/// when relying on source positions.
pub fn select(
  data : Table,
  columns~ : Array[String] = [],
  search? : String,
  scope? : String,
  ignore_case~ : Bool = false,
  exact~ : Bool = false,
  filters~ : Array[Filter] = [],
  record_column? : String,
) -> Table raise CsvError {
  let plan = selector(
    data.header,
    columns~,
    search?,
    scope?,
    ignore_case~,
    exact~,
    filters~,
    record_column?,
  )
  let selected = []
  let positions = if search is Some(_) || !filters.is_empty() {
    Some([])
  } else {
    None
  }
  for i, row in data.rows {
    let record = data.record_at(i)
    if plan.project(row, record) is Some(result) {
      selected.push(result)
      if positions is Some(numbers) {
        numbers.push(record)
      }
    }
  }
  {
    ..data,
    header: plan.header,
    rows: selected,
    source_records: if positions is None {
      data.source_records
    } else {
      positions
    },
  }
}

///|
/// Write the header followed by all rows, preserving the selected column order.
pub fn export_table(
  data : Table,
  delimiter~ : Char = ',',
) -> String raise CsvError {
  let records = [data.header]
  for i, row in data.rows {
    check_width(data.record_at(i), data.header.length(), row.length())
    records.push(row)
  }
  encode(records, delimiter~)
}

///|
/// Approximate terminal display width for common CJK and emoji characters.
fn width(ch : Char) -> Int32 {
  let cp = ch.to_int()
  if (cp >= 0x0300 && cp <= 0x036f) ||
    (cp >= 0x1ab0 && cp <= 0x1aff) ||
    (cp >= 0x1dc0 && cp <= 0x1dff) ||
    (cp >= 0x200c && cp <= 0x200d) ||
    (cp >= 0x20d0 && cp <= 0x20ff) ||
    (cp >= 0xfe00 && cp <= 0xfe0f) ||
    (cp >= 0xfe20 && cp <= 0xfe2f) ||
    (cp >= 0x1f3fb && cp <= 0x1f3ff) {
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
  // Delay the last glyph until another positive-width glyph requires an
  // ellipsis. Combining marks at the right edge belong to the preceding base.
  let mut edge : StringBuilder? = None
  for ch in cell {
    let escaped = match ch {
      '\n' => Some("\\n")
      '\r' => Some("\\r")
      '\t' => Some("\\t")
      '\u200c' | '\u200d' => None
      _ => if ch.is_printable() { None } else { Some("?") }
    }
    let w = match escaped {
      Some(text) => text.length()
      None => width(ch)
    }
    if w > 0 && (edge is Some(_) || n + w > limit) {
      buffer.write_char('…')
      return (buffer.to_string(), n + 1)
    }
    if n + w == limit {
      edge = Some(StringBuilder())
    }
    let output = match edge {
      Some(tail) => tail
      None => {
        n += w
        buffer
      }
    }
    match escaped {
      Some(text) => output.write_string(text)
      None => output.write_char(ch)
    }
  }
  match edge {
    Some(tail) => (buffer.to_string() + tail.to_string(), limit)
    None => (buffer.to_string(), n)
  }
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
  guard !header.is_empty() else { raise EmptyInput }
  guard offset >= 0 && offset <= total && rows.length() <= total - offset else {
    raise InvalidPage("page offset out of range")
  }
  guard max_width >= 4 && max_width <= 200 && rows.length() <= 1000 else {
    raise InvalidPage("invalid page dimensions")
  }
  let stop = offset + rows.length()
  let widths = Array::make(header.length(), 1)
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
      lines.push(widths.map(n => "-".repeat(n)).join("-+-"))
    }
  }
  if rows.is_empty() {
    lines.push("Rows 0–0 of \{total}")
  } else {
    lines.push("Rows \{offset+1}–\{stop} of \{total}")
  }
  lines.join("\n")
}
