import Flutter
import Foundation
import TPDirect

public final class FlutterTapPaySdkPlugin: NSObject, FlutterPlugin {
  private struct Configuration: Equatable {
    let appId: Int32
    let appKey: String
    let isSandbox: Bool
  }

  private struct CardRequest {
    let id: UUID
    let binding: TapPayFormID?
    let timeout: DispatchWorkItem
    let reply: (TapPayResult) -> Void
  }

  typealias ConfigureSDK = (Int32, String, TPDServerType) -> Void
  typealias Completion = (String?, String?, Int?) -> Void
  typealias Tokenize = (String, String, String, String, @escaping Completion) -> Void
  typealias TokenizeForm = (TPDForm, @escaping Completion) -> Void

  // TPDSetup is process-wide. A second Flutter engine must initialize explicitly
  // and must not replace the first engine's configuration mid-request.
  private static weak var owner: FlutterTapPaySdkPlugin?
  private var configuration: Configuration?
  private let applePay: ApplePayHandler
  private let configureSDK: ConfigureSDK
  private let tokenize: Tokenize
  let formViews: TapPayFormView.Factory
  private var binding: TapPayFormID?
  private let notify: (String, [String: Any]) -> Void
  private let tokenizeForm: TokenizeForm
  private let getDeviceId: () -> String?
  private let scheduleCardTimeout: (DispatchWorkItem) -> Void
  private var pendingCard: CardRequest?
  private var busy: Bool { pendingCard != nil || applePay.busy }

  init(applePay: ApplePayHandler = ApplePayHandler(),
       formViews: TapPayFormView.Factory = TapPayFormView.Factory(),
       notify: @escaping (String, [String: Any]) -> Void = { _, _ in },
       tokenizeForm: @escaping TokenizeForm = FlutterTapPaySdkPlugin.getFormPrime,
       scheduleCardTimeout: @escaping (DispatchWorkItem) -> Void = {
         DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: $0)
       },
       getDeviceId: @escaping () -> String? = { TPDSetup.shareInstance().getDeviceId() },
       configureSDK: @escaping ConfigureSDK = { TPDSetup.setWithAppId($0, withAppKey: $1, with: $2) },
       tokenize: @escaping Tokenize = FlutterTapPaySdkPlugin.createToken) {
    self.applePay = applePay
    self.formViews = formViews
    self.notify = notify
    self.tokenizeForm = tokenizeForm
    self.scheduleCardTimeout = scheduleCardTimeout
    self.configureSDK = configureSDK
    self.tokenize = tokenize
    self.getDeviceId = getDeviceId
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "flutter_tappay_sdk_spaceshare", binaryMessenger: registrar.messenger())
    let plugin = FlutterTapPaySdkPlugin(notify: { channel.invokeMethod($0, arguments: $1) })
    registrar.register(plugin.formViews, withId: "flutter_tappay_sdk_spaceshare/tpd_form")
    registrar.addMethodCallDelegate(plugin, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let deviceId = getDeviceId
    func reply(_ value: TapPayResult) {
      result(value.toDictionary(deviceId: value.prime == nil ? nil : deviceId()))
    }

    switch call.method {
    case "initPayment":
      reply(initialize(args))
    case "isValidCard":
      result(binding == nil && Self.validatedCard(args) != nil)
    case "attachNativeForm", "detachNativeForm", "getPrimeByForm":
      guard let id = TapPayFormID(args) else {
        return reply(.failure(.invalidInput, "Invalid form identity."))
      }
      if call.method == "detachNativeForm" {
        if binding == id { detachForm() }
        return reply(.ok())
      }
      guard configuration != nil else {
        return reply(.failure(.invalidConfiguration, "Prepare the controller first."))
      }
      guard !busy else { return reply(.failure(.busy, "A payment request is in progress.")) }
      if call.method == "attachNativeForm" {
        reply(attachForm(id))
      } else {
        guard binding == id, let form = formViews.host(for: id)?.readyForm() else {
          return reply(.failure(.invalidInput, "The form is not ready for tokenization."))
        }
        let callback = beginCard(binding: id, reply: reply)
        tokenizeForm(form, callback)
      }
    case "initApplePay", "requestApplePay", "getPrimeByCardInfo":
      guard configuration != nil else {
        return reply(.failure(.invalidConfiguration, "Prepare the controller first."))
      }
      guard !busy else {
        return reply(.failure(.busy, "A payment request is in progress."))
      }
      if call.method == "initApplePay" {
        reply(applePay.configure(args))
      } else if call.method == "requestApplePay" {
        applePay.request(args, reply: reply)
      } else {
        requestCard(args, reply: reply)
      }
    case "applePayResult":
      reply(applePay.report(channelBool(args["result"]), attemptId: args["attemptId"] as? String))
    case "cancelApplePay":
      reply(applePay.cancel(attemptId: args["attemptId"] as? String))
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func initialize(_ args: [String: Any]) -> TapPayResult {
    guard Self.owner?.busy != true else {
      return .failure(.busy, "A payment request is in progress.")
    }
    guard let number = args["appId"] as? NSNumber, channelBool(number) == nil,
          !CFNumberIsFloatType(number), let appId = number as? Int,
          appId > 0, let nativeId = Int32(exactly: appId),
          let appKey = args["appKey"] as? String, !appKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          let sandbox = channelBool(args["isSandbox"]) else {
      Self.owner?.reset()
      return .failure(.invalidConfiguration, "Provide a positive 32-bit appId, an appKey and an explicit environment.")
    }
    let next = Configuration(appId: nativeId, appKey: appKey, isSandbox: sandbox)
    if configuration == next { return .ok() }

    Self.owner?.reset()
    configureSDK(nativeId, appKey, sandbox ? .sandBox : .production)
    configuration = next
    Self.owner = self
    return .ok()
  }

  private func reset() {
    configuration = nil
    applePay.reset()
    detachForm()
    if Self.owner === self { Self.owner = nil }
  }

  private func attachForm(_ id: TapPayFormID) -> TapPayResult {
    if let active = binding {
      return active == id ? .ok() : .failure(.busy, "Detach the current form first.")
    }
    guard let host = formViews.host(for: id) else {
      return .failure(.unavailable, "The native form host is unavailable.")
    }
    binding = id
    guard host.mount(id: id, notify: notify, onDisposed: { [weak self] in
      if self?.binding == id { self?.detachForm() }
    }) else {
      binding = nil
      return .failure(.providerFailure, "Unable to create the native form.")
    }
    return .ok()
  }

  private func detachForm() {
    guard let id = binding else { return }
    binding = nil
    formViews.host(for: id)?.dispose()
    notify("nativeFormDisposed", id.arguments)
    if let pending = pendingCard, pending.binding == id {
      finishCard(pending.id, .failure(.cancelled, "The native form was detached."))
    }
  }

  // The SDK's flags alone are insufficient to enforce a calendar expiry.
  // The current month remains valid until its last day, in the local time zone.
  static func validExpiry(month: String, year: String, now: Date = Date()) -> Bool {
    guard month.utf8.count == 2, year.utf8.count == 2,
          (month + year).utf8.allSatisfy({ (48...57).contains($0) }),
          let mm = Int(month), (1...12).contains(mm), let yy = Int(year) else { return false }
    let calendar = Calendar(identifier: .gregorian)
    let currentYear = calendar.component(.year, from: now)
    return (2000 + yy, mm) >= (currentYear, calendar.component(.month, from: now))
  }

  private static func validatedCard(_ args: [String: Any]) -> (String, String, String, String)? {
    guard let number = args["cardNumber"] as? String, (12...19).contains(number.utf8.count),
          let month = args["mm"] as? String, let year = args["yy"] as? String,
          let cvv = args["cvv"] as? String, (3...4).contains(cvv.utf8.count),
          number.utf8.allSatisfy({ (48...57).contains($0) }),
          cvv.utf8.allSatisfy({ (48...57).contains($0) }),
          validExpiry(month: month, year: year),
          let validation = TPDCard.validate(withCardNumber: number, withDueMonth: month, withDueYear: year, withCCV: cvv),
          validation.isCardNumberValid, validation.isExpiryDateValid, validation.isCCVValid else { return nil }
    return (number, month, year, cvv)
  }

  private func requestCard(_ args: [String: Any], reply: @escaping (TapPayResult) -> Void) {
    guard args["isSandbox"] == nil else {
      return reply(.failure(.invalidConfiguration, "Set the environment only during initialization."))
    }
    guard binding == nil, let (number, month, year, cvv) = Self.validatedCard(args) else {
      return reply(.failure(.invalidInput, "Invalid or expired card."))
    }
    tokenize(number, month, year, cvv, beginCard(binding: nil, reply: reply))
  }

  private func beginCard(binding: TapPayFormID?, reply: @escaping (TapPayResult) -> Void) -> Completion {
    let id = UUID()
    let timeout = DispatchWorkItem { [weak self] in
      self?.finishCard(id, .failure(.timedOut, "Card tokenization timed out."))
    }
    pendingCard = CardRequest(id: id, binding: binding, timeout: timeout, reply: reply)
    scheduleCardTimeout(timeout)
    return { [weak self] prime, lastFour, status in
      DispatchQueue.main.async { [weak self] in
        guard let token = prime?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
          self?.finishCard(id, .failure(.providerFailure, "Card tokenization failed.", status: status))
          return
        }
        self?.finishCard(id, .ok(prime: token, cardLastFour: lastFour))
      }
    }
  }

  private func finishCard(_ id: UUID, _ response: TapPayResult) {
    guard let pending = pendingCard, pending.id == id else { return }
    pendingCard = nil
    pending.timeout.cancel()
    pending.reply(response)
  }

  private static func getFormPrime(_ form: TPDForm, completion: @escaping Completion) {
    // A fresh provider card and a fresh request ID isolate every attempt.
    TPDCard.setup(form)
      .onSuccessCallback { prime, info, _, _ in completion(prime, info?.lastFour, nil) }
      .onFailureCallback { status, _ in completion(nil, nil, status) }
      .getPrime()
  }

  private static func createToken(number: String, month: String, year: String, cvv: String,
                                  completion: @escaping (String?, String?, Int?) -> Void) {
    // The direct-card API requires createToken. getPrime here returns 88011.
    TPDCard.setWithCardNumber(number, withDueMonth: month, withDueYear: year, withCCV: cvv)
      .onSuccessCallback { prime, info, _, _ in completion(prime, info?.lastFour, nil) }
      .onFailureCallback { status, _ in completion(nil, nil, status) }
      .createToken(withGeoLocation: "UNKNOWN")
  }
}
