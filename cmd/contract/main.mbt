///|
/// Run a real loopback server for failure paths that are hard to provoke on a
/// healthy Typesense instance. No external network or credentials required.
async fn main {
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let origin = "http://\{server.local_addr()}"
  let fake_key = "fixture-secret"
  let observed = []
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((req, conn) => {
        observed.push(req.path)
        assert_eq(req.headers.get("x-typesense-api-key"), Some(fake_key))
        assert_false(req.path.contains(fake_key))
        conn.skip_request_body()
        match req.path {
          "/collections/books/documents/one%20%26%20two" => {
            conn.send_response(403, "Forbidden")
            conn.text.write("{\"message\":\"denied\"}")
          }
          "/collections/books/documents?action=upsert" => {
            conn.send_response(503, "Service Unavailable")
            conn.text.write("temporary upstream failure")
          }
          "/multi_search" => {
            assert_eq(req.headers.get("content-type"), Some("application/json"))
            conn.send_response(200, "OK")
            conn.text.write("{\"results\":[")
          }
          "/health" => {
            @async.sleep(3000)
            conn.send_response(200, "OK")
            conn.text.write("{\"ok\":true}")
          }
          _ => fail("unexpected request")
        }
      })
    }
    let db = @ts.Client::new(origin, fake_key)
    let forbidden = try {
      ignore(db.get_document("books", "one & two"))
      false
    } catch {
      @ts.HttpError(403, "denied") => true
      e => raise e
    }
    assert_true(forbidden)
    let unavailable = try {
      ignore(db.upsert("books", { "id": "one" }))
      false
    } catch {
      @ts.HttpError(503, _) => true
      e => raise e
    }
    assert_true(unavailable)
    let malformed = try {
      ignore(db.search("books", @ts.Search::keyword("moon", ["title"])))
      false
    } catch {
      @ts.InvalidResponse(_) => true
      e => raise e
    }
    assert_true(malformed)
    let timed_out = try {
      ignore(@ts.Client::new(origin, fake_key, timeout_ms=300).health())
      false
    } catch {
      @async.TimeoutError => true
      e => raise e
    }
    assert_true(timed_out)
    assert_eq(observed.length(), 4)
  }
  println(
    "contract: header, escaped path, HTTP errors, no write retry, malformed JSON and timeout passed",
  )
}
