///|
test "keyword preserves query, field priority, and raw filters" {
  let filter = "category:=`A&B` && year:>=2025"
  let search = Search::keyword(
    "蓝牙 & USB-C",
    ["title", "details.summary"],
    page=2,
    per_page=250,
    filter_by=filter,
  )
  assert_eq(search.params(), {
    "q": "蓝牙 & USB-C",
    "query_by": "title,details.summary",
    "page": "2",
    "per_page": "250",
    "filter_by": filter,
  })
}

///|
test "vector omits query_by, uses wildcard and keeps optional controls absent" {
  let search = Search::vector("item.embedding", [0.125, -0.875])
  assert_eq(search.params(), {
    "q": "*",
    "vector_query": "item.embedding:([0.125,-0.875])",
  })
}

///|
test "hybrid embeds k and alpha in vector_query, snapshots both arrays" {
  let fields = ["title"]
  let vector = [0.2, -0.5, 0.25]
  let search = Search::hybrid(
    "shoe",
    fields,
    "embedding",
    vector,
    k=50,
    alpha=0.8,
  )
  fields[0] = "changed"
  vector[0] = -0.7
  assert_eq(search.params(), {
    "q": "shoe",
    "query_by": "title",
    "vector_query": "embedding:([0.2,-0.5,0.25], k:50, alpha:0.8)",
  })
}

///|
fn assert_invalid_search(search : Search) -> Unit raise {
  try search.params() catch {
    InvalidArgument(_) => ()
    _ => fail("expected InvalidArgument")
  } noraise {
    _ => fail("accepted an invalid search")
  }
}

///|
test "rejects empty queries, invalid field lists, filters and pagination" {
  for
    search in [
      Search::keyword("  ", ["title"]),
      Search::keyword("a", []),
      Search::keyword("a", ["one,two"]),
      Search::keyword("a", ["ok", "\t"]),
      Search::keyword("a", ["title"], page=0),
      Search::keyword("a", ["title"], per_page=0),
      Search::keyword("a", ["title"], per_page=251),
      Search::keyword("a", ["title"], filter_by="   "),
      Search::hybrid("a", [], "embedding", [0.1]),
      Search::hybrid("a", ["title", "embedding"], "embedding", [0.1]),
    ] {
    assert_invalid_search(search)
  }
}

///|
test "rejects invalid vector fields and query grammar injection" {
  for field in ["", " ", "\n", "x y", "a,b", "a]", "e:([1], k:3)"] {
    assert_invalid_search(Search::vector(field, [0.1]))
  }
}

///|
test "rejects invalid vector components, k and hybrid weights" {
  assert_invalid_search(Search::vector("e", []))
  assert_invalid_search(Search::vector("e", [0.1], k=0))
  let zero = 0.0
  for value in [1.0 / zero, -1.0 / zero, zero / zero, 1.0e100] {
    assert_invalid_search(Search::vector("e", [0.2, value]))
  }
  for alpha in [-0.01, 1.01, zero / zero] {
    assert_invalid_search(Search::hybrid("a", ["title"], "e", [0.1], alpha~))
  }
}

///|
test "exclude raw fields without changing the original or vector query" {
  let original = Search::vector("embedding", [0.1, 0.2])
  let names = ["embedding", "body"]
  let lean = original.without_fields(names)
  names[0] = "id"
  assert_true(original.params().get("exclude_fields") is None)
  assert_eq(lean.params()["exclude_fields"], "embedding,body")
  assert_eq(lean.params()["vector_query"], original.params()["vector_query"])
  assert_eq(lean.without_fields([]).params(), original.params())
  for bad in ["", "a,b", "bad\nname"] {
    assert_true(
      validation_error(() => ignore(original.without_fields([bad]).params()))
      is Some(InvalidArgument(_)),
    )
  }
}
