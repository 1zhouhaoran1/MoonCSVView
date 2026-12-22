///|
let usage =
  #|MoonCSVView — browse and filter CSV / TSV records
  #|  view   FILE [OPTIONS]   Print one page and the total match count
  #|  count  FILE [OPTIONS]   Validate all records and print the number of matches
  #|  browse FILE [OPTIONS]   Navigate and search interactively
  #|  export FILE [OPTIONS]   Write the header and all matches to stdout or a new file
  #|
  #|Input and selection
  #|  --tsv                 Read tab-separated fields (automatic for .tsv)
  #|  --no-header           Treat the first row as data and use c1, c2, ...
  #|  --search TEXT         Find a substring in any field
  #|  --in NAME             Search only this original column
  #|  --exact               Match a whole field, including whitespace
  #|  --where NAME OP VALUE Require a condition on an input column (repeat for AND)
  #|                        Text: eq ne contains prefix suffix
  #|                        Decimal: lt le gt ge (skip non-decimal cells)
  #|  --ignore-case         Compare lowercase text in searches and text conditions
  #|
  #|Count
  #|  --by NAME             Group matches by this column, repeat for a compound key
  #|                        Output follows the input format unless --output-format is set
  #|
  #|Output columns (view, browse and export)
  #|  --column NAME         Select an output column, repeat in display order
  #|  --record-column NAME  Prepend the source record number (header counts as 1)
  #|
  #|View and browse
  #|  --offset N            Skip N matches, starting at 0
  #|  --limit N             Rows per page (1–1000, default 20)
  #|  --width N             Maximum cell width (4–200, default 28)
  #|  --rescan              Browse only, reread the file on each page
  #|  Commands: n or Enter, p, first, last, g N (row), /TEXT, / (clear), q
  #|            where NAME OP VALUE adds a condition, filters lists active conditions
  #|            undo removes the last added condition, keeping command-line filters
  #|            w PATH saves all matches to a new file, regardless of page
  #|
  #|Export
  #|  --output PATH             Save to a new file after validation (.csv or .tsv)
  #|  --output-format csv|tsv   Override the output format, including file extensions
  #|  --stream                  Write batches to stdout before validation completes
  #|
  #|For view, count and export, use '-' as FILE to read UTF-8 from stdin.
  #|Use --version to print the MoonCSVView version.

///|
async fn run(args : ArrayView[String]) -> Unit {
  match args {
    [] | ["--help"] | ["-h"] | ["help"] => println(usage)
    ["--version"] | ["-V"] => println("MoonCSVView 0.2.0")
    [command, path, .. tail] => {
      let opts = parse_options(command, path, tail)
      match opts.action {
        View | Count | CountBy(..) | Export(..) => ignore(scan_file(path, opts))
        Save(target, delimiter~) =>
          ignore(save_matches(path, opts, target, delimiter, None))
        Browse(rescan=true) => browse(path, opts, None)
        Browse(rescan=false) => {
          let records = @csvview.parse(
            @fs.read_text(path),
            delimiter=opts.delimiter,
          )
          browse(path, opts, Some(@csvview.table(records, header=opts.header)))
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
/// Keep error text on one terminal line even when names come from untrusted data.
fn diagnostic(message : String) -> String {
  let text = StringBuilder()
  for ch in message {
    if !ch.is_printable() {
      text.write_char('?')
    } else {
      text.write_char(ch)
    }
  }
  "csvview: " + text.to_string() + "\n"
}

///|
async fn main {
  run(@env.args()[1:]) catch {
    UsageError(info) => {
      @stdio.stderr.text.write(diagnostic(info))
      @env.exit(2)
    }
    @io.MalformedText => {
      @stdio.stderr.text.write(diagnostic("invalid UTF-8 input"))
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write(diagnostic("\{err}"))
      @env.exit(1)
    }
  }
}
