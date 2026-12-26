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
fn column_source_key(source : ColumnSource) -> String {
  let table = normalize_sql_identifier(source.table)
  let column = normalize_sql_identifier(source.column)
  "\{table.length()}:\{table}:\{column}"
}

///|
fn normalize_sql_identifier(value : String) -> String {
  let normalized = StringBuilder()
  for char in value {
    normalized.write_char(char.to_ascii_lowercase())
  }
  normalized.to_string()
}

///|
fn sql_word_equals(left : String, right : String) -> Bool {
  if left.length() != right.length() {
    return false
  }
  let left_units = left.code_units()
  let right_units = right.code_units()
  let mut index = 0
  while index < left_units.length() {
    let a = left_units[index].to_int()
    let b = right_units[index].to_int()
    let a_lower = if a >= 65 && a <= 90 { a + 32 } else { a }
    let b_lower = if b >= 65 && b <= 90 { b + 32 } else { b }
    if a_lower != b_lower {
      return false
    }
    index += 1
  }
  true
}

///|
fn sql_reserved_keyword(value : String) -> Bool {
  let keywords = [
    "ALL", "ALTER", "ANALYZE", "AND", "ANY", "ARRAY", "AS", "ASC", "ASYMMETRIC",
    "AUTHORIZATION", "BETWEEN", "BOTH", "BY", "CALL", "CASE", "CAST", "CHECK", "COLLATE",
    "COLLATION", "COLUMN", "COMMENT", "COMMIT", "CONFLICT", "CONCURRENTLY", "CONSTRAINT",
    "CREATE", "CROSS", "CUBE", "CURRENT_CATALOG", "CURRENT_DATE", "CURRENT_PATH",
    "CURRENT_ROLE", "CURRENT_SCHEMA", "CURRENT_TIME", "CURRENT_TIMESTAMP", "CURRENT_USER",
    "DATABASE", "DEALLOCATE", "DEFAULT", "DELETE", "DESC", "DESCRIBE", "DISTINCT",
    "DO", "DROP", "ELSE", "END", "ESCAPE", "EXCEPT", "EXECUTE", "EXISTS", "EXPLAIN",
    "FALSE", "FETCH", "FOR", "FOREIGN", "FREEZE", "FROM", "FULL", "GRANT", "GROUP",
    "GROUPING", "HAVING", "ILIKE", "IN", "INDEX", "INNER", "INSERT", "INTERSECT",
    "INTO", "IS", "ISNULL", "JOIN", "LATERAL", "LEADING", "LEFT", "LIKE", "LIMIT",
    "LOCALTIME", "LOCALTIMESTAMP", "MATCH", "MERGE", "NATURAL", "NOT", "NOTNULL",
    "NULL", "OFFSET", "ON", "ONLY", "OR", "ORDER", "OUTER", "OVER", "OVERLAPS", "PARTITION",
    "PLACING", "PREPARE", "PRIMARY", "PROCEDURE", "QUALIFY", "RECURSIVE", "REFERENCES",
    "RETURNING", "REVOKE", "RIGHT", "ROLLBACK", "ROLLUP", "SAVEPOINT", "SCHEMA",
    "SELECT", "SESSION_USER", "SET", "SIMILAR", "SOME", "START", "SYMMETRIC", "SYSTEM_USER",
    "TABLE", "TABLESAMPLE", "TEMPORARY", "THEN", "TO", "TRAILING", "TRANSACTION",
    "TRIGGER", "TRUE", "TRUNCATE", "UNION", "UNIQUE", "UNKNOWN", "UPDATE", "USER",
    "USING", "VALUES", "VARIADIC", "VERBOSE", "VIEW", "WHEN", "WHERE", "WINDOW",
    "WITH",
  ]
  for keyword in keywords {
    if sql_word_equals(value, keyword) {
      return true
    }
  }
  false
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
      word.write_char(char)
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
    Some(Word(value)) =>
      if sql_reserved_keyword(value) {
        Err(
          "reserved SQL keyword '\{value}' cannot be used as an unquoted identifier",
        )
      } else {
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
      if sql_word_equals(value, keyword) {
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
    Some(Word(value)) =>
      if sql_reserved_keyword(value) {
        return Err(
          "reserved SQL keyword '\{value}' cannot be used as an unquoted identifier",
        )
      } else {
        value
      }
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
      Some(Word(value)) =>
        if sql_word_equals(value, "with") {
          return Err("unsupported SQL construct: WITH/CTE is not supported")
        } else {
          return Err(
            "expected SELECT, found '\{normalize_sql_identifier(value)}'",
          )
        }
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
  let aliases : Map[String, Bool] = Map([])
  aliases.set(normalize_sql_identifier(first_source.source_alias), true)
  sources.push(first_source)
  while self.consume_word("inner") {
    if !self.consume_word("join") {
      return Err("expected JOIN after INNER")
    }
    let second_source = match self.parse_source() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let second_alias = normalize_sql_identifier(second_source.source_alias)
    if aliases.get(second_alias) is Some(_) {
      return Err(
        "duplicate source alias '\{second_source.source_alias}' in INNER JOIN",
      )
    }
    aliases.set(second_alias, true)
    sources.push(second_source)
    if !self.consume_word("on") {
      return Err("expected ON after INNER JOIN source")
    }
    match self.parse_join_condition(aliases) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    while self.consume_word("and") {
      match self.parse_join_condition(aliases) {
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
  aliases : Map[String, Bool],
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
  if aliases.get(normalize_sql_identifier(left_table)) is None ||
    aliases.get(normalize_sql_identifier(right_table)) is None {
    return Err("JOIN condition references an unknown source alias")
  }
  Ok(())
}

///|
fn compile_select(parsed : ParsedSelect) -> Result[ColumnMappings, String] {
  let tables_by_alias : Map[String, String] = Map([])
  for source in parsed.sources {
    tables_by_alias.set(
      normalize_sql_identifier(source.source_alias),
      source.name,
    )
  }
  let output_names : Map[String, Bool] = Map([])
  let mappings : ColumnMappings = []
  for projection in parsed.projections {
    let output_key = normalize_sql_identifier(projection.output)
    if output_names.get(output_key) is Some(_) {
      return Err("duplicate output column '\{projection.output}'")
    }
    output_names.set(output_key, true)
    let table = match projection.qualifier {
      Some(qualifier) =>
        match tables_by_alias.get(normalize_sql_identifier(qualifier)) {
          Some(value) => value
          None =>
            return Err(
              "output '\{projection.output}' references unknown table alias '\{qualifier}'",
            )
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
          "unsupported SQL construct or clause: '\{normalize_sql_identifier(value)}'; supported grammar is SELECT, FROM, INNER JOINs, and UNION ALL",
        )
      _ => return Err("unexpected token after SQL query")
    }
  }
  let outputs = []
  let source_tables = []
  let source_table_seen : Map[String, Bool] = Map([])
  let first = match compile_select(branches[0]) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let input_seen : Array[Map[String, Bool]] = []
  for mapping in first {
    outputs.push(mapping)
    let seen : Map[String, Bool] = Map([])
    for source in mapping.inputs {
      seen.set(column_source_key(source), true)
    }
    input_seen.push(seen)
  }
  for parsed in branches {
    for source in parsed.sources {
      let source_key = normalize_sql_identifier(source.name)
      if source_table_seen.get(source_key) is None {
        source_table_seen.set(source_key, true)
        source_tables.push(source.name)
      }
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
      if normalize_sql_identifier(outputs[output_index].output) !=
        normalize_sql_identifier(branch[output_index].output) {
        return Err(
          "UNION ALL column names must match in the same order; expected '\{outputs[output_index].output}', found '\{branch[output_index].output}'",
        )
      }
      for source in branch[output_index].inputs {
        let key = column_source_key(source)
        if input_seen[output_index].get(key) is None {
          input_seen[output_index].set(key, true)
          outputs[output_index].inputs.push(source)
        }
      }
      output_index += 1
    }
    branch_index += 1
  }
  Ok({ source_tables, outputs, })
}
