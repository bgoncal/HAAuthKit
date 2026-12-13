import Foundation

/// What the demo shows about the server it is signed in to, from `GET /api/config`.
struct ServerDetails: Decodable, Equatable {
    let locationName: String
    let version: String

    private enum CodingKeys: String, CodingKey {
        case locationName = "location_name"
        case version
    }
}
