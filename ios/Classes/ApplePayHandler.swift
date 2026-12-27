import Foundation
import PassKit
import TPDirect

/// A native sheet and a Dart backend decision both belong to a single attempt.
/// Only the main queue mutates state and invokes Flutter replies.
final class ApplePayHandler: NSObject {
  private struct Configuration {
    let id: String
    let name: String
    let networks: [PKPaymentNetwork]
  }

  private enum Phase {
    case waitingForPrime(String, (TapPayResult) -> Void)
    case waitingForServer(String)
    case abandoned
    case closing
  }

  typealias CreateSheet = (TPDMerchant, TPDConsumer, TPDCart, TPDApplePayDelegate) -> TPDApplePay?
  private let canMakePayments: ([PKPaymentNetwork]) -> Bool
  private let schedule: (TimeInterval, DispatchWorkItem) -> Void
  private let createSheet: CreateSheet

  init(canMakePayments: @escaping ([PKPaymentNetwork]) -> Bool = { TPDApplePay.canMakePayments(usingNetworks: $0) },
       schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void = {
         DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
       },
       createSheet: @escaping CreateSheet = { TPDApplePay.setupWthMerchant($0, with: $1, with: $2, withDelegate: $3) }) {
    self.canMakePayments = canMakePayments
    self.schedule = schedule
    self.createSheet = createSheet
  }

  private var configuration: Configuration?
  private var sheet: TPDApplePay?
  private var phase: Phase?
  private var timeout: DispatchWorkItem?
  // Reusing an ID after a timeout would make a delayed decision indistinguishable.
  private var usedAttemptIds = Set<String>()
  private static let networks: [String: PKPaymentNetwork] = [
    "visa": .visa, "masterCard": .masterCard, "amex": .amex, "jcb": .JCB
  ]

  var busy: Bool { sheet != nil }

  func reset() {
    configuration = nil
  }

  func configure(_ args: [String: Any]) -> TapPayResult {
    guard !busy else { return .failure(.busy, "An Apple Pay request is in progress.") }
    reset()
    guard let id = (args["merchantId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
          !id.isEmpty,
          let name = (args["merchantName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
          !name.isEmpty else {
      return .failure(.invalidConfiguration, "Apple Pay merchant ID and name are required.")
    }
    let cardTypes = args["cardTypes"] as? [String] ?? ["visa", "masterCard", "amex", "jcb"]
    let networks = cardTypes.compactMap { Self.networks[$0] }
    guard !networks.isEmpty, canMakePayments(networks) else {
      return .failure(.unavailable, "Apple Pay is unavailable for these networks.")
    }
    configuration = Configuration(id: id, name: name, networks: networks)
    return .ok()
  }

  func request(_ args: [String: Any], reply: @escaping (TapPayResult) -> Void) {
    guard !busy else { return reply(.failure(.busy, "An Apple Pay request is in progress.")) }
    guard let config = configuration else {
      return reply(.failure(.invalidConfiguration, "Initialize Apple Pay first."))
    }
    guard canMakePayments(config.networks) else {
      return reply(.failure(.unavailable, "Apple Pay is unavailable for these networks."))
    }
    guard let id = args["attemptId"] as? String,
          !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !usedAttemptIds.contains(id) else {
      return reply(.failure(.invalidInput, "A unique Apple Pay attempt ID is required."))
    }
    guard let country = args["countryCode"] as? String, country.count == 2,
          let currency = args["currencyCode"] as? String, currency.count == 3,
          (country + currency).allSatisfy({ $0.isASCII && $0.isLetter }),
          let items = args["cartItems"] as? [[String: Any]], let cart = Self.makeCart(items) else {
      return reply(.failure(.invalidInput, "Invalid Apple Pay cart, country or currency."))
    }

    let merchant = TPDMerchant()
    merchant.applePayMerchantIdentifier = config.id
    merchant.merchantName = config.name
    merchant.merchantCapability = .capability3DS
    merchant.supportedNetworks = config.networks
    merchant.countryCode = country.uppercased()
    merchant.currencyCode = currency.uppercased()
    // Tokenization needs no contact information.
    let consumer = TPDConsumer()
    consumer.requiredBillingAddressFields = []
    consumer.requiredShippingAddressFields = []
    guard let payment = createSheet(merchant, consumer, cart, self) else {
      return reply(.failure(.unavailable, "Could not create the Apple Pay sheet."))
    }
    usedAttemptIds.insert(id)
    sheet = payment
    phase = .waitingForPrime(id, reply)
    armTimeout(for: payment, seconds: 120)
    payment.startPayment()
  }

  static func makeCart(_ items: [[String: Any]]) -> TPDCart? {
    let cart = TPDCart()
    cart.isAmountPending = false
    cart.isShowTotalAmount = true
    var total = Decimal.zero
    for raw in items {
      // Reject the whole cart if any item is malformed. Dropping an item changes the total.
      guard let name = raw["name"] as? String, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            channelBool(raw["price"]) == nil, let price = raw["price"] as? Double, price.isFinite,
            var amount = Decimal(string: String(price), locale: Locale(identifier: "en_US_POSIX")) else {
        return nil
      }
      var sum = Decimal.zero
      guard NSDecimalAdd(&sum, &total, &amount, .plain) == .noError else { return nil }
      total = sum
      cart.add(TPDPaymentItem(itemName: name, withAmount: NSDecimalNumber(decimal: amount), withIsVisible: true))
    }
    return total > 0 ? cart : nil
  }

  func report(_ paid: Bool?, attemptId: String?) -> TapPayResult {
    guard let paid = paid, let payment = sheet,
          case let .waitingForServer(id) = phase, id == attemptId else {
      return .failure(.invalidInput, "Expected the result for the pending Apple Pay attempt.")
    }
    close(payment, paid: paid)
    return .ok()
  }

  func cancel(attemptId: String?) -> TapPayResult {
    if let payment = sheet {
      switch phase {
      case let .waitingForPrime(id, reply) where id == attemptId:
        // TPDirect has no public preauthorization dismissal API. Invalidate the
        // attempt now and decline any later authorization from this sheet.
        phase = .abandoned
        reply(.failure(.cancelled, "Apple Pay was cancelled."))
        return .ok()
      case let .waitingForServer(id) where id == attemptId:
        close(payment, paid: false)
        return .ok()
      default:
        break
      }
    }
    return .failure(.invalidInput, "Expected the pending Apple Pay attempt.")
  }

  private func close(_ payment: TPDApplePay, paid: Bool) {
    phase = .closing
    armTimeout(for: payment, seconds: 10)
    payment.showPaymentResult(paid)
  }

  private func armTimeout(for payment: TPDApplePay, seconds: TimeInterval) {
    timeout?.cancel()
    let work = DispatchWorkItem { [weak self, weak payment] in
      guard let self = self, let payment = payment, self.sheet === payment else { return }
      if case .waitingForServer = self.phase {
        self.close(payment, paid: false)
      } else {
        self.end(payment, .failure(.timedOut, "Apple Pay timed out."))
      }
    }
    timeout = work
    schedule(seconds, work)
  }

  private func end(_ payment: TPDApplePay?, _ failure: TapPayResult) {
    guard let payment = payment, sheet === payment else { return }
    let previous = phase
    timeout?.cancel()
    timeout = nil
    phase = nil
    sheet = nil
    // TPDirect declares its delegate as strong.
    payment.delegate = nil
    if case let .waitingForPrime(_, reply) = previous { reply(failure) }
  }
}

extension ApplePayHandler: TPDApplePayDelegate {
  func tpdApplePay(_ applePay: TPDApplePay!, didReceivePrime prime: String!,
                   withExpiryMillis expiryMillis: Int, with cardInfo: TPDCardInfo!,
                   withMerchantReferenceInfo merchantReferenceInfo: [AnyHashable: Any]!) {
    DispatchQueue.main.async {
      guard let payment = applePay, self.sheet === payment else { return }
      if case .abandoned = self.phase { return self.close(payment, paid: false) }
      guard case let .waitingForPrime(id, reply) = self.phase else { return }
      guard let token = prime?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
        self.close(payment, paid: false)
        reply(.failure(.providerFailure, "Apple Pay returned an empty prime."))
        return
      }
      // This completes only the token request. The app reports the backend result separately.
      self.phase = .waitingForServer(id)
      self.armTimeout(for: payment, seconds: 90)
      reply(.ok(prime: token, attemptId: id, cardLastFour: cardInfo?.lastFour))
    }
  }

  func tpdApplePay(_ applePay: TPDApplePay!, didFailurePayment result: TPDTransactionResult!) {
    DispatchQueue.main.async {
      self.end(applePay, .failure(.providerFailure, "Apple Pay failed.", status: result?.status))
    }
  }

  func tpdApplePayDidCancelPayment(_ applePay: TPDApplePay!) {
    DispatchQueue.main.async { self.end(applePay, .failure(.cancelled, "Apple Pay was cancelled.")) }
  }

  func tpdApplePayDidFinishPayment(_ applePay: TPDApplePay!) {
    DispatchQueue.main.async { self.end(applePay, .failure(.cancelled, "Apple Pay closed before returning a prime.")) }
  }

  func tpdApplePay(_ applePay: TPDApplePay!, didSuccessPayment result: TPDTransactionResult!) {
    DispatchQueue.main.async { self.end(applePay, .failure(.providerFailure, "Apple Pay completed without a prime.")) }
  }
}
