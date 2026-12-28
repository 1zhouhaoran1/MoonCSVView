///|
async fn scan_file(
  path : String,
  opts : ScanOptions,
  input : @io.Utf8Reader,
  writer : @io.Utf8Writer,
) -> Int32 {
  if path == "-" {
    scan(input, opts, writer)
  } else {
    let file = @fs.open(path, mode=ReadOnly)
    defer file.close()
    // Prime a reusable file buffer instead of issuing a read per ~1 KiB.
    // A short final block remains buffered on UnexpectedEof. Leave stdin alone
    // so a streaming pipeline can emit results before a full block arrives.
    ignore(file.peek_at_least(64 * 1024)) catch {
      @io.UnexpectedEof => ()
      err => raise err
    }
    scan(@io.Utf8Reader(file), opts, writer)
  }
}

///|
/// Pages retain just the requested window. A validated export buffers encoded
/// matches until EOF, whereas a streaming export writes each batch immediately.
async fn scan(
  reader : @io.Utf8Reader,
  opts : ScanOptions,
  writer : @io.Utf8Writer,
) -> Int32 {
  let limit = match opts.action {
    Export(..) | CountBy(..) => None
    // The first matching row is discarded with its batch. Skip all later
    // projections while still validating and counting through EOF.
    Count => Some(1)
    _ => Some(opts.limit)
  }
  let scanner = @csvview.Scanner(
    delimiter=opts.delimiter,
    header=opts.header,
    columns=opts.columns,
    search?=opts.search,
    scope?=opts.scope,
    filters=opts.filters,
    record_column?=opts.record_column,
    ignore_case=opts.ignore_case,
    exact=opts.exact,
    offset=opts.offset,
    limit?,
  )
  let kept = []
  let buffered = []
  let groups : Map[Array[String], Int32] = Map([])
  let mut need_header = true
  while true {
    let part = reader.read()
    let rows = match part {
      Some(text) => scanner.feed(text)
      None => scanner.finish()
    }
    match opts.action {
      Count => ()
      CountBy(..) =>
        for row in rows {
          groups[row] = groups.get_or_default(row, 0) + 1
        }
      Export(delimiter~, stream~) => {
        if need_header && scanner.header() is Some(names) {
          rows.insert(0, names)
          need_header = false
        }
        if !rows.is_empty() {
          let batch = @csvview.encode(rows, delimiter~)
          if stream {
            writer.write(batch)
          } else {
            buffered.push(batch)
          }
        }
      }
      _ => kept.append(rows)
    }
    if part is None {
      break
    }
  }
  let total = scanner.matched()
  match opts.action {
    Count => writer.write("\{total}\n")
    CountBy(delimiter~) => write_counts(writer, opts.columns, groups, delimiter)
    Export(..) =>
      for batch in buffered {
        writer.write(batch)
      }
    _ => {
      guard scanner.header() is Some(names) else { raise @csvview.EmptyInput }
      let page = @csvview.window(
        names,
        kept,
        opts.offset,
        total,
        max_width=opts.width,
      )
      writer.write(page + "\n")
    }
  }
  total
}

///|
/// Defer all output until validation succeeds. Map iteration preserves the
/// first sighting of each tuple. Never mutate a key while it's in the map.
async fn write_counts(
  writer : @io.Utf8Writer,
  columns : Array[String],
  groups : Map[Array[String], Int32],
  delimiter : Char,
) -> Unit {
  let header = columns.copy()
  let mut label = "count"
  while header.contains(label) {
    label += "_"
  }
  header.push(label)
  let batch = [header]
  for key, count in groups {
    let row = key.copy()
    row.push(count.to_string())
    batch.push(row)
    if batch.length() == 256 {
      writer.write(@csvview.encode(batch, delimiter~))
      batch.clear()
    }
  }
  if !batch.is_empty() {
    writer.write(@csvview.encode(batch, delimiter~))
  }
}
