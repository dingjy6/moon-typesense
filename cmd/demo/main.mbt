///|
/// This sample creates a disposable collection on localhost. Never delete
/// anything unless this invocation successfully created it.
async fn main {
  guard @env.get_env_var("TYPESENSE_API_KEY") is Some(key) else {
    fail("Set TYPESENSE_API_KEY for your local test instance.")
  }
  let client = @ts.Client::new("http://127.0.0.1:18108", key)
  assert_true(client.health())
  let name = "moon_typesense_demo_\{@env.now()}"
  let schema : Json = {
    "name": Json::string(name),
    "fields": [
      { "name": "title", "type": "string" },
      { "name": "published", "type": "bool", "facet": true },
      { "name": "embedding", "type": "float[]", "num_dim": 3 },
    ],
  }
  ignore(client.create_collection(schema))
  {
    defer @async.protect_from_cancel(() => {
      ignore(client.delete_collection(name))
    })
    exercise(client, name)
  }
  println("cleanup: disposable collection removed")
}

///|
async fn exercise(client : @ts.Client, name : String) -> Unit {
  guard client.get_collection(name) is { "name": String(actual), .. } &&
    name == actual else {
    fail("collection metadata mismatch")
  }
  let batch : Array[Json] = [
    {
      "id": "a",
      "title": "MoonBit search",
      "published": true,
      "embedding": [1, 0, 0],
    },
    {
      "id": "b",
      "title": "MoonBit draft",
      "published": false,
      "embedding": [0, 1, 0],
    },
    {
      "id": "c",
      "title": "指南\n索引",
      "published": true,
      "embedding": [0, 0],
    },
  ]
  let report = client.import_documents(name, batch, action=Upsert)
  assert_eq(report.succeeded, 2)
  assert_eq(report.failed, 1)
  let rejected = report.rows.filter(row => !row.success)
  assert_eq(rejected[0].index, 2)
  assert_true(rejected[0].error is Some(_))
  assert_eq(report.rows[0].id, Some("a"))
  println("import: 2 succeeded, 1 failed at index 2")
  let fixed : Json = {
    "id": "c",
    "title": "指南\n索引",
    "published": true,
    "embedding": [0, 0, 1],
  }
  ignore(client.upsert(name, fixed))
  let doc = client.get_document(name, "c")
  assert_true(doc is { "title": "指南\n索引", .. })
  println("repair: c retrieved with Unicode and newline intact")
  let text = @ts.Search::keyword(
    "MoonBit",
    ["title"],
    filter_by="published:=true",
    per_page=1,
  )
  let keyword = client.search(name, text)
  assert_eq(keyword.found, 1)
  assert_true(keyword.hits[0].document is { "id": "a", .. })
  let vector = client.search(
    name,
    @ts.Search::vector("embedding", [0.0, 0.0, 1.0], k=2).without_fields([
      "embedding",
    ]),
  )
  assert_true(vector.hits[0].document is { "id": "c", .. })
  assert_false(vector.hits[0].document is { "embedding": _, .. })
  assert_true(vector.hits[0].vector_distance is Some(d) && d < 0.001)
  let mixed = @ts.Search::hybrid(
    "MoonBit",
    ["title"],
    "embedding",
    [1.0, 0.0, 0.0],
    alpha=0.6,
    k=2,
  )
  let hybrid = client.search(name, mixed)
  assert_true(hybrid.hits[0].document is { "id": "a", .. })
  println("top hits: filtered keyword=a, vector=c, hybrid=a")
  let none = client.search(name, @ts.Search::keyword("notpresentzz", ["title"]))
  assert_eq(none.found, 0)
  let missing = try {
    ignore(client.search(name + "_missing", text))
    false
  } catch {
    @ts.HttpError(404, _) => true
    err => raise err
  }
  assert_true(missing)
  println("errors: empty matches and missing collections distinguished")
  let fed = client.multi_search([
    (name, text),
    (name + "_missing", text),
    (name, mixed),
  ])
  assert_true(fed[0] is Ok(first) && first.found == 1)
  assert_true(fed[1] is Err(@ts.HttpError(404, _)))
  assert_true(fed[2] is Ok(last) && last.found > 0)
  println("federated: success, 404, success in input order")
  let updates : Array[Json] = [
    { "id": "a", "published": true },
    { "id": "b", "published": true },
    { "id": "absent", "published": true },
  ]
  let rejected_indices = []
  let totals = client.import_stream(
    name,
    updates.iter(),
    action=Update,
    batch_size=2,
    on_batch=(offset, chunk) => {
      for row in chunk.rows {
        if !row.success {
          rejected_indices.push(offset + row.index)
        }
      }
    },
  )
  assert_eq(totals.batches, 2)
  assert_eq(totals.succeeded, 2)
  assert_eq(totals.failed, 1)
  assert_eq(rejected_indices, [2])
  assert_eq(client.search(name, text).found, 2)
  println("stream: 2 batches, failed update at global index 2")
}
