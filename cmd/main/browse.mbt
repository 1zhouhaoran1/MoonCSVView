///|
priv struct BrowserPage {
  total : Int32
  selected : @csvview.Table?
}

///|
/// Keep the selection only for the cached browser. A rescan closes the file
/// before prompting and validates even the rows outside the current page.
async fn show_page(
  path : String,
  opts : ScanOptions,
  data : @csvview.Table?,
  cache : @csvview.Table?,
  streams : Streams,
) -> BrowserPage {
  guard data is Some(table) else {
    return {
      total: scan_file(path, opts, streams.input, streams.output),
      selected: None,
    }
  }
  let result = match cache {
    Some(found) => found
    None =>
      @csvview.select(
        table,
        columns=opts.columns,
        filters=opts.filters,
        record_column?=opts.record_column,
        search?=opts.search,
        scope?=opts.scope,
        ignore_case=opts.ignore_case,
        exact=opts.exact,
      )
  }
  streams.output.write(
    @csvview.page(
      result,
      offset=opts.offset,
      limit=opts.limit,
      max_width=opts.width,
    ) +
    "\n",
  )
  { total: result.rows.length(), selected: Some(result), }
}

///|
/// A name with spaces may be double-quoted, with doubled quotes inside it.
fn filter_column(args : StringView) -> (String, StringView) raise UsageError {
  guard args.strip_prefix("\"") is Some(quoted) else {
    guard args.split_once(" ") is Some((column, rest)) && !column.is_empty() else {
      raise UsageError("expected where NAME OP VALUE")
    }
    return (column.to_owned(), rest)
  }
  let name = StringBuilder()
  let mut part = quoted
  while part.split_once("\"") is Some((before, after)) {
    name.write_stringview(before)
    if after.strip_prefix(" ") is Some(rest) {
      return (name.to_string(), rest)
    }
    guard after.strip_prefix("\"") is Some(more) else { break }
    name.write_char('"')
    part = more
  }
  raise UsageError("expected a closing quote and a space after the column name")
}

///|
/// The operand is literal, including leading and trailing spaces.
fn interactive_filter(args : StringView) -> @csvview.Filter raise UsageError {
  let (column, rest) = filter_column(args)
  guard rest.split_once(" ") is Some((op, value)) && !op.is_empty() else {
    raise UsageError("expected where NAME OP VALUE")
  }
  parse_filter(column, op.to_owned(), value.to_owned())
}

///|
fn describe_filters(opts : ScanOptions, fixed : Int32) -> String {
  let messages = []
  for i, filter in opts.filters {
    let source = if i < fixed { "fixed" } else { "added" }
    let op = match filter.op {
      Eq => "eq"
      Ne => "ne"
      Contains => "contains"
      Prefix => "prefix"
      Suffix => "suffix"
      Lt => "lt"
      Le => "le"
      Gt => "gt"
      Ge => "ge"
    }
    let name = filter.column.escape(quote=true)
    let value = filter.value.escape(quote=true)
    messages.push("\{source} \{name} \{op} \{value}")
  }
  if opts.search is Some(term) {
    let scope = match opts.scope {
      Some(name) => name.escape(quote=true)
      None => "any column"
    }
    let op = if opts.exact { "eq" } else { "contains" }
    messages.push("search \{scope} \{op} \{term.escape(quote=true)}")
  }
  if messages.is_empty() {
    return "No active filters\n"
  }
  if opts.ignore_case {
    messages.push("Text comparisons ignore case")
  }
  messages.join("\n") + "\n"
}

///|
async fn browse(
  path : String,
  initial : ScanOptions,
  data : @csvview.Table?,
  streams : Streams,
) -> Unit {
  let fixed = initial.filters.length()
  let mut opts = initial
  let mut page = show_page(path, opts, data, None, streams)
  while true {
    streams.errors.write(
      "n p first last g ROW /find where filters undo w PATH q > ",
    )
    guard streams.input.read_line() is Some(line) else { return }
    let mut next = opts
    let mut cache = page.selected
    if line.strip_prefix("/") is Some(term) {
      let search = if term.is_empty() { None } else { Some(term.to_owned()) }
      next = { ..opts, search, offset: 0, }
      cache = None
    } else if line.strip_prefix("where ") is Some(args) {
      let filter = interactive_filter(args) catch {
        UsageError(info) => {
          streams.errors.write(diagnostic(info))
          continue
        }
      }
      let filters = opts.filters.copy()
      filters.push(filter)
      next = { ..opts, filters, offset: 0, }
      cache = None
    } else {
      let total = page.total
      match line.trim().to_owned() {
        "q" | "quit" => return
        "filters" => {
          streams.errors.write(describe_filters(opts, fixed))
          continue
        }
        "undo" => {
          let size = opts.filters.length()
          guard size > fixed else {
            streams.errors.write("No added filter to undo\n")
            continue
          }
          next = {
            ..opts,
            filters: opts.filters[:size - 1].to_owned(),
            offset: 0,
          }
          cache = None
        }
        cmd if cmd.has_prefix("w ") => {
          let target = cmd[2:].trim().to_owned()
          try
            save_matches(
              path,
              opts,
              target,
              file_delimiter(target, opts.delimiter),
              page.selected,
              streams.input,
            )
          catch {
            err =>
              streams.errors.write(
                diagnostic("save failed: \{failure_message(err)}"),
              )
          } noraise {
            count => streams.errors.write("Saved \{count} rows\n")
          }
          continue
        }
        "n" | "" =>
          if total - opts.offset > opts.limit {
            next = { ..opts, offset: opts.offset + opts.limit, }
          }
        "p" => next = { ..opts, offset: (opts.offset - opts.limit).max(0), }
        "first" => next = { ..opts, offset: 0, }
        "last" =>
          next = {
            ..opts,
            offset: (total - 1).max(0) / opts.limit * opts.limit,
          }
        cmd if cmd.has_prefix("g ") => {
          guard decimal(cmd[2:].trim()) is Some(row) && row >= 1 && row <= total else {
            streams.errors.write("No such row in \{total} matches\n")
            continue
          }
          next = { ..opts, offset: (row - 1) / opts.limit * opts.limit, }
        }
        _ => {
          streams.errors.write("Unknown command\n")
          continue
        }
      }
    }
    // Commit a change only once it binds to the original header. A typo
    // must not disturb an existing page, filter history or saved selection.
    let displayed = show_page(path, next, data, cache, streams) catch {
      @csvview.UnknownColumn(_) | @csvview.AmbiguousColumn(_) as err => {
        streams.errors.write(diagnostic("\{err}"))
        continue
      }
      err => raise err
    }
    page = displayed
    opts = next
  }
}
