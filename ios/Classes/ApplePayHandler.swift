import Foundation
import PassKit
import TPDirect

/// One sheet at a time. All state transitions and Flutter replies run on the main queue.
final class ApplePayHandler: NSObject {
  private struct Configuration {
    let id: String
    let name: String
    let networks: [PKPaymentNetwork]
    let needsAddress: Bool
    let needsName: Bool
    let needsPhone: Bool
    let needsEmail: Bool
  }

  private enum Phase {
    case waitingForPrime((ApplePayPaymentResult) -> Void)
    case waitingForServer
    case closing
  }

  typealias CreateSheet = (TPDMerchant, TPDConsumer, TPDCart, TPDApplePayDelegate) -> TPDApplePay?
  private let canMakePayments: ([PKPaymentNetwork]) -> Bool
  private let createSheet: CreateSheet

  init(canMakePayments: @escaping ([PKPaymentNetwork]) -> Bool = { TPDApplePay.canMakePayments(usingNetworks: $0) },
       createSheet: @escaping CreateSheet = { TPDApplePay.setupWthMerchant($0, with: $1, with: $2, withDelegate: $3) }) {
    self.canMakePayments = canMakePayments
    self.createSheet = createSheet
  }

  private var configuration: Configuration?
  private var sheet: TPDApplePay?
  private var phase: Phase?
  private var timeout: DispatchWorkItem?
  private static let networks: [String: PKPaymentNetwork] = [
    "visa": .visa, "masterCard": .masterCard, "amex": .amex, "jcb": .JCB
  ]

  func configure(_ args: [String: Any]) -> TapPaySdkCommonResult {
    guard sheet == nil else {
      return TapPaySdkCommonResult(success: false, message: "An Apple Pay request is in progress.")
    }
    configuration = nil
    guard let id = (args["merchantId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
          !id.isEmpty,
          let name = (args["merchantName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
          !name.isEmpty else {
      return TapPaySdkCommonResult(success: false, message: "Apple Pay merchant ID and name are required.")
    }
    let cardTypes = args["cardTypes"] as? [String] ?? ["visa", "masterCard", "amex", "jcb"]
    let networks = cardTypes.compactMap { Self.networks[$0] }
    guard !networks.isEmpty, canMakePayments(networks) else {
      return TapPaySdkCommonResult(success: false, message: "Apple Pay is unavailable for these networks.")
    }
    configuration = Configuration(
      id: id, name: name, networks: networks,
      needsAddress: args["isBillingAddressRequired"] as? Bool == true,
      needsName: args["isConsumerNameRequired"] as? Bool == true,
      needsPhone: args["isPhoneNumberRequired"] as? Bool == true,
      needsEmail: args["isEmailRequired"] as? Bool == true
    )
    return TapPaySdkCommonResult(success: true, message: nil)
  }

  func request(_ args: [String: Any], reply: @escaping (ApplePayPaymentResult) -> Void) {
    guard sheet == nil else { return reply(.failure("An Apple Pay request is in progress.")) }
    guard let config = configuration, canMakePayments(config.networks) else {
      return reply(.failure("Initialize Apple Pay with a supported card before requesting payment."))
    }
    guard let country = args["countryCode"] as? String, country.count == 2,
          let currency = args["currencyCode"] as? String, currency.count == 3,
          (country + currency).allSatisfy({ $0.isASCII && $0.isLetter }),
          let items = args["cartItems"] as? [[String: Any]], let cart = Self.makeCart(items) else {
      return reply(.failure("Invalid Apple Pay cart, country or currency."))
    }

    let merchant = TPDMerchant()
    merchant.applePayMerchantIdentifier = config.id
    merchant.merchantName = config.name
    merchant.merchantCapability = .capability3DS
    merchant.supportedNetworks = config.networks
    merchant.countryCode = country.uppercased()
    merchant.currencyCode = currency.uppercased()
    // Never carry a prior customer's billing or shipping contact into a retry.
    let consumer = TPDConsumer()
    consumer.requiredBillingAddressFields = config.needsAddress ? .postalAddress : []
    consumer.requiredShippingAddressFields = []
    if config.needsName { consumer.requiredShippingAddressFields.insert(.name) }
    if config.needsPhone { consumer.requiredShippingAddressFields.insert(.phone) }
    if config.needsEmail { consumer.requiredShippingAddressFields.insert(.email) }
    guard let payment = createSheet(merchant, consumer, cart, self) else {
      return reply(.failure("Could not create the Apple Pay sheet."))
    }
    sheet = payment
    phase = .waitingForPrime(reply)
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
      guard let item = CartItem.fromDictionary(raw),
            !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            item.price.isFinite,
            var amount = Decimal(string: String(item.price), locale: Locale(identifier: "en_US_POSIX")) else {
        return nil
      }
      var sum = Decimal.zero
      guard NSDecimalAdd(&sum, &total, &amount, .plain) == .noError else { return nil }
      total = sum
      cart.add(TPDPaymentItem(itemName: item.name, withAmount: NSDecimalNumber(decimal: amount), withIsVisible: true))
    }
    return total > 0 ? cart : nil
  }

  func report(_ paid: Bool?) -> TapPaySdkCommonResult {
    guard let paid = paid, let payment = sheet, case .waitingForServer = phase else {
      return TapPaySdkCommonResult(success: false, message: "Expected a payment result for a pending Apple Pay prime.")
    }
    close(payment, paid: paid)
    return TapPaySdkCommonResult(success: true, message: nil)
  }

  private func close(_ payment: TPDApplePay, paid: Bool) {
    phase = .closing
    armTimeout(for: payment, seconds: 10)
    payment.showPaymentResult(paid)
  }

  private func armTimeout(for payment: TPDApplePay, seconds: Int) {
    timeout?.cancel()
    let work = DispatchWorkItem { [weak self, weak payment] in
      guard let self = self, let payment = payment, self.sheet === payment else { return }
      if case .waitingForServer = self.phase {
        self.close(payment, paid: false)
      } else {
        self.end(payment, message: "Apple Pay timed out.")
      }
    }
    timeout = work
    DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: work)
  }

  private func end(_ payment: TPDApplePay?, message: String, status: Int? = nil) {
    guard let payment = payment, sheet === payment else { return }
    let previous = phase
    timeout?.cancel()
    timeout = nil
    phase = nil
    sheet = nil
    // TPDirect declares its delegate as strong.
    payment.delegate = nil
    if case let .waitingForPrime(reply) = previous {
      reply(.failure(message, status: status))
    }
  }
}

extension ApplePayHandler: TPDApplePayDelegate {
  func tpdApplePay(_ applePay: TPDApplePay!, didReceivePrime prime: String!,
                   withExpiryMillis expiryMillis: Int, with cardInfo: TPDCardInfo!,
                   withMerchantReferenceInfo merchantReferenceInfo: [AnyHashable: Any]!) {
    DispatchQueue.main.async {
      guard let payment = applePay, self.sheet === payment,
            case let .waitingForPrime(reply) = self.phase else { return }
      guard let token = prime?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
        self.close(payment, paid: false)
        reply(.failure("Apple Pay returned an empty prime."))
        return
      }
      // This completes only the token request. The app reports the backend result separately.
      self.phase = .waitingForServer
      self.armTimeout(for: payment, seconds: 90)
      reply(ApplePayPaymentResult(success: true, status: nil, message: nil, prime: token))
    }
  }

  func tpdApplePay(_ applePay: TPDApplePay!, didFailurePayment result: TPDTransactionResult!) {
    DispatchQueue.main.async {
      self.end(applePay, message: "Apple Pay failed.", status: result?.status)
    }
  }

  func tpdApplePayDidCancelPayment(_ applePay: TPDApplePay!) {
    DispatchQueue.main.async { self.end(applePay, message: "Apple Pay was cancelled.") }
  }

  func tpdApplePayDidFinishPayment(_ applePay: TPDApplePay!) {
    DispatchQueue.main.async { self.end(applePay, message: "Apple Pay closed before returning a prime.") }
  }

  func tpdApplePay(_ applePay: TPDApplePay!, didSuccessPayment result: TPDTransactionResult!) {
    DispatchQueue.main.async { self.end(applePay, message: "Apple Pay completed without a prime.") }
  }
}

private extension ApplePayPaymentResult {
  static func failure(_ message: String, status: Int? = nil) -> Self {
    ApplePayPaymentResult(success: false, status: status, message: message, prime: nil)
  }
}
