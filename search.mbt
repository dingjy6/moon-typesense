///|
/// A search using text, a caller-provided embedding, or both. Constructors
/// snapshot array inputs. Parameters are validated before sending the request.
pub struct Search {
  q : String
  priv excluded : Array[String]
  priv query_by : Array[String]?
  priv embedding : SearchEmbedding?
  page : Int32?
  per_page : Int32?
  filter_by : String?
}

///|
priv struct SearchEmbedding {
  field : String
  values : Array[Double]
  k : Int32?
  alpha : Double?
}

///|
/// Match text against fields in priority order. Use "*" for all documents.
/// The optional filter is a Typesense filter expression, passed through as-is.
/// Page numbers start at one, with at most 250 hits on each page.
pub fn Search::keyword(
  q : String,
  query_by : Array[String],
  page? : Int32,
  per_page? : Int32,
  filter_by? : String,
) -> Search {
  {
    q,
    excluded: [],
    query_by: Some(query_by.copy()),
    embedding: None,
    page,
    per_page,
    filter_by,
  }
}

///|
/// Find the nearest neighbors of a non-empty, finite embedding. The field must
/// hold vectors with matching dimensions. Leave k unset for server defaults.
pub fn Search::vector(
  field : String,
  values : Array[Double],
  k? : Int32,
  page? : Int32,
  per_page? : Int32,
  filter_by? : String,
) -> Search {
  {
    q: "*",
    excluded: [],
    query_by: None,
    embedding: Some({ field, values: values.copy(), k, alpha: None, }),
    page,
    per_page,
    filter_by,
  }
}

///|
/// Fuse keyword and nearest-neighbor results. List only text fields in
/// query_by. The optional vector weight alpha ranges from zero to one.
pub fn Search::hybrid(
  q : String,
  query_by : Array[String],
  field : String,
  values : Array[Double],
  alpha? : Double,
  k? : Int32,
  page? : Int32,
  per_page? : Int32,
  filter_by? : String,
) -> Search {
  {
    q,
    excluded: [],
    query_by: Some(query_by.copy()),
    embedding: Some({ field, values: values.copy(), k, alpha, }),
    page,
    per_page,
    filter_by,
  }
}

///|
fn SearchEmbedding::encode(self : SearchEmbedding) -> String raise ClientError {
  // A field name sits inside the vector_query grammar, not a quoted JSON value.
  if self.field.is_empty() ||
    self.field.contains_any(chars=":,()[]") ||
    self.field.iter().any(c => c.is_whitespace() || c.is_control()) {
    raise InvalidArgument("invalid vector field name")
  }
  if self.values.is_empty() {
    raise InvalidArgument("a query vector cannot be empty")
  }
  let query = StringBuilder()
  query.write_string("\{self.field}:([")
  for i, value in self.values {
    // The server stores vector components in float[] (32-bit).
    if !value.is_finite() || value.abs() > 3.4028234663852886e38 {
      raise InvalidArgument("invalid vector component at index \{i}")
    }
    if i > 0 {
      query.write_char(',')
    }
    query.write_string(value.to_string())
  }
  query.write_char(']')
  if self.k is Some(k) {
    if k < 1 {
      raise InvalidArgument("k must be positive")
    }
    query.write_string(", k:\{k}")
  }
  if self.alpha is Some(alpha) {
    if !alpha.is_finite() || alpha < 0.0 || alpha > 1.0 {
      raise InvalidArgument("alpha must be between 0 and 1")
    }
    query.write_string(", alpha:\{alpha}")
  }
  query.write_char(')')
  query.to_string()
}

///|
/// Return a copy with these response fields omitted. Passing [] clears a
/// previous exclusion. This controls payload size, not authorization.
pub fn Search::without_fields(self : Search, fields : Array[String]) -> Search {
  { ..self, excluded: fields.copy(), }
}

///|
fn joined_fields(
  fields : Array[String],
  param : String,
) -> String raise ClientError {
  if fields.is_empty() ||
    fields.any(field => {
      field.is_blank() ||
      field.contains_char(',') ||
      field.iter().any(c => c.is_control())
    }) {
    raise InvalidArgument(param + " must list individual non-blank field names")
  }
  fields.join(",")
}

///|
fn Search::params(self : Search) -> Map[String, String] raise ClientError {
  if self.q.is_blank() {
    raise InvalidArgument("q cannot be blank, use * for all documents")
  }
  let params : Map[String, String] = { "q": self.q }
  if self.query_by is Some(fields) {
    if self.embedding is Some(vector) && fields.contains(vector.field) {
      raise InvalidArgument("omit the explicit vector field from query_by")
    }
    params["query_by"] = joined_fields(fields, "query_by")
  }
  if !self.excluded.is_empty() {
    params["exclude_fields"] = joined_fields(self.excluded, "exclude_fields")
  }
  if self.embedding is Some(embedding) {
    params["vector_query"] = embedding.encode()
  }
  if self.page is Some(page) {
    if page < 1 {
      raise InvalidArgument("page must be positive")
    }
    params["page"] = page.to_string()
  }
  if self.per_page is Some(per_page) {
    if per_page < 1 || per_page > 250 {
      raise InvalidArgument("per_page must be between 1 and 250")
    }
    params["per_page"] = per_page.to_string()
  }
  if self.filter_by is Some(filter) {
    if filter.is_blank() {
      raise InvalidArgument("filter_by cannot be blank")
    }
    params["filter_by"] = filter
  }
  params
}
