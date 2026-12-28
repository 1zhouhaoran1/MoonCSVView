///|
/// Record and column numbers are one-based. A quoted field spanning several
/// physical lines still belongs to a single logical record.
pub(all) suberror CsvError {
  InvalidDelimiter
  EmptyRecord
  EmptyInput
  Closed
  TooManyRecords
  InvalidQuote(record~ : Int32, column~ : Int32, reason~ : String)
  WidthMismatch(record~ : Int32, expected~ : Int32, actual~ : Int32)
  UnknownColumn(String)
  AmbiguousColumn(String)
  InvalidPage(String)
}

///|
pub impl Show for CsvError with fn output(self, logger) {
  let message = match self {
    InvalidDelimiter => "the delimiter cannot be a quote, BOM, NUL, CR or LF"
    EmptyRecord => "cannot represent a zero-column record"
    EmptyInput => "empty input"
    Closed => "decoder is closed"
    TooManyRecords => "input exceeds 2147483647 logical records"
    InvalidQuote(record~, column~, reason~) =>
      "record \{record}, column \{column}: \{reason}"
    WidthMismatch(record~, expected~, actual~) =>
      "record \{record}: expected \{expected} columns, found \{actual}"
    UnknownColumn(name) => "unknown column: \{name}"
    AmbiguousColumn(name) => "ambiguous column: \{name}"
    InvalidPage(info) => info
  }
  logger.write_string(message)
}
