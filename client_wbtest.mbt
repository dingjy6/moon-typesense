///|
fn validation_error(f : () -> Unit raise ClientError) -> ClientError? {
  try {
    f()
    None
  } catch {
    e => Some(e)
  }
}

///|
test "canonicalize origins, reject embedded credentials and unsafe header bytes" {
  let db = Client::new("https://search.example:443/", "key")
  assert_eq(db.origin, "https://search.example:443")
  for
    url in [
      "", "example.org", "http://", "ftp://localhost", "http://localhost:0", "http://localhost:65536",
      "http://bad host", "http://user:pw@host", "http://host/some/path", "https://host?q=x",
      "http://host#fragment", "http://host\\evil", "http://host\r\ninjected",
    ] {
    let error = validation_error(() => ignore(Client::new(url, "key")))
    assert_true(error is Some(InvalidArgument(_)))
  }
  for key in ["", " ", "\r\nX-Extra: value", "x\t", "🔑"] {
    let error = validation_error(() => {
      ignore(Client::new("http://localhost", key))
    })
    assert_true(error is Some(InvalidArgument(_)))
  }
  assert_true(
    validation_error(() => {
      ignore(Client::new("http://localhost", "k", timeout_ms=0))
    })
    is Some(InvalidArgument(_)),
  )
}

///|
test "utf8 path segments cannot add parameters or traverse" {
  assert_eq(
    collection_path("中文 ?#%"),
    "/collections/%E4%B8%AD%E6%96%87%20%3F%23%25",
  )
  assert_eq(path_part("a/b+&"), "a%2Fb%2B%26")
  for value in [".", "..", "", " ", "id\n"] {
    assert_true(
      validation_error(() => ignore(path_part(value)))
      is Some(InvalidArgument(_)),
    )
  }
}

///|
test "HTTP status is preserved even for a non-JSON proxy error" {
  assert_eq(checked_body(201, "{}"), "{}")
  let conflict = validation_error(() => {
    ignore(checked_body(409, "{\"message\":\"already exists\"}"))
  })
  assert_true(conflict is Some(HttpError(409, "already exists")))
  let proxy = validation_error(() => {
    ignore(checked_body(502, "<html>private</html>"))
  })
  assert_true(proxy is Some(HttpError(502, "Typesense request failed")))
}

///|
test "search payload preserves literal strings inside one JSON request" {
  let q = "C++ & 中文\n\"'"
  let encoded = search_body([("titles", Search::keyword(q, ["name"]))])
  let parsed = response_object(encoded)
  guard parsed
    is { "searches": [{ "q": String(actual), "collection": "titles", .. }], .. } else {
    fail("bad envelope")
  }
  assert_eq(actual, q)
}

///|
test "search preserves rank metadata, distance and exact large integers" {
  let page = decode_search(
    (
      #|{"results":[{"found":11,"page":2,"hits":[{"document":{"id":"1"},"text_match":9007199254740993},{"document":{"id":"2"},"vector_distance":0.3}]}]}
    ),
  )
  assert_eq(page.page, 2)
  assert_eq(page.found, 11)
  assert_eq(page.hits.length(), 2)
  assert_true(page.hits[0].vector_distance is None)
  assert_true(page.hits[0].raw.stringify().contains("9007199254740993"))
  assert_eq(page.hits[1].vector_distance, Some(0.3))
  assert_true(page.hits[1].document is { "id": "2", .. })
}

///|
test "distinguish no hits and embedded search errors" {
  let page = decode_search(
    (
      #|{"results":[{"found":0,"page":1,"hits":[]}]}
    ),
  )
  assert_eq(page.hits.length(), 0)
  let error = validation_error(() => {
    ignore(
      decode_search(
        (
          #|{"results":[{"error":"bad field","code":400}]}
        ),
      ),
    )
  })
  assert_true(error is Some(HttpError(400, "bad field")))
}

///|
test "reject inconsistent page counts, malformed documents and duplicate keys" {
  for
    body in [
      "[]", "{}", "not json", "{\"results\":[]}", "{\"results\":[{},{}]}", "{\"results\":[{\"hits\":[],\"page\":0,\"found\":1}]}",
      "{\"results\":[{\"hits\":[{\"document\":{}}],\"page\":1,\"found\":0}]}", "{\"results\":[{\"hits\":[{\"document\":1}],\"page\":1,\"found\":1}]}",
      "{\"results\":[{\"hits\":[],\"page\":1,\"found\":0.5}]}", "{\"results\":[{\"hits\":[],\"page\":1,\"found\":0,\"found\":1}]}",
      "{\"results\":[{\"hits\":[{\"document\":{},\"vector_distance\":\"0.2\"}],\"page\":1,\"found\":1}]}",
    ] {
    guard validation_error(() => ignore(decode_search(body)))
      is Some(InvalidResponse(_)) else {
      fail("unexpected acceptance of \{body}")
    }
  }
}

///|
test "federated search keeps successful neighbors of a rejected query" {
  let body =
    #|{"results":[{"found":0,"page":1,"hits":[]},{"code":404,"error":"missing"},{"found":1,"page":1,"hits":[{"document":{"id":"9"}}]}]}
  let outcomes = decode_many(body, 3)
  assert_true(outcomes[0] is Ok(page) && page.found == 0)
  assert_true(outcomes[1] is Err(HttpError(404, "missing")))
  assert_true(outcomes[2] is Ok(page) && page.found == 1)
  assert_true(
    validation_error(() => ignore(decode_many(body, 2)))
    is Some(InvalidResponse(_)),
  )
  assert_true(
    validation_error(() => ignore(search_body([]))) is Some(InvalidArgument(_)),
  )
}

///|
test "federated search fails closed on corrupt pages" {
  let body =
    #|{"results":[{"code":404,"error":"missing"},{"found":1,"page":1,"hits":[{}]}]}
  assert_true(
    validation_error(() => ignore(decode_many(body, 2)))
    is Some(InvalidResponse(_)),
  )
}
