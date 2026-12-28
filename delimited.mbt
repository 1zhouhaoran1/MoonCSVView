///|
priv enum State {
  Start
  Plain
  Quoted
  Closed
}

///|
fn valid_separator(delimiter : Char) -> Unit raise CsvError {
  guard delimiter != '"' &&
    delimiter != '\n' &&
    delimiter != '\r' &&
    delimiter != '\uFEFF' &&
    delimiter != '\u0000' else {
    raise InvalidDelimiter
  }
}

///|
/// A decoder keeps only the unfinished record between UTF-8 text chunks. Once
/// an error occurs, discard the decoder instead of guessing where to resume.
struct Decoder {
  delimiter : Char
  mut state : State
  mut row : Array[String]
  cell : StringBuilder
  mut cr : Bool
  mut first : Bool
  mut count : Int32
  mut closed : Bool
}

///|
pub fn Decoder::Decoder(delimiter~ : Char = ',') -> Decoder raise CsvError {
  valid_separator(delimiter)
  {
    delimiter,
    state: Start,
    row: [],
    cell: StringBuilder(),
    cr: false,
    first: true,
    count: 0,
    closed: false,
  }
}

///|
fn Decoder::field(self : Decoder) -> Unit {
  let value = self.cell.to_string()
  self.row.push(value)
  // A single oversized note should not pin its buffer for the entire file.
  self.cell.reset(keep_capacity=value.length() <= 65536)
  self.state = Start
}

///|
fn Decoder::emit(self : Decoder, records : Array[Array[String]]) -> Unit {
  self.field()
  records.push(self.row)
  self.row = []
  self.count += 1
}

///|
fn Decoder::problem(self : Decoder, reason : String) -> CsvError {
  InvalidQuote(record=self.count + 1, column=self.row.length() + 1, reason~)
}

///|
/// Return every complete record. A CR at the end of a chunk consumes a following
/// LF only outside quotes. A closing quote can still become an escaped quote.
/// Record numbers use Int32, including the optional header.
pub fn Decoder::feed(
  self : Decoder,
  chunk : String,
) -> Array[Array[String]] raise CsvError {
  guard !self.closed else { raise Closed }
  self.closed = true
  let records = []
  for ch in chunk {
    if self.first {
      self.first = false
      if ch == '\uFEFF' {
        continue
      }
    }
    if self.cr {
      self.cr = false
      if ch == '\n' {
        continue
      }
    }
    // A trailing LF may complete the final CRLF. Any other character would
    // start a record whose position, match count and group size could wrap.
    guard self.count < 2147483647 else { raise TooManyRecords }
    if self.state is Quoted {
      if ch == '"' {
        self.state = Closed
      } else {
        self.cell.write_char(ch)
      }
    } else if ch == self.delimiter {
      self.field()
    } else if ch == '\r' || ch == '\n' {
      self.emit(records)
      self.cr = ch == '\r'
    } else if self.state is Closed {
      guard ch == '"' else { raise self.problem("data after closing quote") }
      self.cell.write_char(ch)
      self.state = Quoted
    } else if ch == '"' {
      guard self.state is Start else { raise self.problem("stray quote") }
      self.state = Quoted
    } else {
      self.cell.write_char(ch)
      self.state = Plain
    }
  }
  self.closed = false
  records
}

///|
/// Finish once. A trailing newline does not imply another empty record.
pub fn Decoder::finish(self : Decoder) -> Array[Array[String]] raise CsvError {
  guard !self.closed else { raise Closed }
  self.closed = true
  if self.state is Quoted {
    raise self.problem("unterminated quote")
  }
  let records = []
  if !self.row.is_empty() || !(self.state is Start) {
    self.emit(records)
  }
  records
}

///|
/// Parse a whole string with the same state machine used for chunked input.
pub fn parse(
  input : String,
  delimiter~ : Char = ',',
) -> Array[Array[String]] raise CsvError {
  let decoder = Decoder(delimiter~)
  let records = decoder.feed(input)
  records.append(decoder.finish())
  records
}

///|
/// Encode records with CRLF line endings. Quotes preserve delimiters, newlines,
/// leading BOM characters and single empty fields on a round trip.
pub fn encode(
  records : Array[Array[String]],
  delimiter~ : Char = ',',
) -> String raise CsvError {
  valid_separator(delimiter)
  let marker = String::from_array([delimiter])
  let body = StringBuilder()
  for row in records {
    guard !row.is_empty() else { raise EmptyRecord }
    for i, cell in row {
      if i > 0 {
        body.write_string(marker)
      }
      if cell.contains_char(delimiter) ||
        cell.contains_any(chars="\"\r\n") ||
        cell.has_prefix("\uFEFF") ||
        (row.length() == 1 && cell.is_empty()) {
        body.write_string("\"")
        body.write_string(cell.replace_all(old="\"", new="\"\""))
        body.write_string("\"")
      } else {
        body.write_string(cell)
      }
    }
    body.write_string("\r\n")
  }
  body.to_string()
}
