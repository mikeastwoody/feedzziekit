// Calls the test bundle's `FeedzzieTestsDidLoad` (TemporaryDefaults.swift) as
// soon as the bundle loads, before XCTest asks any class for its tests and
// before any of them opens the SDK's suite, whichever tests the run selects.

extern void FeedzzieTestsDidLoad(void);

__attribute__((constructor))
static void FeedzzieTestsHook(void) {
    FeedzzieTestsDidLoad();
}
