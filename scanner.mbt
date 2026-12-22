///|
/// Incrementally decode a rectangular table, filter the original fields, and
/// project matching rows. Only the unfinished record and the bound selector
/// are retained between calls. Discard the scanner after any error.
struct Scanner {
  decoder : Decoder
  has_header : Bool
  bind : (Array[String]) -> Selector raise CsvError
  offset : Int32
  limit : Int32?
  mut plan : Selector?
  mut records : Int32
  mut hits : Int32
  mut closed : Bool
}

///|
/// With header=false, c1, c2, ... are assigned without dropping the first row.
/// Offset and limit apply to matches only. Rows outside this window are still
/// checked and counted, but no projected arrays are built for them.
/// Filters are combined with the search. An optional record_column prepends
/// the input record number, counting the header and skipping no logical rows.
pub fn Scanner::Scanner(
  delimiter~ : Char = ',',
  header~ : Bool = true,
  columns~ : Array[String] = [],
  search? : String,
  scope? : String,
  ignore_case~ : Bool = false,
  exact~ : Bool = false,
  filters~ : Array[Filter] = [],
  record_column? : String,
  offset~ : Int32 = 0,
  limit? : Int32,
) -> Scanner raise CsvError {
  guard offset >= 0 && !(limit is Some(n) && n < 1) else {
    raise InvalidPage("offset must be nonnegative and limit must be positive")
  }
  let columns = columns.copy()
  let filters = filters.copy()
  {
    decoder: Decoder(delimiter~),
    has_header: header,
    bind: names => {
      selector(
        names,
        columns~,
        search?,
        scope?,
        ignore_case~,
        exact~,
        filters~,
        record_column?,
      )
    },
    offset,
    limit,
    plan: None,
    records: 0,
    hits: 0,
    closed: false,
  }
}

///|
/// The projected column names become available after the first complete
/// input record, even if no data row matches. The returned array is a copy.
pub fn Scanner::header(self : Scanner) -> Array[String]? {
  self.plan.map(plan => plan.header.copy())
}

///|
/// Number of matching data records so far, including those outside the window.
pub fn Scanner::matched(self : Scanner) -> Int32 {
  self.hits
}

///|
fn Scanner::process(
  self : Scanner,
  records : Array[Array[String]],
) -> Array[Array[String]] raise CsvError {
  let selected = []
  for row in records {
    self.records += 1
    let plan = match self.plan {
      Some(plan) => plan
      None => {
        let plan = (self.bind)(names_for(row, self.has_header))
        self.plan = Some(plan)
        if self.has_header {
          continue
        }
        plan
      }
    }
    if plan.matches(row, self.records) {
      let index = self.hits - self.offset
      if index >= 0 && !(self.limit is Some(n) && index >= n) {
        selected.push(plan.cells(row, self.records))
      }
      self.hits += 1
    }
  }
  selected
}

///|
/// Return newly completed, selected data rows. The header is never emitted as
/// data. Call finish once at EOF, even if the requested page is already full.
pub fn Scanner::feed(
  self : Scanner,
  chunk : String,
) -> Array[Array[String]] raise CsvError {
  guard !self.closed else { raise Closed }
  self.closed = true
  let selected = self.process(self.decoder.feed(chunk))
  self.closed = false
  selected
}

///|
/// Consume the final record with or without a newline, then check that the
/// input was nonempty and that the offset did not exceed the number of matches.
pub fn Scanner::finish(self : Scanner) -> Array[Array[String]] raise CsvError {
  guard !self.closed else { raise Closed }
  self.closed = true
  let selected = self.process(self.decoder.finish())
  guard self.plan is Some(_) else { raise EmptyInput }
  guard self.offset <= self.hits else {
    raise InvalidPage("page offset out of range")
  }
  selected
}
