///|
const MAX_INPUT_BYTES : Int64 = 67_108_864

///|
async fn main {
  let args = @env.args()
  if args.length() != 4 {
    eprintln(
      "usage: moon run cmd/main -- <input.csv> <output.parquet> <events.ndjson>",
    )
    @env.exit(2)
  }
  let input_size = @fs.file_size(args[1]) catch {
    error => {
      eprintln("adapter failed: cannot inspect input: \{error}")
      @env.exit(2)
    }
  }
  if input_size > MAX_INPUT_BYTES {
    eprintln(
      "adapter failed: input exceeds the 67108864-byte limit (actual: \{input_size} bytes)",
    )
    @env.exit(2)
  }
  let result = match
    @adapter.run_dataframe_adapter(
      args[1],
      args[2],
      "11111111-2222-4333-8444-555555555555",
      "2026-12-13T22:55:00Z",
      "2026-12-13T22:56:00Z",
    ) {
    Ok(value) => value
    Err(message) => {
      eprintln("adapter failed: \{message}")
      @env.exit(2)
    }
  }
  let mut lines = ""
  for event in result.events {
    lines = lines + @moonlineage.encode_run_event_text(event) + "\n"
  }
  @fs.write_text(args[3], lines)
  println(
    "adapter: \{result.input_rows} input rows, \{result.output_rows} output rows, \{result.output_columns.length()} columns",
  )
}
