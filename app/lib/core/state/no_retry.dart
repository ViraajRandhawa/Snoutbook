/// For a provider whose screen tells the person when a read fails: the
/// failure shows as soon as the read gives up.
///
/// Left alone, Riverpod runs a failed provider ten times more and calls it
/// loading meanwhile. The database client has by then tried four times over
/// 7 s itself, so with no signal a page stayed grey for almost two minutes
/// (sb47). A live read still comes back by itself: `watchRead` reads again
/// when its channel joins.
Duration? noRetry(int retryCount, Object error) => null;
