///|
/// How an import handles a document's ID. Upsert replaces the document,
/// Update patches an existing document, and Emplace also inserts missing IDs.
pub(all) enum ImportAction {
  Create
  Upsert
  Update
  Emplace
}

///|
fn ImportAction::wire(self : ImportAction) -> String {
  match self {
    Create => "create"
    Upsert => "upsert"
    Update => "update"
    Emplace => "emplace"
  }
}

///|
/// One server result. The zero-based index points into the original batch.
/// Typesense can omit the error code and only returns IDs on request.
/// The server's error text may include field values, so treat it as sensitive.
pub struct ImportRow {
  index : Int32
  success : Bool
  id : String?
  code : Int32?
  error : String?
}

///|
/// Per-document results in request order. Check failed even on HTTP 200.
pub struct ImportReport {
  rows : Array[ImportRow]
  succeeded : Int32
  failed : Int32
}

///|
fn encode_batch(documents : Array[Json]) -> String raise ClientError {
  guard !documents.is_empty() else {
    raise InvalidArgument("import requires at least one document")
  }
  let body = StringBuilder()
  for index, document in documents {
    guard document is Object(_) else {
      raise InvalidArgument("expected an object at batch index \{index}")
    }
    let line = document.stringify()
    // Json::number can take a verbatim representation. Never allow a
    // hand-built value to inject a second document into a JSONL request.
    guard !line.contains("\n") && !line.contains("\r") else {
      raise InvalidArgument("unexpected line break at batch index \{index}")
    }
    if index > 0 {
      body.write_char('\n')
    }
    body.write_string(line)
  }
  body.to_string()
}

///|
/// Typesense may echo the entire original document on failure. Only decode
/// the fields that the caller needs for correlating results and retrying.
#derive(FromJson)
priv struct ImportReceipt {
  success : Bool
  id : String?
  code : Int32?
  error : String?
}

///|
/// Decode a Typesense JSONL response for a nonempty batch. Each input must
/// have exactly one result, including failures. A final LF or CRLF is fine,
/// but a blank record could shift indices and is rejected. Parse errors
/// include line numbers instead of potentially sensitive payloads.
pub fn decode_import(
  body : String,
  expected : Int32,
) -> ImportReport raise ClientError {
  guard expected > 0 else {
    raise InvalidArgument("expected import count must be positive")
  }
  let rows = []
  let mut succeeded = 0
  let lines = body.strip_suffix("\n").unwrap_or(body[:])
  for line in lines.split("\n") {
    let index = rows.length()
    guard index < expected else {
      raise InvalidResponse("more than \{expected} import results")
    }
    let receipt : ImportReceipt = @json.from_json(
      @json.parse(line, reject_duplicate_keys=true),
    ) catch {
      _ => raise InvalidResponse("invalid import result on line \{index + 1}")
    }
    if receipt.success {
      succeeded += 1
    } else if receipt.error is None {
      raise InvalidResponse("missing error on import line \{index + 1}")
    }
    rows.push({
      index,
      success: receipt.success,
      id: receipt.id,
      code: receipt.code,
      error: receipt.error,
    })
  }
  guard rows.length() == expected else {
    raise InvalidResponse(
      "expected \{expected} import results, got \{rows.length()}",
    )
  }
  { rows, succeeded, failed: expected - succeeded, }
}
