///|
priv enum Action {
  View
  Browse(rescan~ : Bool)
  Export(delimiter~ : Char, stream~ : Bool)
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
fn parse_options(
  command : String,
  path : String,
  tail : ArrayView[String],
) -> ScanOptions raise UsageError {
  guard path != "-" || command != "browse" else {
    raise UsageError("browse needs a file because stdin carries commands")
  }
  let mut options = tail
  let mut tsv = path.to_lower().has_suffix(".tsv")
  let mut output = None
  let mut header = true
  let mut stream = false
  let mut rescan = false
  let mut ignore_case = false
  let mut exact = false
  let mut search = None
  let mut scope = None
  let columns = []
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
      ["--output-format", format, .. rest] if command == "export" => {
        output = match format {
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
      ["--column", name, .. rest] => {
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
      ["--limit", n, .. rest] if command != "export" => {
        guard decimal(n) is Some(value) && value >= 1 && value <= 1000 else {
          raise UsageError("--limit expects an integer from 1 to 1000")
        }
        limit = value
        options = rest
      }
      ["--offset", n, .. rest] if command != "export" => {
        guard decimal(n) is Some(value) else {
          raise UsageError("--offset expects a nonnegative integer")
        }
        offset = value
        options = rest
      }
      ["--width", n, .. rest] if command != "export" => {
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
    "browse" => Browse(rescan~)
    "export" => Export(delimiter=output.unwrap_or(delimiter), stream~)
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
    limit,
    offset,
    width,
  }
}
