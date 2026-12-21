import ActivityKit
import Foundation

@available(iOS 16.1, *)
struct ProviderRequestAttributes: ActivityAttributes {
  let jobId: String
  let offerId: String
  let recipientUid: String

  struct ContentState: Codable, Hashable {
    let serviceTitle: String
    let expiresAtMs: Int64

    var expiration: Date? {
      guard expiresAtMs > 0 else { return nil }
      return Date(timeIntervalSince1970: Double(expiresAtMs) / 1_000)
    }
  }

  var offerLink: ProviderOfferLink {
    ProviderOfferLink(jobId: jobId, offerId: offerId, recipientUid: recipientUid)
  }
}

struct ProviderOfferLink: Equatable {
  static let scheme = "barrr-provider"
  private static let host = "offer"

  let jobId: String
  let offerId: String
  let recipientUid: String

  init(jobId: String, offerId: String, recipientUid: String) {
    self.jobId = jobId
    self.offerId = offerId
    self.recipientUid = recipientUid
  }

  init?(url: URL) {
    guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          parts.scheme == Self.scheme, parts.host == Self.host, parts.path.isEmpty,
          parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
          let items = parts.queryItems, items.count == 3 else { return nil }

    func value(_ key: String) -> String? {
      guard let value = items.first(where: { $0.name == key })?.value,
            Self.validID(value) else { return nil }
      return value
    }

    guard let jobId = value("jobId"), let offerId = value("offerId"),
          let recipientUid = value("recipientUid") else { return nil }
    self.init(jobId: jobId, offerId: offerId, recipientUid: recipientUid)
  }

  var url: URL? {
    var parts = URLComponents()
    parts.scheme = Self.scheme
    parts.host = Self.host
    parts.queryItems = [
      URLQueryItem(name: "jobId", value: jobId),
      URLQueryItem(name: "offerId", value: offerId),
      URLQueryItem(name: "recipientUid", value: recipientUid),
    ]
    return parts.url
  }

  var payload: [String: String] {
    ["type": "offer", "jobId": jobId, "offerId": offerId, "recipientUid": recipientUid]
  }

  var hasValidIDs: Bool {
    [jobId, offerId, recipientUid].allSatisfy(Self.validID)
  }

  private static func validID(_ value: String) -> Bool {
    !value.isEmpty && value.utf8.count <= 1_500 && value != "." && value != ".."
      && !value.contains("/") && value.rangeOfCharacter(from: .controlCharacters) == nil
  }
}
