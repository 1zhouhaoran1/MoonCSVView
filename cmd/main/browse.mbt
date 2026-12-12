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
              search~,
              scope?=opts.scope,
              ignore_case=opts.ignore_case,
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
    @stdio.stderr.text.write("[n]ext [p]rev /find [q]uit > ")
    guard @stdio.stdin.text.read_line() is Some(line) else { break }
    match line.trim().to_owned() {
      "q" | "quit" => break
      "n" | "" => if total - offset > opts.limit { offset += opts.limit }
      "p" => offset = (offset - opts.limit).max(0)
      cmd if cmd.has_prefix("/") => {
        search = cmd[1:].to_owned()
        cache = None
        offset = 0
      }
      _ => @stdio.stderr.text.write("Unknown command\n")
    }
  }
}
