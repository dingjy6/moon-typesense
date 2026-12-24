///|
/// Counts across all completed batches. Row failures do not stop the stream.
pub struct ImportTotals {
  batches : Int32
  succeeded : Int32
  failed : Int32
}

///|
/// Import from a lazy iterator with at most batch_size documents per request.
/// The callback receives the original zero-based offset and a batch-local
/// report. Persist offset + report.rows.length() as the next checkpoint.
/// Transport errors stop iteration. Earlier batches stay committed and the
/// current one may already have been applied. There is no automatic retry.
pub async fn Client::import_stream(
  self : Client,
  collection : String,
  documents : Iter[Json],
  batch_size~ : Int32,
  on_batch~ : (Int32, ImportReport) -> Unit,
  action~ : ImportAction = Create,
) -> ImportTotals {
  stream_batches(documents, batch_size, on_batch, batch => {
    self.import_documents(collection, batch, action~)
  })
}

///|
async fn stream_batches(
  documents : Iter[Json],
  size : Int32,
  on_batch : (Int32, ImportReport) -> Unit,
  send : async (Array[Json]) -> ImportReport,
) -> ImportTotals {
  if size <= 0 {
    raise InvalidArgument("batch_size must be positive")
  }
  let mut batches = 0
  let mut succeeded = 0
  let mut failed = 0
  while true {
    let batch = documents.take(size).collect()
    if batch.is_empty() {
      break
    }
    let result = send(batch)
    on_batch(succeeded + failed, result)
    succeeded += result.succeeded
    failed += result.failed
    batches += 1
  }
  { batches, succeeded, failed, }
}
