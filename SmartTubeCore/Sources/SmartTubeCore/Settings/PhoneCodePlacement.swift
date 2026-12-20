/// Where the player offers the QR code of the phone page.
public enum PhoneCodePlacement: String, Codable, CaseIterable, Sendable {
    /// A button among the player's controls.
    case controls
    /// In a corner of the video until the first phone has opened the page.
    case corner
}
