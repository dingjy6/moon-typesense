///|
fn batch_error(documents : Array[Json]) -> ClientError? {
  try {
    ignore(encode_batch(documents))
    None
  } catch {
    err => Some(err)
  }
}

///|
fn import_error(body : String, expected : Int32) -> ClientError? {
  try {
    ignore(decode_import(body, expected))
    None
  } catch {
    err => Some(err)
  }
}

///|
test "all four import actions use Typesense wire names" {
  assert_eq(ImportAction::Create.wire(), "create")
  assert_eq(ImportAction::Upsert.wire(), "upsert")
  assert_eq(ImportAction::Update.wire(), "update")
  assert_eq(ImportAction::Emplace.wire(), "emplace")
}

///|
test "JSONL keeps nested data, unicode, quotes and embedded newlines in one record" {
  let documents : Array[Json] = [
    { "title": "月兔\n\"one\"\r\n", "meta": { "rank": 2 } },
    { "id": "42", "embedding": [1, 2, 3] },
  ]
  let body = encode_batch(documents)
  let lines = body.split("\n").collect()
  assert_eq(lines.length(), 2)
  for i, line in lines {
    assert_true(@json.parse(line) == documents[i])
  }
}

///|
test "reject invalid batches before sending any records" {
  assert_true(batch_error([]) is Some(InvalidArgument(_)))
  let documents : Array[Json] = [{ "id": "a" }, "private-value"]
  guard batch_error(documents) is Some(InvalidArgument(message)) else {
    fail("scalar document accepted")
  }
  assert_eq(message, "expected an object at batch index 1")
  let number = Json::number(1, repr="1}\n{\"id\":2")
  assert_true(batch_error([{ "id": number }]) is Some(InvalidArgument(_)))
}

///|
test "HTTP 200 can contain a mixture of successes and failures" {
  let body =
    #|{"success":true,"id":"42"}
    #|{"success":false,"error":"Bad JSON.","document":"[bad doc]"}
    #|{"success":false,"error":"Duplicate.","code":409}
    #|{"success":true}
  let report = decode_import(body, 4)
  assert_eq(report.succeeded, 2)
  assert_eq(report.failed, 2)
  assert_eq(report.rows.length(), 4)
  for index, row in report.rows {
    assert_eq(row.index, index)
  }
  assert_true(report.rows[0].success)
  assert_true(report.rows[0].id == Some("42"))
  assert_false(report.rows[1].success)
  assert_true(report.rows[1].error == Some("Bad JSON."))
  assert_true(report.rows[1].code is None)
  assert_true(report.rows[2].code == Some(409))
  assert_true(report.rows[3].success)
  assert_true(report.rows[3].id is None)
}

///|
test "accept LF and CRLF with or without a final terminator" {
  let ok = "{\"success\":true}"
  for separator in ["\n", "\r\n"] {
    for ending in ["", separator] {
      let result = decode_import(ok + separator + ok + ending, 2)
      assert_eq(result.succeeded, 2)
      assert_eq(result.failed, 0)
    }
  }
}

///|
test "reject blank, truncated and excess results to preserve index correspondence" {
  let ok = "{\"success\":true}"
  assert_true(import_error("", 0) is Some(InvalidArgument(_)))
  assert_true(import_error("", -1) is Some(InvalidArgument(_)))
  assert_true(import_error("", 1) is Some(InvalidResponse(_)))
  assert_true(import_error(ok, 2) is Some(InvalidResponse(_)))
  assert_true(import_error(ok + "\n" + ok, 1) is Some(InvalidResponse(_)))
  for body in ["\n" + ok, ok + "\n\n", ok + "\n  \n" + ok] {
    assert_true(import_error(body, 2) is Some(InvalidResponse(_)))
  }
}

///|
test "reject ambiguous or malformed receipts without exposing raw data" {
  for
    line in [
      "{}", "true", "{\"success\":1}", "{\"success\":false}", "{\"success\":true,\"success\":false,\"error\":\"Bad JSON.\"}",
      "{\"success\":false,\"error\":\"Bad JSON.\",\"code\":\"invalid\"}",
    ] {
    assert_true(import_error(line, 1) is Some(InvalidResponse(_)))
  }
  let body = "{\"success\":true}\n{\"document\":\"private-value\""
  guard import_error(body, 2) is Some(InvalidResponse(message)) else {
    fail("truncated JSON accepted")
  }
  assert_eq(message, "invalid import result on line 2")
}
