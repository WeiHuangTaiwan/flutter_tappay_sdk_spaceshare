import Foundation

/// The provider's numeric status and the plugin's stable error code are independent.
struct TapPayResult {
  enum Code: String {
    case busy, cancelled, timedOut, unavailable, invalidConfiguration, invalidInput, providerFailure
  }

  let success: Bool
  let code: Code?
  let message: String?
  let status: Int?
  let prime: String?
  let attemptId: String?
  let cardLastFour: String?

  static func ok(prime: String? = nil, attemptId: String? = nil, cardLastFour: String? = nil) -> Self {
    // Never derive these digits from the raw card number or return a longer value.
    let digits = cardLastFour.flatMap { value in
      value.utf8.count == 4 && value.utf8.allSatisfy({ (48...57).contains($0) }) ? value : nil
    }
    return Self(success: true, code: nil, message: nil, status: nil,
                prime: prime, attemptId: attemptId, cardLastFour: digits)
  }

  static func failure(_ code: Code, _ message: String, status: Int? = nil) -> Self {
    Self(success: false, code: code, message: message, status: status, prime: nil, attemptId: nil, cardLastFour: nil)
  }

  func toDictionary(deviceId: String? = nil) -> [String: Any?] {
    let device = deviceId?.trimmingCharacters(in: .whitespacesAndNewlines)
    return ["success": success, "code": code?.rawValue, "message": message,
            "status": status, "prime": prime, "attemptId": attemptId,
            "cardLastFour": cardLastFour, "deviceId": device?.isEmpty == false ? device : nil]
  }
}

// Flutter's standard message codec uses NSNumber for both integers and booleans.
// A numeric 0/1 must not select an environment or mark a payment as successful.
func channelBool(_ value: Any?) -> Bool? {
  guard let number = value as? NSNumber,
        CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
  return number.boolValue
}
