///|
let usage =
  #|MoonCSVView — a line-oriented CSV / TSV browser
  #|  view   FILE   [OPTIONS]     Print one page
  #|  browse FILE   [OPTIONS]     n next, p previous, /TEXT search, / clear, q quit
  #|  export FILE   [OPTIONS]     Write all matching rows to stdout as CSV or TSV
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
      let mut ignore_case = false
      let mut search = ""
      let mut scope = None
      let columns = []
      let mut limit = 20
      let mut offset = 0
      let mut width = 28
      while !options.is_empty() {
        match options {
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
      if args[0] == "view" || stream {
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
        scan_file(path, opts)
        return
      }
      let input = if path == "-" {
        @stdio.stdin.text.read_all()
      } else {
        @fs.read_text(path)
      }
      let data = @csvview.table(@csvview.parse(input, delimiter~), header~)
      let mut result = @csvview.select(
        data,
        columns~,
        search~,
        scope?,
        ignore_case~,
      )
      if args[0] == "export" {
        @stdio.stdout.text.write(@csvview.export_table(result, delimiter~))
        return
      }
      while true {
        println(@csvview.page(result, offset~, limit~, max_width=width))
        @stdio.stderr.text.write("[n]ext [p]rev /find [q]uit > ")
        guard @stdio.stdin.text.read_line() is Some(line) else { break }
        match line.trim().to_owned() {
          "q" | "quit" => break
          "n" | "" =>
            if result.rows.length() - offset > limit {
              offset += limit
            }
          "p" => offset = (offset - limit).max(0)
          cmd if cmd.has_prefix("/") => {
            search = cmd[1:].to_owned()
            result = @csvview.select(
              data,
              columns~,
              search~,
              scope?,
              ignore_case~,
            )
            offset = 0
          }
          _ => @stdio.stderr.text.write("Unknown command\n")
        }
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
