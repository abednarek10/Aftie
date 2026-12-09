import Testing
@testable import AftieIngest

@Suite("AftieIngest scaffold")
struct AftieIngestScaffoldTests {
    @Test func linksAndExposesSchemaVersion() {
        #expect(AftieIngest.schemaVersion >= 1)
    }
}
