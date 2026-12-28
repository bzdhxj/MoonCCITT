///|
let usage : String =
  #|moonccitt decode --input FILE --output PAGE.pbm [--page N] [--report FILE.json]
  #|moonccitt encode --input PAGE.pbm --output FILE [--format g4] [--tiff]
  #|moonccitt inspect --input FILE [--page N] [--globals FILE] [--json]
  #|moonccitt jbig2-decode --input FILE --output PAGE.pbm [--page N | --all-pages] [--globals FILE] [--report FILE.json]
  #|moonccitt verify --input FILE [--format g4] [--tiff] [--json] [--report FILE.json]
  #|moonccitt bench --input FILE_OR_DIR [--format g4] [--tiff] [--json] [--report FILE.json]
  #|
  #|Formats: rle, g3, g3-2d, g4. Use --columns WIDTH for raw input.
  #|Raw options: --rows N, --k N, --lsb-first, --black-is-0, --align,
  #|             --eol, --no-eob.
  #|TIFF and JBIG2 page numbers start at zero. --all-pages writes a P4 sequence.
  #| Directory benchmarks read PBM, TIFF,
  #|and JBIG2 files. Supply --globals FILE for an embedded page dictionary.
  #|Use --force to replace an existing output or report.

///|
suberror UsageError {
  UsageError(String)
}

///|
fn parse_args(args : ArrayView[String]) -> Map[String, String] raise UsageError {
  let options : Map[String, String] = Map([])
  for rest = args {
    match rest {
      [] => break
      [flag, .. tail] => {
        if options.contains(flag) {
          raise UsageError("duplicate option \{flag}")
        }
        match flag {
          "--tiff"
          | "--all-pages"
          | "--force"
          | "--json"
          | "--lsb-first"
          | "--black-is-0"
          | "--align"
          | "--eol"
          | "--no-eob" => {
            options[flag] = ""
            continue tail
          }
          "--input"
          | "--output"
          | "--report"
          | "--globals"
          | "--page"
          | "--format"
          | "--columns"
          | "--rows"
          | "--k" => {
            guard tail is [value, .. remaining] else {
              raise UsageError("missing value for \{flag}")
            }
            if value.has_prefix("--") {
              raise UsageError("missing value for \{flag}")
            }
            options[flag] = value
            continue remaining
          }
          _ => raise UsageError("unknown option \{flag}")
        }
      }
    }
  }
  options
}

///|
fn required(
  options : Map[String, String],
  flag : String,
) -> String raise UsageError {
  match options.get(flag) {
    Some(value) => value
    None => raise UsageError("missing \{flag}")
  }
}

///|
fn number(
  options : Map[String, String],
  flag : String,
  default : Int32,
) -> Int32 raise UsageError {
  match options.get(flag) {
    None => default
    Some(value) =>
      @string.parse_int(value) catch {
        _ => raise UsageError("invalid integer for \{flag}")
      }
  }
}

///|
fn compression(
  options : Map[String, String],
) -> @fax.TiffCompression raise UsageError {
  let format = options.get("--format").unwrap_or("g4")
  match format {
    "rle" => Rle
    "g3" => Group3
    "g3-2d" => Group3_2D(number(options, "--k", 4))
    "g4" => Group4
    _ => raise UsageError("unknown fax format \{format}")
  }
}

///|
fn fax_params(
  options : Map[String, String],
  width : Int32,
  height : Int32,
) -> @fax.FaxParams raise UsageError {
  let (encoding, eol, align, eob) = match compression(options) {
    Rle => (@fax.FaxEncoding::G3_1D, false, true, false)
    Group3 => (G3_1D, true, false, true)
    Group3_2D(k) => (G3_2D(k), true, false, true)
    Group4 => (G4, false, false, true)
  }
  @fax.FaxParams::new(
    width,
    height,
    encoding~,
    black_is_1=!options.contains("--black-is-0"),
    lsb_first=options.contains("--lsb-first"),
    encoded_byte_align=align || options.contains("--align"),
    end_of_line=eol || options.contains("--eol"),
    end_of_block=eob && !options.contains("--no-eob"),
  )
}

///|
fn[A] codec_result(
  result : Result[A, @fax.CodecError],
) -> A raise @fax.CodecError {
  match result {
    Ok(value) => value
    Err(error) => raise error
  }
}

///|
fn tiff_options_from(
  options : Map[String, String],
) -> @fax.TiffOptions raise UsageError {
  @fax.TiffOptions::new(
    compression=compression(options),
    lsb_first=options.contains("--lsb-first"),
    black_is_1=!options.contains("--black-is-0"),
    g3_fill_bits=options.contains("--align"),
  )
}

///|
async fn decode_input(
  bytes : Bytes,
  options : Map[String, String],
  info : Map[String, Json],
  embedded~ : Bool = false,
) -> @fax.BitImage {
  if options.contains("--columns") {
    let width = number(options, "--columns", 0)
    let rows = number(options, "--rows", 0)
    info["format"] = Json::string("raw")
    return codec_result(
      @fax.decode_ccitt(bytes, fax_params(options, width, rows)),
    )
  }
  if bytes.has_prefix(b"P4"[:]) {
    info["format"] = Json::string("pbm")
    return codec_result(@fax.pbm_to_bitimage(bytes))
  }
  let is_tiff = bytes.has_prefix(b"II"[:]) || bytes.has_prefix(b"MM"[:])
  if bytes.has_prefix(b"\x97\x4a\x42\x32\x0d\x0a\x1a\x0a"[:]) ||
    embedded ||
    (options.contains("--globals") && !is_tiff) {
    let globals = match options.get("--globals") {
      Some(path) => read_input(path)
      None => b""
    }
    info["format"] = Json::string("jbig2")
    let pages = codec_result(@fax.decode_jbig2_pages(bytes, globals~))
    let index = jbig2_page_index(options, pages.length())
    info["pages"] = Json::number(pages.length().to_double())
    info["page"] = Json::number(index.to_double())
    return pages[index]
  }
  if is_tiff {
    let page_index = number(options, "--page", 0)
    let mut selected = None
    let mut index = 0
    let count = codec_result(
      @fax.visit_tiff_pages(bytes, fn(page) {
        if index == page_index {
          selected = Some(page)
        }
        index += 1
        true
      }),
    )
    guard selected is Some(page) else {
      raise UsageError(
        "page index \{page_index} out of range (total pages: \{count})",
      )
    }
    info["format"] = Json::string("tiff")
    info["pages"] = Json::number(count.to_double())
    info["page"] = Json::number(page_index.to_double())
    info["compression"] = Json::number(page.compression.to_double())
    info["two_dimensional"] = Json::boolean(page.two_dimensional)
    info["lsb_first"] = Json::boolean(page.lsb_first)
    info["black_is_1"] = Json::boolean(page.black_is_1)
    info["strip_bytes"] = Json::number(page.strip_bytes.to_double())
    return page.image
  }
  raise UsageError("unknown input format; use --columns for a raw fax stream")
}

///|
async fn read_input(path : String) -> Bytes {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let limit = @fax.Limits::default().max_input_bytes
  let size = file.size()
  if size > limit.to_int64() {
    raise UsageError("input exceeds byte limit")
  }
  let bytes = file.read_exactly(size.to_int())
  if file.read() is Some(_) {
    raise UsageError("input changed while reading")
  }
  bytes
}

///|
async fn write_output(path : String, data : Bytes, force : Bool) -> Unit {
  let temporary = "\{path}.moonccitt-\{@async.now()}"
  let file = @fs.open(temporary, mode=WriteOnly, create_mode=CreateNew)
  errdefer (@fs.remove(temporary, allow_missing=true) catch { _ => () })
  {
    defer file.close()
    file.write(data[:])
  }
  @fs.rename(temporary, path, replace=force)
}

///|
async fn emit_report(
  info : Map[String, Json],
  options : Map[String, String],
  summary : String?,
) -> Unit {
  let force = options.contains("--force")
  let json = Json::object(info).stringify() + "\n"
  if options.get("--report") is Some(path) {
    write_output(path, @utf8.encode(json), force)
  }
  if options.contains("--json") {
    @stdio.stdout.text.write(json)
  } else if summary is Some(line) {
    println(line)
  }
}

///|
fn jbig2_page_index(
  options : Map[String, String],
  count : Int32,
) -> Int32 raise UsageError {
  let index = number(options, "--page", 0)
  if index < 0 || index >= count {
    raise UsageError("page index \{index} out of range (total pages: \{count})")
  }
  index
}

///|
async fn run_jbig2_decode(options : Map[String, String]) -> Unit {
  let input = required(options, "--input")
  let output = required(options, "--output")
  if options.get("--report") == Some(output) {
    raise UsageError("output and report must have different paths")
  }
  let bytes = read_input(input)
  let globals = match options.get("--globals") {
    Some(path) => read_input(path)
    None => b""
  }
  let all = options.contains("--all-pages")
  if all && options.contains("--page") {
    raise UsageError("choose --page or --all-pages")
  }
  let pages = codec_result(@fax.decode_jbig2_pages(bytes, globals~))
  let index = jbig2_page_index(options, pages.length())
  let image = pages[index]
  let pbm = if all {
    let sequence = @buffer.Buffer()
    for page in pages {
      sequence.write_bytesview(codec_result(@fax.bitimage_to_pbm(page))[:])
    }
    sequence.to_bytes()
  } else {
    codec_result(@fax.bitimage_to_pbm(image))
  }
  write_output(output, pbm, options.contains("--force"))
  let info : Map[String, Json] = {
    "status": Json::string("ok"),
    "command": Json::string("jbig2-decode"),
    "format": Json::string("jbig2"),
    "input_bytes": Json::number(bytes.length().to_double()),
    "globals_bytes": Json::number(globals.length().to_double()),
    "width": Json::number(image.width.to_double()),
    "height": Json::number(image.height.to_double()),
    "output_format": Json::string("pbm"),
    "output_bytes": Json::number(pbm.length().to_double()),
  }
  info["pages"] = Json::number(pages.length().to_double())
  if all {
    info["output_format"] = Json::string("pbm-sequence")
    info.remove("width")
    info.remove("height")
  } else {
    info["page"] = Json::number(index.to_double())
  }
  emit_report(info, options, None)
}

///|
async fn run_verify(options : Map[String, String]) -> Unit {
  let input = required(options, "--input")
  let bytes = read_input(input)
  let info : Map[String, Json] = {
    "status": Json::string("ok"),
    "command": Json::string("verify"),
    "input_bytes": Json::number(bytes.length().to_double()),
  }
  let image = decode_input(bytes, options, info, embedded=jbig2_path(input))
  let use_tiff = options.contains("--tiff")
  let (encoded, decoded) = if use_tiff {
    let tiff_opts = tiff_options_from(options)
    let enc = codec_result(@fax.encode_tiff_bilevel(image, options=tiff_opts))
    let page = codec_result(@fax.decode_tiff_bilevel(enc))
    (enc, page.image)
  } else {
    let params = fax_params(options, image.width, image.height)
    let enc = codec_result(@fax.encode_ccitt(image, params))
    let dec = codec_result(@fax.decode_ccitt(enc, params))
    (enc, dec)
  }
  if decoded != image {
    raise UsageError("round-trip pixel verification mismatch")
  }
  info["width"] = Json::number(image.width.to_double())
  info["height"] = Json::number(image.height.to_double())
  info["target_format"] = Json::string(options.get("--format").unwrap_or("g4"))
  info["tiff"] = Json::boolean(use_tiff)
  info["encoded_bytes"] = Json::number(encoded.length().to_double())
  info["verified"] = Json::boolean(true)
  emit_report(
    info,
    options,
    Some(
      "verified \{image.width} × \{image.height} (\{encoded.length()} bytes)",
    ),
  )
}

///|
fn jbig2_path(path : String) -> Bool {
  let lower = path.to_lower()
  lower.has_suffix(".jb2") || lower.has_suffix(".jbig2")
}

///|
async fn collect_bench_files(input : String) -> Array[String] {
  let kind = @fs.kind(input)
  if kind == Directory {
    let names = @fs.readdir(input, sort=true)
    let files : Array[String] = []
    for name in names {
      let lower = name.to_lower()
      if lower.has_suffix(".pbm") ||
        lower.has_suffix(".tif") ||
        lower.has_suffix(".tiff") ||
        jbig2_path(name) {
        let sep = if input.has_suffix("/") || input.has_suffix("\\") {
          ""
        } else {
          "/"
        }
        let path = "\{input}\{sep}\{name}"
        if @fs.kind(path, follow_symlink=false) == Regular {
          files.push(path)
        }
      }
    }
    if files.is_empty() {
      raise UsageError("no PBM, TIFF or JBIG2 files found in \{input}")
    }
    files
  } else {
    [input]
  }
}

///|
async fn run_bench(options : Map[String, String]) -> Unit {
  let input = required(options, "--input")
  let files = collect_bench_files(input)
  let use_tiff = options.contains("--tiff")
  let format = options.get("--format").unwrap_or("g4")
  let mut total_pixels = 0L
  let mut total_raw_bytes = 0L
  let mut total_encoded_bytes = 0L
  let mut encode_ms = 0L
  let mut decode_ms = 0L
  for path in files {
    let bytes = read_input(path)
    let image = decode_input(bytes, options, Map([]), embedded=jbig2_path(path))
    total_pixels += image.width.to_int64() * image.height.to_int64()
    total_raw_bytes += image.data.length().to_int64()
    let t0 = @async.now()
    let encoded = if use_tiff {
      codec_result(
        @fax.encode_tiff_bilevel(image, options=tiff_options_from(options)),
      )
    } else {
      codec_result(
        @fax.encode_ccitt(image, fax_params(options, image.width, image.height)),
      )
    }
    let t1 = @async.now()
    let decoded = if use_tiff {
      codec_result(@fax.decode_tiff_bilevel(encoded)).image
    } else {
      codec_result(
        @fax.decode_ccitt(
          encoded,
          fax_params(options, image.width, image.height),
        ),
      )
    }
    let t2 = @async.now()
    if decoded != image {
      raise UsageError("bench verification mismatch on \{path}")
    }
    total_encoded_bytes += encoded.length().to_int64()
    encode_ms += t1 - t0
    decode_ms += t2 - t1
  }
  let enc_secs = if encode_ms > 0L {
    encode_ms.to_double() / 1000.0
  } else {
    0.001
  }
  let dec_secs = if decode_ms > 0L {
    decode_ms.to_double() / 1000.0
  } else {
    0.001
  }
  let mpix = total_pixels.to_double() / 1000000.0
  let info : Map[String, Json] = {
    "status": Json::string("ok"),
    "command": Json::string("bench"),
    "format": Json::string(format),
    "tiff": Json::boolean(use_tiff),
    "files": Json::number(files.length().to_double()),
    "total_pixels": Json::number(total_pixels.to_double()),
    "total_raw_bytes": Json::number(total_raw_bytes.to_double()),
    "total_encoded_bytes": Json::number(total_encoded_bytes.to_double()),
    "encode_ms": Json::number(encode_ms.to_double()),
    "decode_ms": Json::number(decode_ms.to_double()),
    "encode_mpix_per_s": Json::number(mpix / enc_secs),
    "decode_mpix_per_s": Json::number(mpix / dec_secs),
  }
  emit_report(
    info,
    options,
    Some(
      "bench \{format}: \{files.length()} files, \{total_pixels} px, \{total_encoded_bytes} bytes (enc \{encode_ms} ms, dec \{decode_ms} ms)",
    ),
  )
}

///|
async fn run_cli(verb : String, options : Map[String, String]) -> Unit {
  if options.get("--report") is Some(path) &&
    !options.contains("--force") &&
    @fs.exists(path) {
    raise UsageError("report already exists, use --force to replace it")
  }
  if verb != "jbig2-decode" && options.contains("--all-pages") {
    raise UsageError("--all-pages requires jbig2-decode")
  }
  match verb {
    "jbig2-decode" => {
      run_jbig2_decode(options)
      return
    }
    "verify" => {
      run_verify(options)
      return
    }
    "bench" => {
      run_bench(options)
      return
    }
    "encode" | "decode" | "inspect" => ()
    _ => raise UsageError("unknown command \{verb}")
  }
  let input = required(options, "--input")
  let output = if verb == "inspect" {
    None
  } else {
    Some(required(options, "--output"))
  }
  let report_file = options.get("--report")
  if output is Some(path) && report_file == Some(path) {
    raise UsageError("output and report must have different paths")
  }
  let force = options.contains("--force")
  let bytes = read_input(input)
  let info : Map[String, Json] = {
    "status": Json::string("ok"),
    "command": Json::string(verb),
    "input_bytes": Json::number(bytes.length().to_double()),
  }
  let image = decode_input(bytes, options, info, embedded=jbig2_path(input))
  info["width"] = Json::number(image.width.to_double())
  info["height"] = Json::number(image.height.to_double())
  if output is Some(path) {
    let data = if verb == "decode" {
      info["output_format"] = Json::string("pbm")
      codec_result(@fax.bitimage_to_pbm(image))
    } else if options.contains("--tiff") {
      info["output_format"] = Json::string("tiff")
      codec_result(
        @fax.encode_tiff_bilevel(image, options=tiff_options_from(options)),
      )
    } else {
      info["output_format"] = Json::string("raw")
      codec_result(
        @fax.encode_ccitt(image, fax_params(options, image.width, image.height)),
      )
    }
    write_output(path, data, force)
    info["output_bytes"] = Json::number(data.length().to_double())
  }
  let summary = if verb == "inspect" && info["format"] is String(format) {
    Some("\{format} \{image.width} × \{image.height}")
  } else {
    None
  }
  emit_report(info, options, summary)
}

///|
fn describe_error(error : Error) -> (String, String) {
  match error {
    @fax.InvalidParam(reason) => ("InvalidParam", reason)
    @fax.LimitExceeded(reason) => ("LimitExceeded", reason)
    @fax.InvalidCodeword(bit, row) =>
      ("InvalidCodeword", "invalid code at bit \{bit}, row \{row}")
    @fax.UnexpectedEof(bit, row) =>
      ("UnexpectedEof", "unexpected end at bit \{bit}, row \{row}")
    @fax.CorruptContainer(reason) => ("CorruptContainer", reason)
    @fax.Unsupported(reason) => ("Unsupported", reason)
    UsageError(reason) => ("InvalidArguments", reason)
    _ => ("IO", error.to_string())
  }
}

///|
async fn main {
  let args = @env.args()[1:]
  match args {
    [] | ["-h"] | ["--help"] | [_, "--help"] => println(usage)
    [verb, .. rest] =>
      run_cli(verb, parse_args(rest)) catch {
        error => {
          let (category, message) = describe_error(error)
          if rest.contains("--json") {
            let json = Json::object({
              "status": Json::string("error"),
              "category": Json::string(category),
              "message": Json::string(message),
            })
            @stdio.stderr.text.write(json.stringify() + "\n")
          } else {
            @stdio.stderr.text.write("moonccitt: \{message}\n")
          }
          @env.exit(1)
        }
      }
  }
}
