///|
priv struct ScanOptions {
  delimiter : Char
  header : Bool
  ignore_case : Bool
  search : String
  scope : String?
  columns : Array[String]
  limit : Int32
  offset : Int32
  width : Int32
  stream : Bool
}

///|
/// Keep only the current decoder batch and the matching page. We keep reading
/// past the window to validate shape and compute the exact number of matches.
async fn scan_file(path : String, options : ScanOptions) -> Int32 {
  guard options.offset >= 0 &&
    options.limit >= 1 &&
    options.limit <= 1000 &&
    options.width >= 4 &&
    options.width <= 200 else {
    fail("offset must be nonnegative, limit 1–1000 and width 4–200")
  }
  if path == "-" {
    scan(@stdio.stdin.text, options)
  } else {
    let file = @fs.open(path, mode=ReadOnly)
    defer file.close()
    scan(@io.Utf8Reader(file), options)
  }
}

///|
async fn scan(reader : @io.Utf8Reader, opts : ScanOptions) -> Int32 {
  let decoder = @csvview.Decoder(delimiter=opts.delimiter)
  let mut plan : @csvview.Selector? = None
  let mut count = 0
  let mut matched = 0
  let kept = []
  while true {
    let part = reader.read()
    let rows = match part {
      Some(text) => decoder.feed(text)
      None => decoder.finish()
    }
    let pending = []
    for row in rows {
      count += 1
      let projection = match plan {
        Some(p) => p
        None => {
          let names = if opts.header {
            row
          } else {
            Array::makei(row.length(), i => "c\{i+1}")
          }
          let compiled = @csvview.selector(
            names,
            columns=opts.columns,
            search=opts.search,
            scope?=opts.scope,
            ignore_case=opts.ignore_case,
          )
          plan = Some(compiled)
          if opts.stream {
            pending.push(compiled.header)
          }
          if opts.header {
            continue
          }
          compiled
        }
      }
      if projection.project(row, count) is Some(cells) {
        if opts.stream {
          pending.push(cells)
        } else if matched >= opts.offset && kept.length() < opts.limit {
          kept.push(cells)
        }
        matched += 1
      }
    }
    if !pending.is_empty() {
      @stdio.stdout.text.write(
        @csvview.encode(pending, delimiter=opts.delimiter),
      )
    }
    if part is None {
      break
    }
  }
  guard plan is Some(projection) else { fail("empty input") }
  if !opts.stream {
    println(
      @csvview.window(
        projection.header,
        kept,
        opts.offset,
        matched,
        max_width=opts.width,
      ),
    )
  }
  matched
}
