///|
priv enum State {
  Start
  Plain
  Quoted
  Closed
}

///|
fn valid_separator(delimiter : Char) -> Unit raise {
  guard delimiter != '"' &&
    delimiter != '\n' &&
    delimiter != '\r' &&
    delimiter != '\u0000' else {
    fail("the delimiter cannot be a quote, NUL, CR or LF")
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
pub fn Decoder::Decoder(delimiter~ : Char = ',') -> Decoder raise {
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
  self.row.push(self.cell.to_string())
  self.cell.reset(keep_capacity=true)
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
fn Decoder::problem(self : Decoder, info : String) -> String {
  "record \{self.count+1}, column \{self.row.length()+1}: \{info}"
}

///|
/// Return every complete record. A CR at the end of a chunk consumes a following
/// LF only outside quotes. A closing quote can still become an escaped quote.
pub fn Decoder::feed(
  self : Decoder,
  chunk : String,
) -> Array[Array[String]] raise {
  guard !self.closed else { fail("decoder is closed") }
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
      guard ch == '"' else { fail(self.problem("data after closing quote")) }
      self.cell.write_char(ch)
      self.state = Quoted
    } else if ch == '"' {
      guard self.state is Start else { fail(self.problem("stray quote")) }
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
pub fn Decoder::finish(self : Decoder) -> Array[Array[String]] raise {
  guard !self.closed else { fail("decoder is closed") }
  self.closed = true
  if self.state is Quoted {
    fail(self.problem("unterminated quote"))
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
) -> Array[Array[String]] raise {
  let decoder = Decoder(delimiter~)
  let records = decoder.feed(input)
  records.append(decoder.finish())
  records
}

///|
pub fn encode(
  records : Array[Array[String]],
  delimiter~ : Char = ',',
) -> String raise {
  valid_separator(delimiter)
  let marker = String::from_array([delimiter])
  let body = StringBuilder()
  for row in records {
    guard !row.is_empty() else { fail("cannot represent a zero-column record") }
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
