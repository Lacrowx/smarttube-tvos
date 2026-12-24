import Foundation

/// The countries YouTube has content for, by their ISO codes: the one whose live streams the Live page
/// shows, and the viewer's own for Home and search without an account.
public enum LiveRegion {
    /// Those YouTube offers. For any other one its Live channel is empty.
    public static let codes = [
        "AE", "AM", "AR", "AT", "AU", "AZ", "BA", "BD", "BE", "BG", "BH", "BO", "BR", "BY", "CA", "CH", "CL", "CO",
        "CR", "CY", "CZ", "DE", "DK", "DO", "DZ", "EC", "EE", "EG", "ES", "FI", "FR", "GB", "GE", "GH", "GR", "GT",
        "HK", "HN", "HR", "HU", "ID", "IE", "IL", "IN", "IQ", "IS", "IT", "JM", "JO", "JP", "KE", "KH", "KR", "KW",
        "KZ", "LA", "LB", "LI", "LK", "LT", "LU", "LV", "LY", "MA", "MD", "ME", "MK", "MT", "MX", "MY", "NG", "NI",
        "NL", "NO", "NP", "NZ", "OM", "PA", "PE", "PG", "PH", "PK", "PL", "PR", "PT", "PY", "QA", "RO", "RS", "RU",
        "SA", "SE", "SG", "SI", "SK", "SN", "SV", "TH", "TN", "TR", "TW", "TZ", "UA", "UG", "US", "UY", "VE", "VN",
        "YE", "ZA", "ZW",
    ]

    /// The viewer's choice, else the Apple TV's region; the US when YouTube doesn't offer that.
    public static func code(
        chosen: String?, device: String? = Locale.current.region?.identifier
    ) -> String {
        [chosen, device].compactMap { $0 }.first(where: codes.contains) ?? "US"
    }
}
