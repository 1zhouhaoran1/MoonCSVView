///|
let usage =
  #|MoonCSVView — a line-oriented CSV / TSV browser
  #|  view   FILE   [OPTIONS]     Print one page
  #|  browse FILE   [OPTIONS]     n next, p previous, /TEXT search, / clear, q quit
  #|  export FILE   [OPTIONS]     Write all matching rows to stdout as CSV or TSV
  #|Use browse FILE --rescan to reread on navigation without caching the entire table.
  #|Use --stream with export to emit results in batches as the input arrives.
  #|Options: --tsv --no-header --column NAME (repeatable) --search TEXT
  #|         --in NAME --ignore-case --limit N --offset N --width N
  #|For view and export use '-' to read stdin. Files ending in .tsv use tabs.

///|
async fn run(args : ArrayView[String]) -> Unit {
  match args {
    [] | ["--help"] | ["-h"] | ["help"] => println(usage)
    ["view" | "browse" | "export", path, .. tail] => {
      let mut options = tail
      let mut tsv = path.to_lower().has_suffix(".tsv")
      let mut header = true
      let mut stream = false
      let mut rescan = false
      let mut ignore_case = false
      let mut search = ""
      let mut scope = None
      let columns = []
      let mut limit = 20
      let mut offset = 0
      let mut width = 28
      while !options.is_empty() {
        match options {
          ["--rescan", .. rest] if args[0] == "browse" => {
            rescan = true
            options = rest
          }
          ["--stream", .. rest] if args[0] == "export" => {
            stream = true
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
          ["--column", name, .. rest] => {
            columns.push(name)
            options = rest
          }
          ["--search", term, .. rest] => {
            search = term
            options = rest
          }
          ["--in", name, .. rest] => {
            scope = Some(name)
            options = rest
          }
          ["--limit", n, .. rest] if args[0] != "export" => {
            limit = @string.parse_int(n)
            options = rest
          }
          ["--offset", n, .. rest] if args[0] != "export" => {
            offset = @string.parse_int(n)
            options = rest
          }
          ["--width", n, .. rest] if args[0] != "export" => {
            width = @string.parse_int(n)
            options = rest
          }
          _ => fail("invalid or incomplete option: \{options[0]}")
        }
      }
      let delimiter = if tsv { '\t' } else { ',' }
      guard path != "-" || args[0] != "browse" else {
        fail("browse needs a file because stdin carries commands")
      }
      let opts = ScanOptions::{
        delimiter,
        header,
        ignore_case,
        search,
        scope,
        columns,
        limit,
        offset,
        width,
        stream,
      }
      if args[0] == "view" || stream {
        ignore(scan_file(path, opts))
        return
      }
      if rescan {
        browse(path, opts, None)
        return
      }
      let input = if path == "-" {
        @stdio.stdin.text.read_all()
      } else {
        @fs.read_text(path)
      }
      let data = @csvview.table(@csvview.parse(input, delimiter~), header~)
      if args[0] == "export" {
        let result = @csvview.select(
          data,
          columns~,
          search~,
          scope?,
          ignore_case~,
        )
        @stdio.stdout.text.write(@csvview.export_table(result, delimiter~))
      } else {
        browse(path, opts, Some(data))
      }
    }
    _ => {
      @stdio.stderr.text.write(usage + "\n")
      @env.exit(2)
    }
  }
}

///|
async fn main {
  run(@env.args()[1:]) catch {
    err => {
      @stdio.stderr.text.write("\{err}\n")
      @env.exit(1)
    }
  }
}
