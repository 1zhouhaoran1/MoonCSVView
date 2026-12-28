///|
priv suberror SaveError {
  AlreadyPresent(String)
}

///|
impl Show for SaveError with fn output(self, logger) {
  let AlreadyPresent(name) = self
  logger.write_string("file already exists: \{name}")
}

///|
/// Cache mode saves the exact selected snapshot. Encode in groups to avoid
/// allocating a second string as large as the whole table.
async fn write_cached(
  table : @csvview.Table,
  delimiter : Char,
  writer : @io.Utf8Writer,
) -> Int32 {
  writer.write(@csvview.encode([table.header], delimiter~))
  let count = table.rows.length()
  let mut start = 0
  while start < count {
    let stop = start + (count - start).min(256)
    writer.write(@csvview.encode(table.rows[start:stop].to_owned(), delimiter~))
    start = stop
  }
  count
}

///|
/// Write a sibling file exclusively and publish it only after the last record
/// and all writes succeed. Never remove a staging file we did not create.
async fn save_matches(
  path : String,
  opts : ScanOptions,
  target : String,
  delimiter : Char,
  cached : @csvview.Table?,
  input : @io.Utf8Reader,
) -> Int32 {
  if @fs.exists(target) {
    raise AlreadyPresent(target)
  }
  let staging = target + ".csvview.part"
  let file = @fs.create(staging, allow_existing=false, permission=0o600) catch {
    @os_error.OsError(AlreadyExists, ..) => raise AlreadyPresent(staging)
    err => raise err
  }
  errdefer @fs.remove(staging, allow_missing=true)
  let count = {
    defer file.close()
    let writer = @io.Utf8Writer(file)
    let rows = match cached {
      Some(result) => write_cached(result, delimiter, writer)
      None =>
        scan_file(
          path,
          { ..opts, action: Export(delimiter~, stream=true), offset: 0, },
          input,
          writer,
        )
    }
    file.sync()
    rows
  }
  @fs.rename(staging, target, replace=false) catch {
    @os_error.OsError(AlreadyExists, ..) => raise AlreadyPresent(target)
    err => raise err
  }
  count
}
