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
  private let cart: [String: Any] = [
    "countryCode": "TW", "currencyCode": "TWD",
    "cartItems": [["name": "Test", "price": 10.0]]
  ]

  private func handler(_ sheet: TestSheet) -> ApplePayHandler {
    let handler = ApplePayHandler(canMakePayments: { !$0.isEmpty }) { _, _, _, delegate in
      sheet.delegate = delegate
      return sheet
    }
    XCTAssertTrue(handler.configure(["merchantId": "test", "merchantName": "Test"]).success)
    return handler
  }

  func testChannelRejectsRequestsWithoutConfiguration() {
    let plugin = FlutterTapPaySdkPlugin()
    for method in ["initApplePay", "requestApplePay", "applePayResult"] {
      let reply = expectation(description: method)
      plugin.handle(FlutterMethodCall(methodName: method, arguments: [:])) { value in
        XCTAssertEqual((value as? [String: Any])?["success"] as? Bool, false)
        reply.fulfill()
      }
      wait(for: [reply], timeout: 1)
    }
  }

  func testInitializationRejectsOutOfRangeIDsAndBlankKeys() {
    let plugin = FlutterTapPaySdkPlugin()
    for (id, key) in [(-1, "test"), (0, "test"), (Int(Int32.max) + 1, "test"), (1, "  \n")] {
      let args: [String: Any] = ["appId": id, "appKey": key, "isSandbox": true]
      let reply = expectation(description: "Reject invalid TapPay configuration")
      plugin.handle(FlutterMethodCall(methodName: "initPayment", arguments: args)) { value in
        XCTAssertEqual((value as? [String: Any])?["success"] as? Bool, false)
        reply.fulfill()
      }
      wait(for: [reply], timeout: 1)
    }
  }

  func testInvalidItemsAreNeverSilentlyDropped() {
    let item: [String: Any] = ["name": "Test", "price": 10.0]
    XCTAssertNil(ApplePayHandler.makeCart([item, [:]]))
    XCTAssertNil(ApplePayHandler.makeCart([item, ["name": "Bad", "price": Double.nan]]))
    XCTAssertNil(ApplePayHandler.makeCart([item, ["name": "Credit", "price": -10.0]]))
    XCTAssertNotNil(ApplePayHandler.makeCart([item, ["name": "Credit", "price": -2.0]]))
  }

  func testPrimeAndServerResultAreEachDeliveredOnce() {
    let sheet = TestSheet()
    let handler = handler(sheet)
    var replies: [ApplePayPaymentResult] = []
    handler.request(cart) { replies.append($0) }
    XCTAssertFalse(handler.report(true).success)
    handler.request(cart) { XCTAssertFalse($0.success) }
    for _ in 0..<2 {
      handler.tpdApplePay(sheet, didReceivePrime: "offline", withExpiryMillis: 0,
                          with: nil, withMerchantReferenceInfo: nil)
    }
    drainCallbacks()
    XCTAssertEqual(replies.count, 1)
    XCTAssertEqual(replies.first?.success, true)
    XCTAssertTrue(sheet.reports.isEmpty)
    XCTAssertTrue(handler.report(false).success)
    XCTAssertFalse(handler.report(true).success)
    XCTAssertEqual(sheet.reports, [false])
    handler.tpdApplePayDidFinishPayment(sheet)
    drainCallbacks()
    XCTAssertNil(sheet.delegate)
    XCTAssertEqual(replies.count, 1)
  }

  func testStaleCallbacksCannotFinishTheCurrentRequest() {
    let current = TestSheet()
    let old = TestSheet()
    let handler = handler(current)
    var replies: [ApplePayPaymentResult] = []
    handler.request(cart) { replies.append($0) }
    handler.tpdApplePayDidFinishPayment(old)
    handler.tpdApplePay(old, didReceivePrime: "stale", withExpiryMillis: 0,
                        with: nil, withMerchantReferenceInfo: nil)
    drainCallbacks()
    XCTAssertTrue(replies.isEmpty)
    handler.tpdApplePay(current, didReceivePrime: "valid", withExpiryMillis: 0,
                        with: nil, withMerchantReferenceInfo: nil)
    drainCallbacks()
    XCTAssertEqual(replies.map { $0.prime }, ["valid"])
    XCTAssertTrue(handler.report(true).success)
    XCTAssertEqual(current.reports, [true])
    handler.tpdApplePayDidFinishPayment(current)
    drainCallbacks()
  }

  func testEmptyPrimeFailsWithoutWaitingForBackend() {
    let sheet = TestSheet()
    let handler = handler(sheet)
    var replies: [ApplePayPaymentResult] = []
    handler.request(cart) { replies.append($0) }
    handler.tpdApplePay(sheet, didReceivePrime: "  ", withExpiryMillis: 0,
                        with: nil, withMerchantReferenceInfo: nil)
    handler.tpdApplePayDidFinishPayment(sheet)
    drainCallbacks()
    XCTAssertEqual(replies.map { $0.success }, [false])
    XCTAssertEqual(sheet.reports, [false])
    XCTAssertFalse(handler.report(true).success)
  }

  func testCancellationAndFailureCompletePendingRequestOnlyOnce() {
    let sheet = TestSheet()
    let handler = handler(sheet)
    var replies: [ApplePayPaymentResult] = []
    handler.request(cart) { replies.append($0) }
    handler.tpdApplePayDidCancelPayment(sheet)
    handler.tpdApplePayDidFinishPayment(sheet)
    drainCallbacks()
    XCTAssertEqual(replies.count, 1)
    XCTAssertTrue(replies.first?.message.contains("cancel") == true)
    handler.request(cart) { replies.append($0) }
    handler.tpdApplePay(sheet, didFailurePayment: nil)
    handler.tpdApplePayDidFinishPayment(sheet)
    drainCallbacks()
    XCTAssertEqual(replies.map { $0.success }, [false, false])
    XCTAssertFalse(handler.report(true).success)
  }

  private func drainCallbacks() {
    let drained = expectation(description: "Apple Pay callbacks")
    DispatchQueue.main.async { drained.fulfill() }
    wait(for: [drained], timeout: 1)
  }
}
