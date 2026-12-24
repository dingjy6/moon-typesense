///|
/// Validation and protocol errors. HTTP failures and errors embedded in
/// multi_search carry the server status and a message which can contain data.
/// Transport failures (including timeouts) propagate from the standard library.
pub suberror ClientError {
  InvalidArgument(String)
  InvalidResponse(String)
  HttpError(Int32, String)
}
