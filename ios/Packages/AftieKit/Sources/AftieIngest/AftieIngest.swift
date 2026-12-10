import AftieCore

/// Ingestion pipeline (ARCHITECTURE §3). Every source produces `IngestCandidate`s, which one
/// `CandidateResolver` dedupes, resolves (`/events/resolve`, batched) and scores (`Confidence`), and the
/// app commits through one write path after a confirm tap. Pure logic; the Apple frameworks that read
/// photos and calendars live in the app behind protocols. Raw sources never leave the device.
public enum AftieIngest {
    /// Bumped when the candidate wire shape changes, so the share extension and app agree.
    public static let schemaVersion = 2
}
