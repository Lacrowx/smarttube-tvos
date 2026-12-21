import Testing

/// Parent of every suite that drives the global `CurrentQueueStore.shared`
/// (the playback view models read it directly). `.serialized` applies to all
/// nested suites, so one suite can no longer replace or clear the queue while
/// another is mid-test. Also of the suite whose notifications reach every player.
@Suite(.serialized)
enum CurrentQueueStoreSharedSuites {}
