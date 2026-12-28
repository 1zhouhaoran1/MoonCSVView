///|
/// Eq and Ne compare text, so "001" and "1" are distinct identifiers.
/// Lt, Le, Gt and Ge compare signed decimal values without rounding.
pub(all) enum FilterOp {
  Eq
  Ne
  Contains
  Prefix
  Suffix
  Lt
  Le
  Gt
  Ge
}

///|
/// Raised for an invalid numeric threshold before reading any records.
pub(all) suberror FilterError {
  InvalidThreshold(column~ : String, value~ : String)
}

///|
pub impl Show for FilterError with fn output(self, logger) {
  let InvalidThreshold(column~, value~) = self
  logger.write_string(
    "expected a decimal threshold for \{column}, found '\{value}'",
  )
}

///|
/// Keep only significant digit spans. Comparing the integer length before
/// the digits avoids a floating-point conversion even for long identifiers.
priv struct Decimal {
  negative : Bool
  whole : StringView
  fraction : StringView
}

///|
fn decimal_value(input : String) -> Decimal? {
  let text = input.trim_by(Char::is_whitespace)
  let negative = text.has_prefix("-")
  let magnitude = if negative || text.has_prefix("+") { text[1:] } else { text }
  let (integer, fraction) = match magnitude.split_once(".") {
    Some(parts) => parts
    None => (magnitude, "")
  }
  guard !(integer.is_empty() && fraction.is_empty()) &&
    integer.iter().all(ch => ch.is_ascii_digit()) &&
    fraction.iter().all(ch => ch.is_ascii_digit()) else {
    return None
  }
  let whole = integer.trim_start(chars="0")
  let fraction = fraction.trim_end(chars="0")
  Some({
    negative: negative && !(whole.is_empty() && fraction.is_empty()),
    whole,
    fraction,
  })
}

///|
fn Decimal::compare(self : Decimal, other : Decimal) -> Int32 {
  if self.negative != other.negative {
    return if self.negative { -1 } else { 1 }
  }
  let order = if self.whole.length() != other.whole.length() {
    self.whole.length().compare(other.whole.length())
  } else if self.whole != other.whole {
    self.whole.lexical_compare(other.whole)
  } else {
    // StringView.compare orders by length first, which would put .03 below .003.
    self.fraction.lexical_compare(other.fraction)
  }
  if self.negative {
    -order
  } else {
    order
  }
}

///|
/// A condition on an original column. Bind filters once with selector or
/// Scanner. All filters must match, in addition to the optional search.
pub struct Filter {
  column : String
  op : FilterOp
  value : String
  priv accepts : (String, Bool) -> Bool
}

///|
/// Numeric bounds accept a sign and a decimal point. Empty or non-decimal
/// input cells do not match a numeric comparison. Text comparisons preserve
/// whitespace, including a search for an empty field.
pub fn Filter::Filter(
  column : String,
  op : FilterOp,
  value : String,
) -> Filter raise FilterError {
  fn text(predicate : (String, String) -> Bool) -> (String, Bool) -> Bool {
    let folded = value.to_lower()
    (cell, ignore_case) => {
      if ignore_case {
        predicate(cell.to_lower(), folded)
      } else {
        predicate(cell, value)
      }
    }
  }
  fn number(
    predicate : (Int32) -> Bool,
  ) -> ((String, Bool) -> Bool) raise FilterError {
    guard decimal_value(value) is Some(threshold) else {
      raise InvalidThreshold(column~, value~)
    }
    (cell, _) => {
      guard decimal_value(cell) is Some(actual) else { return false }
      predicate(actual.compare(threshold))
    }
  }
  let accepts = match op {
    Eq => text((a, b) => a == b)
    Ne => text((a, b) => a != b)
    Contains => text((a, b) => a.contains(b))
    Prefix => text((a, b) => a.has_prefix(b))
    Suffix => text((a, b) => a.has_suffix(b))
    Lt => number(order => order < 0)
    Le => number(order => order <= 0)
    Gt => number(order => order > 0)
    Ge => number(order => order >= 0)
  }
  { column, op, value, accepts, }
}
