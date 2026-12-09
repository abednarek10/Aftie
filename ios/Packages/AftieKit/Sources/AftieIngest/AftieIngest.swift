import AftieCore

/// Ingestion pipeline (ARCHITECTURE §3). Scaffold only: every source will produce one
/// `IngestCandidate`, resolved by one `CandidateResolver` and committed through one write path.
/// Filled in from milestone M5. Pure logic plus on-device Apple frameworks behind protocols;
/// raw sources (photos, calendar, OCR text) never leave the device.
public enum AftieIngest {
    /// Bumped when the candidate wire shape changes, so the share extension and app agree.
    public static let schemaVersion = 1
}
