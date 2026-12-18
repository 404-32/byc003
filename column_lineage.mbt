///|
pub const COLUMN_LINEAGE_SCHEMA = "moonlineage.column-lineage.v1"

///|
pub const MAX_COLUMN_LINEAGE_SQL_BYTES : Int32 = 1_048_576

///|
#derive(Eq, @debug.Debug)
pub struct ColumnSource {
  table : String
  column : String
}

///|
pub fn ColumnSource::new(table : String, column : String) -> ColumnSource {
  { table, column, }
}

///|
#derive(Eq, @debug.Debug)
pub struct ColumnMapping {
  output : String
  inputs : Array[ColumnSource]
}

///|
type ColumnMappings = Array[ColumnMapping]

///|
#derive(Eq, @debug.Debug)
pub struct ColumnLineageReport {
  source_tables : Array[String]
  outputs : Array[ColumnMapping]
}

///|
fn add_unique_source(
  sources : Array[ColumnSource],
  source : ColumnSource,
) -> Unit {
  if !sources.contains(source) {
    sources.push(source)
  }
}

///|
fn add_unique_table(tables : Array[String], table : String) -> Unit {
  if !tables.contains(table) {
    tables.push(table)
  }
}

///|
fn column_source_json(source : ColumnSource) -> Json {
  Json::object({
    "table": Json::string(source.table),
    "column": Json::string(source.column),
  })
}

///|
fn column_mapping_json(mapping : ColumnMapping) -> Json {
  let inputs = []
  for source in mapping.inputs {
    inputs.push(column_source_json(source))
  }
  Json::object({
    "output": Json::string(mapping.output),
    "inputs": Json::array(inputs),
  })
}

///|
pub fn ColumnLineageReport::to_json(self : ColumnLineageReport) -> Json {
  let tables = []
  for table in self.source_tables {
    tables.push(Json::string(table))
  }
  let outputs = []
  for mapping in self.outputs {
    outputs.push(column_mapping_json(mapping))
  }
  Json::object({
    "schema": Json::string(COLUMN_LINEAGE_SCHEMA),
    "source_tables": Json::array(tables),
    "outputs": Json::array(outputs),
  })
}

///|
#derive(Eq, @debug.Debug)
enum SqlToken {
  Word(String)
  Dot
  Comma
  Star
  Equal
  Semicolon
  LParen
  RParen
}

///|
fn tokenize_sql(input : StringView) -> Result[Array[SqlToken], String] {
  let tokens = []
  let word = StringBuilder()
  let mut in_word = false
  for char in input {
    if char.is_ascii_whitespace() {
      if in_word {
        tokens.push(Word(word.to_string()))
        word.reset()
        in_word = false
      }
      continue
    }
    if char.is_ascii_alphabetic() ||
      char == '_' ||
      (in_word && char.is_ascii_digit()) {
      word.write_char(char.to_ascii_lowercase())
      in_word = true
      continue
    }
    if in_word {
      tokens.push(Word(word.to_string()))
      word.reset()
      in_word = false
    }
    match char {
      '.' => tokens.push(Dot)
      ',' => tokens.push(Comma)
      '*' => tokens.push(Star)
      '=' => tokens.push(Equal)
      ';' => tokens.push(Semicolon)
      '(' => tokens.push(LParen)
      ')' => tokens.push(RParen)
      _ =>
        return Err(
          "unsupported SQL character '\{char}'; only documented identifiers and punctuation are accepted",
        )
    }
  }
  if in_word {
    tokens.push(Word(word.to_string()))
  }
  if tokens.is_empty() {
    return Err("SQL input is empty")
  }
  Ok(tokens)
}

///|
priv struct SourceTable {
  name : String
  source_alias : String
}

///|
priv struct Projection {
  qualifier : String?
  column : String
  output : String
}

///|
priv struct ParsedSelect {
  sources : Array[SourceTable]
  projections : Array[Projection]
}

///|
priv struct SqlParser {
  tokens : Array[SqlToken]
  mut index : Int32
}

///|
fn SqlParser::at_end(self : SqlParser) -> Bool {
  self.index >= self.tokens.length()
}

///|
fn SqlParser::peek(self : SqlParser) -> SqlToken? {
  if self.at_end() {
    None
  } else {
    Some(self.tokens[self.index])
  }
}

///|
fn SqlParser::take_word(
  self : SqlParser,
  expectation : String,
) -> Result[String, String] {
  match self.peek() {
    Some(Word(value)) => {
      self.index += 1
      Ok(value)
    }
    _ => Err("expected \{expectation}")
  }
}

///|
fn SqlParser::consume_word(self : SqlParser, keyword : String) -> Bool {
  match self.peek() {
    Some(Word(value)) =>
      if value == keyword {
        self.index += 1
        true
      } else {
        false
      }
    _ => false
  }
}

///|
fn SqlParser::consume_token(self : SqlParser, token : SqlToken) -> Bool {
  match self.peek() {
    Some(value) =>
      if value == token {
        self.index += 1
        true
      } else {
        false
      }
    None => false
  }
}

///|
fn SqlParser::parse_source(self : SqlParser) -> Result[SourceTable, String] {
  let name = match self.take_word("table name after FROM or INNER JOIN") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let source_alias = if self.consume_word("as") {
    match self.take_word("table alias after AS") {
      Ok(value) => value
      Err(message) => return Err(message)
    }
  } else {
    name
  }
  Ok({ name, source_alias, })
}

///|
fn SqlParser::parse_projection(self : SqlParser) -> Result[Projection, String] {
  let first = match self.peek() {
    Some(Star) =>
      return Err(
        "unsupported SQL construct: SELECT *; list output columns explicitly",
      )
    Some(Word(value)) => value
    _ => return Err("expected output column")
  }
  self.index += 1
  if self.consume_token(LParen) {
    return Err(
      "unsupported SQL construct: function/expression projections are not supported",
    )
  }
  let qualifier = if self.consume_token(Dot) {
    let column = match self.take_word("column name after '.'") {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let output = if self.consume_word("as") {
      match self.take_word("output alias after AS") {
        Ok(value) => value
        Err(message) => return Err(message)
      }
    } else {
      column
    }
    return Ok({ qualifier: Some(first), column, output, })
  } else {
    None
  }
  let output = if self.consume_word("as") {
    match self.take_word("output alias after AS") {
      Ok(value) => value
      Err(message) => return Err(message)
    }
  } else {
    first
  }
  Ok({ qualifier, column: first, output, })
}

///|
fn SqlParser::parse_select(self : SqlParser) -> Result[ParsedSelect, String] {
  if !self.consume_word("select") {
    match self.peek() {
      Some(Word("with")) =>
        return Err("unsupported SQL construct: WITH/CTE is not supported")
      Some(Word(value)) => return Err("expected SELECT, found '\{value}'")
      _ => return Err("expected SELECT")
    }
  }
  let projections = []
  while true {
    let projection = match self.parse_projection() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    projections.push(projection)
    if !self.consume_token(Comma) {
      break
    }
  }
  if !self.consume_word("from") {
    return Err("expected FROM after projected columns")
  }
  let sources = []
  let first_source = match self.parse_source() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  sources.push(first_source)
  while self.consume_word("inner") {
    if !self.consume_word("join") {
      return Err("expected JOIN after INNER")
    }
    let second_source = match self.parse_source() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if source_alias_exists(sources, second_source.source_alias) {
      return Err(
        "duplicate source alias '\{second_source.source_alias}' in INNER JOIN",
      )
    }
    sources.push(second_source)
    if !self.consume_word("on") {
      return Err("expected ON after INNER JOIN source")
    }
    match self.parse_join_condition(sources) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    while self.consume_word("and") {
      match self.parse_join_condition(sources) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    }
  }
  Ok({ sources, projections, })
}

///|
fn SqlParser::parse_join_condition(
  self : SqlParser,
  sources : Array[SourceTable],
) -> Result[Unit, String] {
  let left_table = match self.take_word("left join column qualifier") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !self.consume_token(Dot) {
    return Err("expected '.' in left join column")
  }
  match self.take_word("left join column name") {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  if !self.consume_token(Equal) {
    return Err("unsupported JOIN condition: expected equality")
  }
  let right_table = match self.take_word("right join column qualifier") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !self.consume_token(Dot) {
    return Err("expected '.' in right join column")
  }
  match self.take_word("right join column name") {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  if !source_alias_exists(sources, left_table) ||
    !source_alias_exists(sources, right_table) {
    return Err("JOIN condition references an unknown source alias")
  }
  Ok(())
}

///|
fn source_alias_exists(
  sources : Array[SourceTable],
  expected_alias : String,
) -> Bool {
  for source in sources {
    if source.source_alias == expected_alias {
      return true
    }
  }
  false
}

///|
fn output_exists(mappings : Array[ColumnMapping], output : String) -> Bool {
  for mapping in mappings {
    if mapping.output == output {
      return true
    }
  }
  false
}

///|
fn compile_select(parsed : ParsedSelect) -> Result[ColumnMappings, String] {
  let mappings : ColumnMappings = []
  for projection in parsed.projections {
    if output_exists(mappings, projection.output) {
      return Err("duplicate output column '\{projection.output}'")
    }
    let table = match projection.qualifier {
      Some(qualifier) => {
        let mut found = None
        for source in parsed.sources {
          if source.source_alias == qualifier {
            found = Some(source.name)
          }
        }
        match found {
          Some(value) => value
          None =>
            return Err(
              "output '\{projection.output}' references unknown table alias '\{qualifier}'",
            )
        }
      }
      None =>
        if parsed.sources.length() == 1 {
          parsed.sources[0].name
        } else {
          return Err(
            "output '\{projection.output}' is ambiguous; qualify it with a table alias",
          )
        }
    }
    mappings.push({
      output: projection.output,
      inputs: [ColumnSource::new(table, projection.column)],
    })
  }
  Ok(mappings)
}

///|
fn bounded_sql_utf8_bytes(input : StringView, limit : Int32) -> Int32 {
  let units = input.code_units()
  let mut bytes = 0
  let mut index = 0
  while index < units.length() {
    let unit = units[index].to_int()
    if unit <= 127 {
      bytes += 1
    } else if unit <= 2047 {
      bytes += 2
    } else if unit >= 55296 &&
      unit <= 56319 &&
      index + 1 < units.length() &&
      units[index + 1].to_int() >= 56320 &&
      units[index + 1].to_int() <= 57343 {
      bytes += 4
      index += 1
    } else {
      bytes += 3
    }
    if bytes > limit {
      return bytes
    }
    index += 1
  }
  bytes
}

///|
pub fn parse_column_lineage_sql(
  input : StringView,
) -> Result[ColumnLineageReport, String] {
  if bounded_sql_utf8_bytes(input, MAX_COLUMN_LINEAGE_SQL_BYTES) >
    MAX_COLUMN_LINEAGE_SQL_BYTES {
    return Err("SQL input exceeds the 1048576-byte limit")
  }
  let tokens = match tokenize_sql(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let parser = { tokens, index: 0, }
  let branches = []
  while true {
    let parsed = match parser.parse_select() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    branches.push(parsed)
    if parser.consume_word("union") {
      if !parser.consume_word("all") {
        return Err("unsupported SQL construct: only UNION ALL is supported")
      }
    } else {
      break
    }
  }
  ignore(parser.consume_token(Semicolon))
  if !parser.at_end() {
    match parser.peek() {
      Some(Word(value)) =>
        return Err(
          "unsupported SQL construct or clause: '\{value}'; supported grammar is SELECT, FROM, INNER JOINs, and UNION ALL",
        )
      _ => return Err("unexpected token after SQL query")
    }
  }
  let outputs = []
  let source_tables = []
  let first = match compile_select(branches[0]) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for mapping in first {
    outputs.push(mapping)
  }
  for parsed in branches {
    for source in parsed.sources {
      add_unique_table(source_tables, source.name)
    }
  }
  let mut branch_index = 1
  while branch_index < branches.length() {
    let branch = match compile_select(branches[branch_index]) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if branch.length() != outputs.length() {
      return Err("UNION ALL branches must project the same number of columns")
    }
    let mut output_index = 0
    while output_index < outputs.length() {
      if outputs[output_index].output != branch[output_index].output {
        return Err(
          "UNION ALL column names must match in the same order; expected '\{outputs[output_index].output}', found '\{branch[output_index].output}'",
        )
      }
      for source in branch[output_index].inputs {
        add_unique_source(outputs[output_index].inputs, source)
      }
      output_index += 1
    }
    branch_index += 1
  }
  Ok({ source_tables, outputs, })
}
