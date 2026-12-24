///|
/// Raw hit metadata includes highlights, text_match and hybrid_search_info
/// when returned by the server. Distances are optional for keyword hits.
pub struct Hit {
  document : Json
  vector_distance : Double?
  raw : Json
}

///|
/// A page of ungrouped search hits, in the order returned by Typesense.
pub struct SearchPage {
  found : Int32
  page : Int32
  hits : Array[Hit]
  raw : Json
}

///|
fn search_body(queries : Array[(String, Search)]) -> String raise ClientError {
  guard !queries.is_empty() else {
    raise InvalidArgument("at least one search is required")
  }
  let searches : Array[Json] = []
  for pair in queries {
    let (collection, query) = pair
    ignore(path_part(collection))
    let params = query.params()
    params["collection"] = collection
    searches.push(@json.to_json(params))
  }
  let request : Json = { "searches": Json::array(searches) }
  request.stringify()
}

///|
#derive(FromJson)
priv struct PageFields {
  found : Int32
  page : Int32
  hits : Array[Json]
}

///|
/// Decode a single-query multi_search envelope, including embedded errors.
pub fn decode_search(body : String) -> SearchPage raise ClientError {
  match decode_many(body, 1)[0] {
    Ok(page) => page
    Err(err) => raise err
  }
}

///|
/// A query-level rejection leaves adjacent successes available. A truncated
/// envelope or corrupt hit makes the response unreliable and fails the call.
fn decode_many(
  body : String,
  count : Int32,
) -> Array[Result[SearchPage, ClientError]] raise ClientError {
  guard response_object(body) is { "results": Array(items), .. } &&
    items.length() == count else {
    raise InvalidResponse("unexpected number of search results")
  }
  let results = []
  for item in items {
    let outcome = Ok(decode_page(item)) catch {
      HttpError(code, msg) => Err(ClientError::HttpError(code, msg))
      err => raise err
    }
    results.push(outcome)
  }
  results
}

///|
fn decode_page(result : Json) -> SearchPage raise ClientError {
  if result is { "code": Number(code, ..), "error": String(msg), .. } &&
    code >= 400 &&
    code < 600 &&
    code == code.to_int().to_double() {
    raise HttpError(code.to_int(), msg)
  }
  let fields : PageFields = @json.from_json(result) catch {
    _ => raise InvalidResponse("invalid search page")
  }
  if fields.page < 1 || fields.found < fields.hits.length() {
    raise InvalidResponse("inconsistent search counts")
  }
  let hits = []
  for index, raw in fields.hits {
    guard raw is { "document": Object(_) as document, .. } else {
      raise InvalidResponse("missing document at hit \{index}")
    }
    let vector_distance = match raw {
      { "vector_distance": Number(n, ..), .. } if n.is_finite() => Some(n)
      { "vector_distance": _, .. } =>
        raise InvalidResponse("invalid distance at hit \{index}")
      _ => None
    }
    hits.push({ document, vector_distance, raw, })
  }
  { found: fields.found, page: fields.page, hits, raw: result, }
}

///|
/// Use a single POST for all three search modes, including long vectors.
pub async fn Client::search(
  self : Client,
  collection : String,
  query : Search,
) -> SearchPage {
  let body = search_body([(collection, query)])
  decode_search(self.send(Post, "/multi_search", body~))
}

///|
/// Federated search. Results correspond to the supplied (collection, query)
/// pairs in order. Inspect each Result even if the server returned HTTP 200.
/// Invalid parameters abort before any request is sent.
pub async fn Client::multi_search(
  self : Client,
  queries : Array[(String, Search)],
) -> Array[Result[SearchPage, ClientError]] {
  let count = queries.length()
  let body = search_body(queries)
  decode_many(self.send(Post, "/multi_search", body~), count)
}
