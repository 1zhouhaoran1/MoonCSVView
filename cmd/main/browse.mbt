///|
/// Cached and bounded browsing share navigation. In rescan mode the file is
/// closed before the prompt; each page validates the complete current input.
async fn browse(
  path : String,
  opts : ScanOptions,
  data : @csvview.Table?,
) -> Unit {
  let mut search = opts.search
  let mut offset = opts.offset
  let mut cache : @csvview.Table? = None
  while true {
    let total = match data {
      None => scan_file(path, { ..opts, offset, search, })
      Some(table) => {
        let result = match cache {
          Some(found) => found
          None => {
            let found = @csvview.select(
              table,
              columns=opts.columns,
              filters=opts.filters,
              record_column?=opts.record_column,
              search?,
              scope?=opts.scope,
              ignore_case=opts.ignore_case,
              exact=opts.exact,
            )
            cache = Some(found)
            found
          }
        }
        println(
          @csvview.page(result, offset~, limit=opts.limit, max_width=opts.width),
        )
        result.rows.length()
      }
    }
    while true {
      @stdio.stderr.text.write(
        "[n]ext [p]rev first last g ROW /find w PATH [q]uit > ",
      )
      guard @stdio.stdin.text.read_line() is Some(line) else { return }
      if line.strip_prefix("/") is Some(term) {
        search = if term.is_empty() { None } else { Some(term.to_owned()) }
        cache = None
        offset = 0
        break
      }
      match line.trim().to_owned() {
        "q" | "quit" => return
        cmd if cmd.has_prefix("w ") => {
          let target = cmd[2:].trim().to_owned()
          try
            save_matches(
              path,
              { ..opts, search, },
              target,
              file_delimiter(target, opts.delimiter),
              cache,
            )
          catch {
            err => @stdio.stderr.text.write(diagnostic("save failed: \{err}"))
          } noraise {
            count => @stdio.stderr.text.write("Saved \{count} rows\n")
          }
          continue
        }
        "n" | "" => if total - offset > opts.limit { offset += opts.limit }
        "p" => offset = (offset - opts.limit).max(0)
        "first" => offset = 0
        "last" => offset = (total - 1).max(0) / opts.limit * opts.limit
        cmd if cmd.has_prefix("g ") => {
          guard decimal(cmd[2:].trim()) is Some(row) && row >= 1 && row <= total else {
            @stdio.stderr.text.write("No such row in \{total} matches\n")
            continue
          }
          offset = (row - 1) / opts.limit * opts.limit
        }
        _ => {
          @stdio.stderr.text.write("Unknown command\n")
          continue
        }
      }
      break
    }
  }
}
