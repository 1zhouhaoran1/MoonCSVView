///|
async fn scan_file(path : String, opts : ScanOptions) -> Int32 {
  if path == "-" {
    scan(@stdio.stdin.text, opts)
  } else {
    let file = @fs.open(path, mode=ReadOnly)
    defer file.close()
    scan(@io.Utf8Reader(file), opts)
  }
}

///|
/// Pages retain just the requested window. A validated export buffers encoded
/// matches until EOF, whereas a streaming export writes each batch immediately.
async fn scan(reader : @io.Utf8Reader, opts : ScanOptions) -> Int32 {
  let limit = match opts.action {
    Export(..) => None
    _ => Some(opts.limit)
  }
  let scanner = @csvview.Scanner(
    delimiter=opts.delimiter,
    header=opts.header,
    columns=opts.columns,
    search?=opts.search,
    scope?=opts.scope,
    ignore_case=opts.ignore_case,
    exact=opts.exact,
    offset=opts.offset,
    limit?,
  )
  let kept = []
  let buffered = []
  let mut need_header = true
  while true {
    let part = reader.read()
    let rows = match part {
      Some(text) => scanner.feed(text)
      None => scanner.finish()
    }
    match opts.action {
      Export(delimiter~, stream~) => {
        if need_header && scanner.header() is Some(names) {
          rows.insert(0, names)
          need_header = false
        }
        if !rows.is_empty() {
          let batch = @csvview.encode(rows, delimiter~)
          if stream {
            @stdio.stdout.text.write(batch)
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
    Export(..) =>
      for batch in buffered {
        @stdio.stdout.text.write(batch)
      }
    _ => {
      guard scanner.header() is Some(names) else { raise @csvview.EmptyInput }
      println(
        @csvview.window(names, kept, opts.offset, total, max_width=opts.width),
      )
    }
  }
  total
}
