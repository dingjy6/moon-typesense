///|
/// A single Typesense origin. No credentials are included in URLs.
struct Client {
  origin : String
  api_key : String
  timeout_ms : Int32
}

///|
/// Supply an origin like https://search.example.org or http://127.0.0.1:8108.
/// Only use plaintext HTTP on a trusted local connection.
pub fn Client::new(
  origin : String,
  api_key : String,
  timeout_ms~ : Int32 = 10000,
) -> Client raise ClientError {
  let url = @url.parse(origin) catch {
    _ => raise InvalidArgument("malformed server origin")
  }
  guard (origin.has_prefix("https://") || origin.has_prefix("http://")) &&
    !origin.iter().any(c => c.is_whitespace() || c.is_control()) &&
    !origin.contains_char('\\') &&
    url.host is Some(host) &&
    !host.is_empty() &&
    url.port != Some(0) &&
    url.userinfo is None &&
    url.query is None &&
    url.fragment is None &&
    (url.path == "/" || url.path == "") else {
    raise InvalidArgument(
      "expected an HTTP(S) origin without credentials or path",
    )
  }
  if api_key.is_empty() || api_key.iter().any(c => c < '!' || c > '~') {
    raise InvalidArgument("API key must consist of visible ASCII characters")
  }
  if timeout_ms <= 0 {
    raise InvalidArgument("timeout_ms must be positive")
  }
  { origin: origin.trim_end(chars="/").to_owned(), api_key, timeout_ms, }
}

///|
fn path_part(value : String) -> String raise ClientError {
  if value.is_blank() ||
    value == "." ||
    value == ".." ||
    value.iter().any(c => c.is_control()) {
    raise InvalidArgument("invalid collection name or document id")
  }
  @percent.encode(value)
}

///|
fn collection_path(name : String) -> String raise ClientError {
  "/collections/" + path_part(name)
}

///|
fn checked_body(status : Int32, text : String) -> String raise ClientError {
  if status >= 200 && status < 300 {
    return text
  }
  let message = try {
    match @json.parse(text) {
      { "message": String(msg), .. } => msg
      _ => "Typesense request failed"
    }
  } catch {
    _ => "Typesense request failed"
  }
  raise HttpError(status, message)
}

///|
async fn Client::send(
  self : Client,
  verb : @http.RequestMethod,
  path : String,
  body~ : String = "",
  content_type~ : String = "application/json",
) -> String {
  let url = self.origin + path
  let headers : Map[@http.CaseInsensitiveString, String] = {
    "X-TYPESENSE-API-KEY": self.api_key,
    "Content-Type": content_type,
  }
  let (response, payload) = @async.with_timeout(self.timeout_ms, () => {
    @http.request_text(verb, url, body, headers~)
  })
  checked_body(response.code, payload.text())
}

///|
fn response_object(text : String) -> Json raise ClientError {
  let value = @json.parse(
    text,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    _ => raise InvalidResponse("invalid JSON response")
  }
  guard value is Object(_) else {
    raise InvalidResponse("expected a JSON object")
  }
  value
}

///|
/// Return the server's health flag. A non-2xx status still raises HttpError.
pub async fn Client::health(self : Client) -> Bool {
  match response_object(self.send(Get, "/health")) {
    { "ok": True, .. } => true
    { "ok": False, .. } => false
    _ => raise InvalidResponse("missing health flag")
  }
}

///|
/// Create a collection using a Typesense schema including name and fields.
pub async fn Client::create_collection(self : Client, schema : Json) -> Json {
  guard schema is { "name": String(name), "fields": Array(fields), .. } &&
    !fields.is_empty() else {
    raise InvalidArgument("schema requires a name and fields")
  }
  ignore(path_part(name))
  response_object(self.send(Post, "/collections", body=schema.stringify()))
}

///|
/// Retrieve the schema and statistics of a collection.
pub async fn Client::get_collection(self : Client, name : String) -> Json {
  response_object(self.send(Get, collection_path(name)))
}

///|
/// Permanently delete the collection and its documents.
pub async fn Client::delete_collection(self : Client, name : String) -> Json {
  response_object(self.send(Delete, collection_path(name)))
}

///|
/// Create or replace a document. Provide a stable id for repeatable writes.
pub async fn Client::upsert(
  self : Client,
  collection : String,
  document : Json,
) -> Json {
  guard document is Object(_) else {
    raise InvalidArgument("document must be a JSON object")
  }
  let path = collection_path(collection) + "/documents?action=upsert"
  response_object(self.send(Post, path, body=document.stringify()))
}

///|
/// Retrieve one document by id.
pub async fn Client::get_document(
  self : Client,
  collection : String,
  id : String,
) -> Json {
  let path = collection_path(collection) + "/documents/" + path_part(id)
  response_object(self.send(Get, path))
}

///|
/// Send one in-memory JSONL batch. Check report.failed even on success.
/// No writes are retried automatically.
pub async fn Client::import_documents(
  self : Client,
  collection : String,
  documents : Array[Json],
  action~ : ImportAction = Create,
) -> ImportReport {
  let path = collection_path(collection) +
    "/documents/import?action=" +
    action.wire() +
    "&return_id=true"
  let expected = documents.length()
  let body = encode_batch(documents)
  decode_import(
    self.send(Post, path, body~, content_type="text/plain"),
    expected,
  )
}
