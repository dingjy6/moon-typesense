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
fn search_body(collection : String, query : Search) -> String raise ClientError {
  ignore(path_part(collection))
  let params = query.params()
  params["collection"] = collection
  let request : Json = { "searches": [@json.to_json(params)] }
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
  let json = response_object(body)
  guard json is { "results": [result], .. } else {
    raise InvalidResponse("expected exactly one search result")
  }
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
  let body = search_body(collection, query)
  decode_search(self.send(Post, "/multi_search", body~))
}
