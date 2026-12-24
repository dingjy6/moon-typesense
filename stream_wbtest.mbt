///|
async test "stream reports global offsets without consuming ahead" {
  let rows : Array[Json] = [
    { "id": "0" },
    { "id": "1" },
    { "id": "2" },
    { "id": "3" },
    { "id": "4" },
  ]
  let mut consumed = 0
  let source = rows
    .iter()
    .map(doc => {
      consumed += 1
      doc
    })
  let checkpoints = []
  let totals = stream_batches(
    source,
    2,
    (offset, report) => {
      checkpoints.push((offset, report.rows.length(), consumed))
    },
    batch => {
      let response = if batch.length() == 2 {
        "{\"success\":true}\n{\"success\":false,\"error\":\"bad\"}"
      } else {
        "{\"success\":true}"
      }
      decode_import(response, batch.length())
    },
  )
  assert_eq(checkpoints, [(0, 2, 2), (2, 2, 4), (4, 1, 5)])
  assert_eq(totals.succeeded, 3)
  assert_eq(totals.failed, 2)
  assert_eq(totals.batches, 3)
}

///|
async test "stream stops on ambiguous batch and retains last checkpoint" {
  let docs : Array[Json] = [{}, {}, {}, {}, {}]
  let source = docs.iter()
  let mut requests = 0
  let mut checkpoint = 0
  let stopped = try {
    ignore(
      stream_batches(
        source,
        2,
        (offset, report) => checkpoint = offset + report.rows.length(),
        batch => {
          requests += 1
          if requests == 2 {
            raise HttpError(503, "not ready")
          }
          decode_import(
            "{\"success\":true}\n{\"success\":true}",
            batch.length(),
          )
        },
      ),
    )
    false
  } catch {
    HttpError(503, _) => true
    e => raise e
  }
  assert_true(stopped)
  assert_eq(checkpoint, 2)
  assert_eq(requests, 2)
  assert_eq(source.count(), 1)
}

///|
async test "empty input is a no-op and invalid sizes fail before consuming" {
  let totals = stream_batches(Iter::empty(), 2, (_, _) => (), _ => {
    fail("sent empty batch")
  })
  assert_eq(totals.batches, 0)
  let source : Iter[Json] = [Json::null()].iter()
  let rejected = try {
    ignore(
      stream_batches(source, 0, (_, _) => (), _ => fail("unexpected request")),
    )
    false
  } catch {
    InvalidArgument(_) => true
    e => raise e
  }
  assert_true(rejected)
  assert_eq(source.count(), 1)
}
