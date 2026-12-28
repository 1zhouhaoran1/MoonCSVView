///|
priv enum Action {
  View
  Count
  CountBy(delimiter~ : Char)
  Browse(rescan~ : Bool)
  Export(delimiter~ : Char, stream~ : Bool)
  Save(String, delimiter~ : Char)
}

///|
priv struct ScanOptions {
  action : Action
  delimiter : Char
  header : Bool
  ignore_case : Bool
  exact : Bool
  search : String?
  scope : String?
  columns : Array[String]
  filters : Array[@csvview.Filter]
  record_column : String?
  limit : Int32
  offset : Int32
  width : Int32
}

///|
priv suberror UsageError {
  UsageError(String)
}

///|
fn decimal(value : StringView) -> Int32? {
  guard !value.is_empty() && value.iter().all(ch => ch.is_ascii_digit()) else {
    return None
  }
  Some(@string.parse_int(value, radix=10)) catch {
    _ => None
  }
}

///|
fn file_delimiter(path : String, fallback : Char) -> Char {
  let name = path.to_lower()
  if name.has_suffix(".csv") {
    ','
  } else if name.has_suffix(".tsv") {
    '\t'
  } else {
    fallback
  }
}

///|
fn parse_filter(
  name : String,
  op : String,
  value : String,
) -> @csvview.Filter raise UsageError {
  let operator : @csvview.FilterOp = match op {
    "eq" => Eq
    "ne" => Ne
    "contains" => Contains
    "prefix" => Prefix
    "suffix" => Suffix
    "lt" => Lt
    "le" => Le
    "gt" => Gt
    "ge" => Ge
    _ =>
      raise UsageError(
        "unknown --where operator '\{op}' (eq ne contains prefix suffix lt le gt ge)",
      )
  }
  @csvview.Filter(name, operator, value) catch {
    err => raise UsageError("--where: \{err}")
  }
}

///|
fn parse_options(
  command : String,
  path : String,
  tail : ArrayView[String],
) -> ScanOptions raise UsageError {
  guard !path.is_empty() && !path.has_prefix("--") else {
    raise UsageError("\{command} expects FILE before any options")
  }
  guard path != "-" || command != "browse" else {
    raise UsageError("browse needs a file because stdin carries commands")
  }
  let mut options = tail
  let mut tsv = path.to_lower().has_suffix(".tsv")
  let mut output_format = None
  let mut target = None
  let mut header = true
  let mut stream = false
  let mut rescan = false
  let mut ignore_case = false
  let mut exact = false
  let mut search = None
  let mut scope = None
  let columns = []
  let filters = []
  let mut record_column = None
  let paged = command == "view" || command == "browse"
  let mut limit = 20
  let mut offset = 0
  let mut width = 28
  while !options.is_empty() {
    match options {
      ["--rescan", .. rest] if command == "browse" => {
        rescan = true
        options = rest
      }
      ["--stream", .. rest] if command == "export" => {
        stream = true
        options = rest
      }
      ["--output", filename, .. rest] if command == "export" => {
        guard target is None &&
          !filename.trim().is_empty() &&
          !filename.has_prefix("--") else {
          raise UsageError("--output expects a single file path")
        }
        target = Some(filename)
        options = rest
      }
      ["--output-format", format, .. rest] if command == "export" ||
        command == "count" => {
        output_format = match format {
          "csv" => Some(',')
          "tsv" => Some('\t')
          _ => raise UsageError("--output-format expects csv or tsv")
        }
        options = rest
      }
      ["--tsv", .. rest] => {
        tsv = true
        options = rest
      }
      ["--no-header", .. rest] => {
        header = false
        options = rest
      }
      ["--ignore-case", .. rest] => {
        ignore_case = true
        options = rest
      }
      ["--exact", .. rest] => {
        exact = true
        options = rest
      }
      ["--where", name, op, value, .. rest] => {
        filters.push(parse_filter(name, op, value))
        options = rest
      }
      ["--where", ..] => raise UsageError("--where expects NAME OP VALUE")
      ["--record-column", name, .. rest] if command != "count" => {
        guard record_column is None &&
          !name.trim().is_empty() &&
          !name.has_prefix("--") else {
          raise UsageError("--record-column expects one nonempty name")
        }
        record_column = Some(name)
        options = rest
      }
      ["--column", name, .. rest] if command != "count" => {
        columns.push(name)
        options = rest
      }
      ["--by", name, .. rest] if command == "count" => {
        guard !columns.contains(name) else {
          raise UsageError("duplicate --by column: \{name}")
        }
        columns.push(name)
        options = rest
      }
      ["--search", term, .. rest] => {
        search = Some(term)
        options = rest
      }
      ["--in", name, .. rest] => {
        scope = Some(name)
        options = rest
      }
      ["--limit", n, .. rest] if paged => {
        guard decimal(n) is Some(value) && value >= 1 && value <= 1000 else {
          raise UsageError("--limit expects an integer from 1 to 1000")
        }
        limit = value
        options = rest
      }
      ["--offset", n, .. rest] if paged => {
        guard decimal(n) is Some(value) else {
          raise UsageError("--offset expects a nonnegative integer")
        }
        offset = value
        options = rest
      }
      ["--width", n, .. rest] if paged => {
        guard decimal(n) is Some(value) && value >= 4 && value <= 200 else {
          raise UsageError("--width expects an integer from 4 to 200")
        }
        width = value
        options = rest
      }
      _ =>
        raise UsageError(
          "invalid or incomplete option for \{command}: \{options[0]}",
        )
    }
  }
  let delimiter = if tsv { '\t' } else { ',' }
  let action = match command {
    "view" => View
    "count" if !columns.is_empty() =>
      CountBy(delimiter=output_format.unwrap_or(delimiter))
    "count" if output_format is Some(_) =>
      raise UsageError("count needs --by when using --output-format")
    "count" => Count
    "browse" => Browse(rescan~)
    "export" =>
      match target {
        None | Some("-") =>
          Export(delimiter=output_format.unwrap_or(delimiter), stream~)
        Some(name) =>
          Save(
            name,
            delimiter=output_format.unwrap_or(file_delimiter(name, delimiter)),
          )
      }
    _ => raise UsageError("unknown command: \{command}")
  }
  {
    action,
    delimiter,
    header,
    ignore_case,
    exact,
    search,
    scope,
    columns,
    filters,
    record_column,
    limit,
    offset,
    width,
  }
}
