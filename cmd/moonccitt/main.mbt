///|
let usage : String =
  #|moonccitt decode --input FILE --output PAGE.pbm [--report FILE.json]
  #|moonccitt encode --input PAGE.pbm --output FILE [--format g4] [--tiff]
  #|moonccitt inspect --input FILE [--json]
  #|
  #|Formats: rle, g3, g3-2d, g4. Use --columns WIDTH for raw input.
  #|Raw options: --rows N, --k N, --lsb-first, --black-is-0, --align,
  #|             --eol, --no-eob.
  #|Use --force to replace an existing output or report.

///|
suberror UsageError {
  UsageError(String)
}

///|
fn parse_args(args : ArrayView[String]) -> Map[String, String] raise UsageError {
  let options : Map[String, String] = {}
  for rest = args {
    match rest {
      [] => break
      [flag, .. tail] => {
        if options.contains(flag) {
          raise UsageError("duplicate option \{flag}")
        }
        match flag {
          "--tiff"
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
    Group3 => (@fax.FaxEncoding::G3_1D, true, false, true)
    Group3_2D(k) => (@fax.FaxEncoding::G3_2D(k), true, false, true)
    Group4 => (@fax.FaxEncoding::G4, false, false, true)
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
fn decode_input(
  bytes : Bytes,
  options : Map[String, String],
  info : Map[String, Json],
) -> @fax.BitImage raise {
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
  if bytes.has_prefix(b"II"[:]) || bytes.has_prefix(b"MM"[:]) {
    let page = codec_result(@fax.decode_tiff_bilevel(bytes))
    info["format"] = Json::string("tiff")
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
  try {
    {
      defer file.close()
      file.write(data[:])
    }
    @fs.rename(temporary, path, replace=force)
  } catch {
    error => {
      @fs.remove(temporary, allow_missing=true) catch {
        _ => ()
      }
      raise error
    }
  }
}

///|
async fn run_cli(verb : String, options : Map[String, String]) -> Unit {
  if verb != "encode" && verb != "decode" && verb != "inspect" {
    raise UsageError("unknown command \{verb}")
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
  let image = decode_input(bytes, options, info)
  info["width"] = Json::number(image.width.to_double())
  info["height"] = Json::number(image.height.to_double())
  if output is Some(path) {
    let data = if verb == "decode" {
      info["output_format"] = Json::string("pbm")
      codec_result(@fax.bitimage_to_pbm(image))
    } else if options.contains("--tiff") {
      info["output_format"] = Json::string("tiff")
      let format = @fax.TiffOptions::new(
        compression=compression(options),
        lsb_first=options.contains("--lsb-first"),
        black_is_1=!options.contains("--black-is-0"),
        g3_fill_bits=options.contains("--align"),
      )
      codec_result(@fax.encode_tiff_bilevel(image, options=format))
    } else {
      info["output_format"] = Json::string("raw")
      codec_result(
        @fax.encode_ccitt(image, fax_params(options, image.width, image.height)),
      )
    }
    write_output(path, data, force)
    info["output_bytes"] = Json::number(data.length().to_double())
  }
  let json = Json::object(info).stringify() + "\n"
  if report_file is Some(path) {
    write_output(path, @utf8.encode(json), force)
  }
  if options.contains("--json") {
    @stdio.stdout.text.write(json)
  } else if verb == "inspect" {
    let format = info["format"].as_string().unwrap_or("")
    println("\{format} \{image.width} × \{image.height}")
  }
}

///|
fn error_category(error : Error) -> String {
  match error {
    @fax.InvalidParam(_) => "InvalidParam"
    @fax.LimitExceeded(_) => "LimitExceeded"
    @fax.InvalidCodeword(_, _) => "InvalidCodeword"
    @fax.UnexpectedEof(_, _) => "UnexpectedEof"
    @fax.CorruptContainer(_) => "CorruptContainer"
    @fax.Unsupported(_) => "Unsupported"
    UsageError(_) => "InvalidArguments"
    _ => "IO"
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
          let message = error.to_string()
          if rest.contains("--json") {
            let json = Json::object({
              "status": Json::string("error"),
              "category": Json::string(error_category(error)),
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
