name = "404-32/moonlineage_moonframe_adapter"

version = "0.1.0"

repository = "https://github.com/404-32/byc003"

license = "Apache-2.0"

preferred_target = "wasm"

supported_targets = [ "wasm", "wasm-gc", "js", "native" ]

description = "MoonFrame CSV-to-Parquet example that emits MoonLineage events."

import {
  "ihb2032/MoonFrame@0.10.0",
  "moonbitlang/async@0.22.11",
  "404-32/moonlineage@0.14.1",
}
