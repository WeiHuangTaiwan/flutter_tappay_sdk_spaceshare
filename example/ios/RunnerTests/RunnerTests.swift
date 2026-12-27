import Flutter
import TPDirect
import XCTest
@testable import flutter_tappay_sdk_spaceshare

private final class TestSheet: TPDApplePay {
  var reports: [Bool] = []
  override func startPayment() {}
  override func showPaymentResult(_ result: Bool) { reports.append(result) }
}

final class RunnerTests: XCTestCase {
  private let setup: [String: Any] = ["appId": 123, "appKey": "offline", "isSandbox": true]
  private let merchant = ["merchantId": "test", "merchantName": "Test"]
  private var card: [String: Any] {
    let year = Calendar(identifier: .gregorian).component(.year, from: Date()) + 2
    return ["cardNumber": "4242424242424242", "mm": "12", "yy": String(year % 100), "cvv": "123"]
  }

  private func cart(_ id: String) -> [String: Any] {
    ["countryCode": "TW", "currencyCode": "TWD", "attemptId": id,
     "cartItems": [["name": "Test", "price": 10.0]]]
  }

  private func handler(_ sheets: TestSheet...,
                       schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void = { _, _ in }) -> ApplePayHandler {
    var pending = sheets
    let handler = ApplePayHandler(canMakePayments: { !$0.isEmpty }, schedule: schedule) { _, consumer, _, delegate in
      XCTAssertTrue(consumer.requiredBillingAddressFields.isEmpty)
      XCTAssertTrue(consumer.requiredShippingAddressFields.isEmpty)
      guard !pending.isEmpty else { return nil }
      let sheet = pending.removeFirst()
      sheet.delegate = delegate
      return sheet
    }
    XCTAssertTrue(handler.configure(merchant).success)
    return handler
  }

  private func drainCallbacks() {
    let drained = expectation(description: "Native callbacks")
    DispatchQueue.main.async { drained.fulfill() }
    wait(for: [drained], timeout: 1)
  }

  private func prime(_ handler: ApplePayHandler, _ sheet: TestSheet, _ token: String) {
    handler.tpdApplePay(sheet, didReceivePrime: token, withExpiryMillis: 0,
                        with: nil, withMerchantReferenceInfo: nil)
    drainCallbacks()
  }

  private func finish(_ handler: ApplePayHandler, _ sheet: TestSheet) {
    handler.tpdApplePayDidFinishPayment(sheet)
    drainCallbacks()
  }

  private func call(_ plugin: FlutterTapPaySdkPlugin, _ method: String, _ args: [String: Any]) -> [String: Any] {
    var response: [String: Any]?
    plugin.handle(FlutterMethodCall(methodName: method, arguments: args)) { reply in
      XCTAssertNil(response)
      response = reply as? [String: Any]
    }
    XCTAssertNotNil(response, "\(method) should reply synchronously")
    return response ?? [:]
  }

  func testChannelRejectsRequestsWithoutConfiguration() {
    let plugin = FlutterTapPaySdkPlugin()
    for method in ["initApplePay", "requestApplePay", "getPrimeByCardInfo"] {
      XCTAssertEqual(call(plugin, method, [:])["code"] as? String, "invalidConfiguration")
    }
    for method in ["applePayResult", "cancelApplePay"] {
      XCTAssertEqual(call(plugin, method, [:])["code"] as? String, "invalidInput")
    }
  }

  func testInitializationRejectsMalformedIDsKeysAndEnvironments() {
    let plugin = FlutterTapPaySdkPlugin(configureSDK: { _, _, _ in XCTFail("Unexpected setup") })
    let invalid: [[String: Any]] = [
      ["appId": -1], ["appId": 0], ["appId": Int(Int32.max) + 1], ["appId": true], ["appId": 1.0],
      ["appKey": "  \n"], ["isSandbox": "true"], ["isSandbox": NSNumber(value: 1)]
    ]
    for change in invalid {
      let args = setup.merging(change) { _, new in new }
      XCTAssertEqual(call(plugin, "initPayment", args)["code"] as? String, "invalidConfiguration")
    }
    var missing = setup
    missing["isSandbox"] = nil
    XCTAssertEqual(call(plugin, "initPayment", missing)["code"] as? String, "invalidConfiguration")
  }

  func testSetupIsIdempotentAndResetsWalletOnChangeAndFailure() {
    let sheet = TestSheet()
    let apple = handler(sheet)
    var environments = [TPDServerType]()
    let plugin = FlutterTapPaySdkPlugin(applePay: apple, getDeviceId: { nil }, configureSDK: { _, _, server in environments.append(server) })
    XCTAssertEqual(call(plugin, "initPayment", setup)["success"] as? Bool, true)
    XCTAssertEqual(call(plugin, "initApplePay", merchant)["success"] as? Bool, true)
    XCTAssertEqual(call(plugin, "initPayment", setup)["success"] as? Bool, true)
    XCTAssertEqual(environments, [.sandBox])
    var production = setup
    production["isSandbox"] = false
    var replies = [[String: Any]]()
    plugin.handle(FlutterMethodCall(methodName: "requestApplePay", arguments: cart("a"))) {
      if let row = $0 as? [String: Any] { replies.append(row) }
    }
    XCTAssertTrue(apple.busy)
    XCTAssertEqual(call(plugin, "initPayment", production)["code"] as? String, "busy")
    XCTAssertEqual(call(plugin, "initPayment", [:])["code"] as? String, "busy")
    XCTAssertEqual(call(plugin, "getPrimeByCardInfo", card)["code"] as? String, "busy")
    prime(apple, sheet, "token")
    XCTAssertEqual(replies.first?["attemptId"] as? String, "a")
    XCTAssertEqual(call(plugin, "applePayResult", ["result": 1, "attemptId": "a"])["code"] as? String, "invalidInput")
    XCTAssertEqual(call(plugin, "applePayResult", ["result": true])["code"] as? String, "invalidInput")
    XCTAssertTrue(sheet.reports.isEmpty)
    XCTAssertEqual(call(plugin, "applePayResult", ["result": true, "attemptId": "a"])["success"] as? Bool, true)
    XCTAssertEqual(sheet.reports, [true])
    finish(apple, sheet)

    XCTAssertEqual(call(plugin, "initPayment", production)["success"] as? Bool, true)
    XCTAssertEqual(environments, [.sandBox, .production])
    XCTAssertEqual(call(plugin, "requestApplePay", cart("b"))["code"] as? String, "invalidConfiguration")
    XCTAssertEqual(call(plugin, "initApplePay", merchant)["success"] as? Bool, true)
    XCTAssertEqual(call(plugin, "initPayment", [:])["success"] as? Bool, false)
    XCTAssertEqual(call(plugin, "getPrimeByCardInfo", card)["code"] as? String, "invalidConfiguration")
    XCTAssertEqual(call(plugin, "initPayment", setup)["success"] as? Bool, true)
    XCTAssertEqual(call(plugin, "requestApplePay", cart("c"))["code"] as? String, "invalidConfiguration")
  }

  func testApplePayNeverRequestsContactInformation() {
    let sheet = TestSheet()
    let apple = handler(sheet)
    // Ignore contact options supplied by a legacy host. The sheet factory
    // asserts that neither billing nor shipping fields are requested.
    var args: [String: Any] = merchant
    args["isBillingAddressRequired"] = true
    args["isConsumerNameRequired"] = true
    args["isPhoneNumberRequired"] = true
    args["isEmailRequired"] = true
    XCTAssertTrue(apple.configure(args).success)
    apple.request(cart("a")) { XCTAssertEqual($0.code, .cancelled) }
    XCTAssertTrue(apple.busy)
    finish(apple, sheet)
  }

  func testInvalidItemsAreNeverSilentlyDropped() {
    let item: [String: Any] = ["name": "Test", "price": 10.0]
    XCTAssertNil(ApplePayHandler.makeCart([item, [:]]))
    XCTAssertNil(ApplePayHandler.makeCart([item, ["name": "Bad", "price": Double.nan]]))
    XCTAssertNil(ApplePayHandler.makeCart([item, ["name": "Bad", "price": true]]))
    XCTAssertNil(ApplePayHandler.makeCart([item, ["name": "Credit", "price": -10.0]]))
    XCTAssertNotNil(ApplePayHandler.makeCart([item, ["name": "Credit", "price": -2.0]]))
  }

  func testPrimeAndServerResultAreEachDeliveredOnce() {
    let sheet = TestSheet()
    let apple = handler(sheet)
    var replies: [TapPayResult] = []
    apple.request(cart(" ")) { XCTAssertEqual($0.code, .invalidInput) }
    apple.request(cart("a")) { replies.append($0) }
    XCTAssertFalse(apple.report(true, attemptId: "a").success)
    apple.request(cart("b")) { XCTAssertEqual($0.code, .busy) }
    prime(apple, sheet, "offline")
    prime(apple, sheet, "duplicate")
    XCTAssertEqual(replies.count, 1)
    XCTAssertEqual(replies.first?.prime, "offline")
    XCTAssertEqual(replies.first?.attemptId, "a")
    XCTAssertTrue(sheet.reports.isEmpty)
    XCTAssertTrue(apple.report(false, attemptId: "a").success)
    XCTAssertFalse(apple.report(true, attemptId: "a").success)
    XCTAssertEqual(sheet.reports, [false])
    finish(apple, sheet)
    XCTAssertNil(sheet.delegate)
    XCTAssertEqual(replies.count, 1)
    apple.request(cart("a")) { XCTAssertEqual($0.code, .invalidInput) }
  }

  // Regression from 648022d. A late backend success for A must never authorize B.
  func testLateServerDecisionMustNotCompleteNextAttempt() {
    let first = TestSheet(), second = TestSheet()
    let apple = handler(first, second)
    var delayedFirstServerResponse: (() -> Bool)?
    apple.request(cart("a")) { result in
      XCTAssertEqual(result.prime, "first")
      delayedFirstServerResponse = { apple.report(true, attemptId: result.attemptId).success }
    }
    prime(apple, first, "first")
    finish(apple, first)
    apple.request(cart("b")) { XCTAssertEqual($0.prime, "second") }
    prime(apple, second, "second")
    XCTAssertEqual(delayedFirstServerResponse?(), false)
    XCTAssertFalse(apple.cancel(attemptId: "a").success)
    XCTAssertTrue(second.reports.isEmpty)
    XCTAssertTrue(apple.report(false, attemptId: "b").success)
    XCTAssertEqual(second.reports, [false])
    finish(apple, second)
  }

  func testStaleCallbacksCannotFinishTheCurrentRequest() {
    let current = TestSheet(), old = TestSheet()
    let apple = handler(current)
    var replies: [TapPayResult] = []
    apple.request(cart("a")) { replies.append($0) }
    finish(apple, old)
    prime(apple, old, "stale")
    XCTAssertTrue(replies.isEmpty)
    prime(apple, current, "valid")
    XCTAssertEqual(replies.map { $0.prime }, ["valid"])
    XCTAssertTrue(apple.report(true, attemptId: "a").success)
    XCTAssertEqual(current.reports, [true])
    finish(apple, current)
  }

  func testEmptyPrimeFailsWithoutWaitingForBackend() {
    let sheet = TestSheet()
    let apple = handler(sheet)
    var replies: [TapPayResult] = []
    apple.request(cart("a")) { replies.append($0) }
    prime(apple, sheet, "  ")
    finish(apple, sheet)
    XCTAssertEqual(replies.map { $0.code }, [.providerFailure])
    XCTAssertEqual(sheet.reports, [false])
    XCTAssertFalse(apple.report(true, attemptId: "a").success)
  }

  func testCancellationAndFailureCompletePendingRequestOnlyOnce() {
    let first = TestSheet(), second = TestSheet()
    let apple = handler(first, second)
    var replies: [TapPayResult] = []
    apple.request(cart("a")) { replies.append($0) }
    apple.tpdApplePayDidCancelPayment(first)
    finish(apple, first)
    XCTAssertEqual(replies.map { $0.code }, [.cancelled])
    apple.request(cart("b")) { replies.append($0) }
    apple.tpdApplePay(second, didFailurePayment: nil)
    finish(apple, second)
    XCTAssertEqual(replies.map { $0.code }, [.cancelled, .providerFailure])
  }

  func testDisposeInvalidatesPendingSheetBeforeOrAfterPrime() {
    let first = TestSheet(), second = TestSheet()
    let apple = handler(first, second)
    let plugin = FlutterTapPaySdkPlugin(applePay: apple, getDeviceId: { nil }, configureSDK: { _, _, _ in })
    XCTAssertEqual(call(plugin, "initPayment", setup)["success"] as? Bool, true)
    XCTAssertEqual(call(plugin, "initApplePay", merchant)["success"] as? Bool, true)
    var replies = [[String: Any]]()
    plugin.handle(FlutterMethodCall(methodName: "requestApplePay", arguments: cart("a"))) {
      if let row = $0 as? [String: Any] { replies.append(row) }
    }
    XCTAssertEqual(call(plugin, "cancelApplePay", ["attemptId": "b"])["success"] as? Bool, false)
    XCTAssertTrue(replies.isEmpty)
    XCTAssertEqual(call(plugin, "cancelApplePay", ["attemptId": "a"])["success"] as? Bool, true)
    XCTAssertEqual(replies.first?["code"] as? String, "cancelled")
    XCTAssertFalse(apple.cancel(attemptId: "a").success)
    prime(apple, first, "too late")
    XCTAssertEqual(first.reports, [false])
    XCTAssertEqual(replies.count, 1)
    finish(apple, first)
    apple.request(cart("b")) { XCTAssertTrue($0.success) }
    prime(apple, second, "valid")
    XCTAssertTrue(apple.cancel(attemptId: "b").success)
    XCTAssertFalse(apple.report(true, attemptId: "b").success)
    XCTAssertEqual(second.reports, [false])
    finish(apple, second)
  }

  func testAppleTimeoutInvalidatesPrimeAndServerDecisions() {
    let first = TestSheet(), second = TestSheet()
    var timeout: DispatchWorkItem?
    let apple = handler(first, second, schedule: { _, work in timeout = work })
    var replies: [TapPayResult] = []
    apple.request(cart("a")) { replies.append($0) }
    timeout?.perform()
    prime(apple, first, "too late")
    XCTAssertEqual(replies.map { $0.code }, [.timedOut])
    XCTAssertFalse(apple.busy)
    apple.request(cart("b")) { replies.append($0) }
    prime(apple, second, "valid")
    timeout?.perform()
    XCTAssertEqual(second.reports, [false])
    XCTAssertFalse(apple.report(true, attemptId: "b").success)
    timeout?.perform()
    XCTAssertFalse(apple.busy)
    XCTAssertNil(second.delegate)
    XCTAssertEqual(replies.count, 2)
  }

  func testCalendarExpiryIncludesCurrentMonthAndCrossesYearBoundary() throws {
    let calendar = Calendar(identifier: .gregorian)
    let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23)))
    let january = try XCTUnwrap(calendar.date(byAdding: .hour, value: 1, to: now))
    XCTAssertFalse(FlutterTapPaySdkPlugin.validExpiry(month: "11", year: "26", now: now))
    XCTAssertTrue(FlutterTapPaySdkPlugin.validExpiry(month: "12", year: "26", now: now))
    XCTAssertTrue(FlutterTapPaySdkPlugin.validExpiry(month: "01", year: "27", now: now))
    XCTAssertFalse(FlutterTapPaySdkPlugin.validExpiry(month: "12", year: "26", now: january))
    for (mm, yy) in [("00", "27"), ("13", "27"), ("1", "27"), ("01", "+9"), ("01", "2027")] {
      XCTAssertFalse(FlutterTapPaySdkPlugin.validExpiry(month: mm, year: yy, now: now))
    }
  }

  func testExpiredCardsAndObsoleteEnvironmentOverridesNeverReachTokenization() {
    let plugin = FlutterTapPaySdkPlugin(configureSDK: { _, _, _ in }, tokenize: { _, _, _, _, _ in
      XCTFail("Unexpected token request")
    })
    XCTAssertEqual(call(plugin, "initPayment", setup)["success"] as? Bool, true)
    var input = card
    input["yy"] = "20"
    plugin.handle(FlutterMethodCall(methodName: "isValidCard", arguments: input)) {
      XCTAssertEqual($0 as? Bool, false)
    }
    XCTAssertEqual(call(plugin, "getPrimeByCardInfo", input)["code"] as? String, "invalidInput")
    input = card
    input["isSandbox"] = false
    XCTAssertEqual(call(plugin, "getPrimeByCardInfo", input)["code"] as? String, "invalidConfiguration")
  }

  func testCardCallbacksAreBoundToOneRequestAndOneEngine() throws {
    var callbacks = [(String?, String?, Int?) -> Void]()
    var timeout: DispatchWorkItem?
    let plugin = FlutterTapPaySdkPlugin(scheduleCardTimeout: { timeout = $0 },
                                       getDeviceId: { "device" }, configureSDK: { _, _, _ in },
                                       tokenize: { _, _, _, _, reply in callbacks.append(reply) })
    let other = FlutterTapPaySdkPlugin(configureSDK: { _, _, _ in })
    var replies = [[String: Any]]()
    func request() {
      plugin.handle(FlutterMethodCall(methodName: "getPrimeByCardInfo", arguments: card)) {
        if let row = $0 as? [String: Any] { replies.append(row) }
      }
    }
    XCTAssertEqual(call(plugin, "initPayment", setup)["success"] as? Bool, true)
    request()
    let old = try XCTUnwrap(callbacks.first)
    XCTAssertEqual(call(plugin, "initPayment", [:])["code"] as? String, "busy")
    XCTAssertEqual(call(other, "initPayment", setup)["code"] as? String, "busy")
    XCTAssertEqual(call(plugin, "getPrimeByCardInfo", card)["code"] as? String, "busy")
    timeout?.perform()
    XCTAssertEqual(replies.first?["code"] as? String, "timedOut")
    request()
    old("stale", "9999", nil)
    drainCallbacks()
    XCTAssertEqual(replies.count, 1)
    let current = try XCTUnwrap(callbacks.last)
    current("fresh", "0012", nil)
    current(nil, nil, 1)
    drainCallbacks()
    XCTAssertEqual(replies.count, 2)
    XCTAssertEqual(replies.last?["prime"] as? String, "fresh")
    XCTAssertEqual(replies.last?["cardLastFour"] as? String, "0012")
    XCTAssertEqual(replies.last?["deviceId"] as? String, "device")
    XCTAssertEqual(call(other, "initPayment", setup)["success"] as? Bool, true)
    XCTAssertEqual(call(plugin, "getPrimeByCardInfo", card)["code"] as? String, "invalidConfiguration")
    XCTAssertEqual(call(plugin, "initPayment", [:])["code"] as? String, "invalidConfiguration")
    XCTAssertEqual(call(other, "getPrimeByCardInfo", card)["code"] as? String, "invalidConfiguration")
  }

  func testOptionalMetadataUsesOnlyValidProviderValues() {
    for digits in ["12345", "1", "A123", "００１２"] {
      let data = TapPayResult.ok(prime: "test", cardLastFour: digits).toDictionary(deviceId: "  ")
      XCTAssertNil(data["cardLastFour"] as? String)
      XCTAssertNil(data["deviceId"] as? String)
    }
    let sheet = TestSheet()
    let apple = handler(sheet)
    let info = TPDCardInfo()
    info.lastFour = "0002"
    var response: TapPayResult?
    apple.request(cart("a")) { response = $0 }
    apple.tpdApplePay(sheet, didReceivePrime: "token", withExpiryMillis: 0,
                      with: info, withMerchantReferenceInfo: nil)
    drainCallbacks()
    XCTAssertEqual(response?.cardLastFour, "0002")
    finish(apple, sheet)
  }

  func testDirectCardRejectsNilAndEmptyPrimesAndRetainsNumericStatus() {
    var token: String?
    var status: Int?
    let plugin = FlutterTapPaySdkPlugin(configureSDK: { _, _, _ in }, tokenize: { _, _, _, _, reply in
      reply(token, nil, status)
    })
    XCTAssertEqual(call(plugin, "initPayment", setup)["success"] as? Bool, true)
    var replies = [[String: Any]]()
    for (prime, code) in [(nil, nil), ("  ", nil), (nil, 123)] as [(String?, Int?)] {
      token = prime
      status = code
      plugin.handle(FlutterMethodCall(methodName: "getPrimeByCardInfo", arguments: card)) {
        if let row = $0 as? [String: Any] { replies.append(row) }
      }
      drainCallbacks()
      XCTAssertEqual(replies.last?["code"] as? String, "providerFailure")
      XCTAssertEqual(replies.last?["status"] as? Int, code)
      XCTAssertNil(replies.last?["prime"] as? String)
    }
    XCTAssertEqual(replies.count, 3)
  }
}

extension RunnerTests {
  private func formView(_ plugin: FlutterTapPaySdkPlugin, _ viewId: Int64 = 3) throws -> TapPayFormView {
    let frame = CGRect(x: 0, y: 0, width: 340, height: 96)
    let view = plugin.formViews.create(withFrame: frame, viewIdentifier: viewId, arguments: nil)
    return try XCTUnwrap(view as? TapPayFormView)
  }

  private func formStatus(_ number: Int, _ expiry: Int, _ ccv: Int) -> TPDStatus {
    let status = TPDStatus()
    status.cardNumberStatus = FormStatus(rawValue: number)!
    status.expirationDateStatus = FormStatus(rawValue: expiry)!
    status.ccvStatus = FormStatus(rawValue: ccv)!
    return status
  }

  private var firstForm: [String: Any] { ["viewId": 3, "bindingId": "first"] }
  private var nextForm: [String: Any] { ["viewId": 3, "bindingId": "next"] }

  func testFormNeedsExplicitSetupAndAttachment() throws {
    let plugin = FlutterTapPaySdkPlugin(configureSDK: { _, _, _ in })
    let host = try formView(plugin)
    XCTAssertTrue(host.view().subviews.isEmpty)
    XCTAssertEqual(call(plugin, "attachNativeForm", firstForm)["code"] as? String, "invalidConfiguration")
    XCTAssertEqual(call(plugin, "initPayment", setup)["success"] as? Bool, true)
    XCTAssertTrue(host.view().subviews.isEmpty)
    let invalid: [[String: Any]] = [
      ["bindingId": "first"], ["viewId": 3], ["viewId": -1, "bindingId": "first"],
      ["viewId": true, "bindingId": "first"], ["viewId": 3.0, "bindingId": "first"],
      ["viewId": 3, "bindingId": " "], ["viewId": 3, "bindingId": "first", "extra": "unexpected"]
    ]
    for args in invalid {
      XCTAssertEqual(call(plugin, "attachNativeForm", args)["code"] as? String, "invalidInput")
    }
    XCTAssertEqual(call(plugin, "attachNativeForm", ["viewId": 1, "bindingId": "missing"])["code"] as? String, "unavailable")
    XCTAssertTrue(host.view().subviews.isEmpty)
    XCTAssertEqual(call(plugin, "attachNativeForm", firstForm)["success"] as? Bool, true)
    let original = try XCTUnwrap(host.form)
    XCTAssertFalse(host.view().subviews.isEmpty)
    XCTAssertFalse(host.canGetPrime)
    XCTAssertEqual(call(plugin, "attachNativeForm", nextForm)["code"] as? String, "busy")
    XCTAssertEqual(call(plugin, "getPrimeByForm", firstForm)["code"] as? String, "invalidInput")
    XCTAssertEqual(call(plugin, "getPrimeByCardInfo", card)["code"] as? String, "invalidInput")
    XCTAssertEqual(call(plugin, "initPayment", setup)["success"] as? Bool, true)
    XCTAssertTrue(host.form === original)
    XCTAssertEqual(call(plugin, "detachNativeForm", nextForm)["success"] as? Bool, true)
    XCTAssertTrue(host.form === original)
    for _ in 0..<2 {
      XCTAssertEqual(call(plugin, "detachNativeForm", firstForm)["success"] as? Bool, true)
    }
    XCTAssertNil(host.form)
    XCTAssertTrue(host.view().subviews.isEmpty)
  }

  func testFormStatusContainsOnlyValidationAndIgnoresReplacedFields() throws {
    var events: [(String, [String: Any])] = []
    let plugin = FlutterTapPaySdkPlugin(formViews: .init(currentExpiry: { _ in true }),
                                       notify: { events.append(($0, $1)) }, configureSDK: { _, _, _ in })
    let host = try formView(plugin)
    _ = call(plugin, "initPayment", setup)
    _ = call(plugin, "attachNativeForm", firstForm)
    let field = try XCTUnwrap(host.form)
    XCTAssertEqual(events.first?.0, "nativeFormStatus")
    XCTAssertEqual(events.first?.1["number"] as? Int, 1)
    host.receive(formStatus(0, 2, 3), from: field)
    let event = try XCTUnwrap(events.last?.1)
    XCTAssertEqual(Set(event.keys), ["viewId", "bindingId", "number", "expiry", "ccv", "canGetPrime"])
    XCTAssertEqual(event["viewId"] as? Int64, 3)
    XCTAssertEqual(event["bindingId"] as? String, "first")
    XCTAssertEqual(event["number"] as? Int, 0)
    XCTAssertEqual(event["expiry"] as? Int, 2)
    XCTAssertEqual(event["ccv"] as? Int, 3)
    XCTAssertEqual(event["canGetPrime"] as? Bool, false)
    host.receive(formStatus(0, 0, 0), from: field)
    XCTAssertTrue(host.canGetPrime)
    _ = call(plugin, "detachNativeForm", firstForm)
    XCTAssertEqual(events.last?.0, "nativeFormDisposed")
    XCTAssertFalse(host.canGetPrime)
    _ = call(plugin, "attachNativeForm", nextForm)
    let count = events.count
    host.receive(formStatus(0, 0, 0), from: field)
    XCTAssertEqual(events.count, count)
    XCTAssertFalse(host.canGetPrime)
    XCTAssertEqual(call(plugin, "getPrimeByForm", firstForm)["code"] as? String, "invalidInput")
    _ = call(plugin, "initPayment", [:])
    XCTAssertNil(host.form)
    XCTAssertEqual(events.last?.0, "nativeFormDisposed")
    XCTAssertEqual(events.last?.1["bindingId"] as? String, "next")
  }

  func testFormRequestsIsolateTimeoutDetachAndDuplicateCallbacks() throws {
    var callbacks = [FlutterTapPaySdkPlugin.Completion]()
    var timeout: DispatchWorkItem?
    let plugin = FlutterTapPaySdkPlugin(formViews: .init(currentExpiry: { _ in true }),
                                       tokenizeForm: { _, reply in callbacks.append(reply) },
                                       scheduleCardTimeout: { timeout = $0 }, getDeviceId: { "device" },
                                       configureSDK: { _, _, _ in })
    let host = try formView(plugin)
    _ = call(plugin, "initPayment", setup)
    _ = call(plugin, "attachNativeForm", firstForm)
    host.receive(formStatus(0, 0, 0), from: try XCTUnwrap(host.form))
    var replies = [[String: Any]]()
    func request(_ args: [String: Any]) {
      plugin.handle(FlutterMethodCall(methodName: "getPrimeByForm", arguments: args)) {
        if let row = $0 as? [String: Any] { replies.append(row) }
      }
    }
    request(firstForm)
    let first = try XCTUnwrap(callbacks.first)
    XCTAssertEqual(call(plugin, "getPrimeByForm", firstForm)["code"] as? String, "busy")
    XCTAssertEqual(call(plugin, "getPrimeByCardInfo", card)["code"] as? String, "busy")
    XCTAssertEqual(call(plugin, "initPayment", setup)["code"] as? String, "busy")
    timeout?.perform()
    XCTAssertEqual(replies.last?["code"] as? String, "timedOut")
    request(firstForm)
    let second = try XCTUnwrap(callbacks.last)
    first("stale", nil, nil)
    drainCallbacks()
    XCTAssertEqual(replies.count, 1)
    _ = call(plugin, "detachNativeForm", nextForm)
    XCTAssertEqual(replies.count, 1)
    _ = call(plugin, "detachNativeForm", firstForm)
    XCTAssertEqual(replies.last?["code"] as? String, "cancelled")
    _ = call(plugin, "attachNativeForm", nextForm)
    host.receive(formStatus(0, 0, 0), from: try XCTUnwrap(host.form))
    request(nextForm)
    second("detached", nil, nil)
    let current = try XCTUnwrap(callbacks.last)
    current("fresh", "0002", nil)
    current(nil, nil, 123)
    drainCallbacks()
    XCTAssertEqual(replies.count, 3)
    XCTAssertEqual(replies.last?["prime"] as? String, "fresh")
    XCTAssertEqual(replies.last?["cardLastFour"] as? String, "0002")
    XCTAssertEqual(replies.last?["deviceId"] as? String, "device")
    request(nextForm)
    callbacks.last?("  ", nil, 101)
    drainCallbacks()
    XCTAssertEqual(replies.last?["code"] as? String, "providerFailure")
    XCTAssertEqual(replies.last?["status"] as? Int, 101)
  }

  func testFormExpiryNormalizesProviderComponentsAndRejectsMalformedDates() throws {
    let calendar = Calendar(identifier: .gregorian)
    let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31)))
    XCTAssertTrue(TapPayFormView.validExpiry(month: "12", year: "26", now: now))
    XCTAssertTrue(TapPayFormView.validExpiry(month: "1", year: "2027", now: now))
    let invalid: [(String?, String?)] = [
      ("11", "26"), ("11", "2026"), ("00", "27"), ("13", "27"), ("1x", "27"),
      ("12", "1927"), ("12", "203"), ("12", "２７"), ("12", nil), (nil, "27")
    ]
    for (mm, yy) in invalid {
      XCTAssertFalse(TapPayFormView.validExpiry(month: mm, year: yy, now: now))
    }
  }

  func testExpiryIsCheckedWhenEditingAndAgainAtSubmission() throws {
    var valid = false
    var event: [String: Any]?
    let plugin = FlutterTapPaySdkPlugin(formViews: .init(currentExpiry: { _ in valid }),
      notify: { _, args in event = args }, tokenizeForm: { _, _ in XCTFail("Unexpected token request") },
      configureSDK: { _, _, _ in })
    let host = try formView(plugin)
    _ = call(plugin, "initPayment", setup)
    _ = call(plugin, "attachNativeForm", firstForm)
    let field = try XCTUnwrap(host.form)
    host.receive(formStatus(0, 0, 0), from: field)
    XCTAssertFalse(host.canGetPrime)
    XCTAssertEqual(event?["expiry"] as? Int, 2)
    valid = true
    host.receive(formStatus(0, 0, 0), from: field)
    XCTAssertTrue(host.canGetPrime)
    valid = false
    XCTAssertEqual(call(plugin, "getPrimeByForm", firstForm)["code"] as? String, "invalidInput")
    XCTAssertFalse(host.canGetPrime)
    XCTAssertEqual(event?["expiry"] as? Int, 2)
    XCTAssertEqual(event?["canGetPrime"] as? Bool, false)
  }

  func testFormHostReleaseCancelsPendingRequestAndAllowsReuse() throws {
    var disposed: [[String: Any]] = []
    var callback: FlutterTapPaySdkPlugin.Completion?
    let plugin = FlutterTapPaySdkPlugin(formViews: .init(currentExpiry: { _ in true }), notify: { method, args in
      if method == "nativeFormDisposed" { disposed.append(args) }
    }, tokenizeForm: { _, reply in callback = reply }, configureSDK: { _, _, _ in })
    var replies = [[String: Any]]()
    _ = call(plugin, "initPayment", setup)
    try autoreleasepool {
      let host = try formView(plugin)
      _ = call(plugin, "attachNativeForm", firstForm)
      host.receive(formStatus(0, 0, 0), from: try XCTUnwrap(host.form))
      plugin.handle(FlutterMethodCall(methodName: "getPrimeByForm", arguments: firstForm)) {
        if let row = $0 as? [String: Any] { replies.append(row) }
      }
      withExtendedLifetime(host) { XCTAssertNotNil(callback) }
    }
    drainCallbacks()
    XCTAssertEqual(disposed.count, 1)
    XCTAssertEqual(disposed.first?["bindingId"] as? String, "first")
    XCTAssertEqual(replies.first?["code"] as? String, "cancelled")
    let replacement = try formView(plugin)
    XCTAssertEqual(call(plugin, "attachNativeForm", nextForm)["success"] as? Bool, true)
    callback?("late", nil, nil)
    drainCallbacks()
    XCTAssertEqual(replies.count, 1)
    XCTAssertFalse(replacement.canGetPrime)
  }
}
