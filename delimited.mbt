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
/// Accept doubled quotes, embedded line breaks, CRLF, LF, CR and a leading UTF-8 BOM.
/// A quoted value must start at a field boundary.
pub fn parse(
  input : String,
  delimiter~ : Char = ',',
) -> Array[Array[String]] raise {
  valid_separator(delimiter)
  let records = []
  let mut row = []
  let mut cell : Array[Char] = []
  let mut state = Start
  let mut skip_lf = false
  let mut first = true
  for ch in input {
    if first {
      first = false
      if ch == '\uFEFF' {
        continue
      }
    }
    if skip_lf {
      skip_lf = false
      if ch == '\n' {
        continue
      }
    }
    if state is Quoted {
      if ch == '"' {
        state = Closed
      } else {
        cell.push(ch)
      }
      continue
    }
    if ch == delimiter || ch == '\r' || ch == '\n' {
      row.push(String::from_array(cell))
      state = Start
      cell = []
      if ch != delimiter {
        records.push(row)
        row = []
        skip_lf = ch == '\r'
      }
      continue
    }
    match state {
      Start =>
        if ch == '"' {
          state = Quoted
        } else {
          state = Plain
          cell.push(ch)
        }
      Plain => {
        if ch == '"' {
          fail(
            "record \{records.length()+1}, column \{row.length()+1}: stray quote",
          )
        }
        cell.push(ch)
      }
      Closed => {
        guard ch == '"' else {
          fail(
            "record \{records.length()+1}, column \{row.length()+1}: data after closing quote",
          )
        }
        cell.push(ch)
        state = Quoted
      }
      Quoted => abort("quoted input handled above")
    }
  }
  if state is Quoted {
    fail(
      "record \{records.length()+1}, column \{row.length()+1}: unterminated quote",
    )
  }
  if !row.is_empty() || !(state is Start) {
    row.push(String::from_array(cell))
    records.push(row)
  }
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
