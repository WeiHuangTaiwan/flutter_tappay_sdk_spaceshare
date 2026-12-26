// ios/Classes/FlutterTapPaySdkPlugin.swift
import Flutter
import UIKit
import TPDirect

public class FlutterTapPaySdkPlugin: NSObject, FlutterPlugin {
  private let applePay = ApplePayHandler()
  private var didInitializeTapPay = false

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "flutter_tappay_sdk_spaceshare", binaryMessenger: registrar.messenger())
    let instance = FlutterTapPaySdkPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]

    switch call.method {
    case "sdkVersion":
      result(TPDSetup.version())

    case "initPayment":
      let appId = args?["appId"] as? Int
      let appKey = args?["appKey"] as? String
      let isSandbox = args?["isSandbox"] as? Bool ?? false

      initTapPay(appId: appId, appKey: appKey, isSandbox: isSandbox) { res in
        result(res)
      }

    case "isValidCard":
      let cardNumber = args?["cardNumber"] as? String
      let mm = args?["mm"] as? String
      let yy = args?["yy"] as? String
      let cvv = args?["cvv"] as? String
      let ok = validateCard(cardNumber: cardNumber, expiryMonth: mm, expiryYear: yy, cvv: cvv)
      result(ok)

    case "getPrimeByCardInfo":
      let cardNumber = args?["cardNumber"] as? String
      let mm = args?["mm"] as? String
      let yy = args?["yy"] as? String
      let cvv = args?["cvv"] as? String
      let cardholder = args?["cardholder"] as? [String:Any]

      createTokenByCardInfo(cardNumber: cardNumber, expiryMonth: mm, expiryYear: yy, cvv: cvv, cardholder: cardholder) { res in
        result(res)
      }

    case "getCardholderInfoPrime":
      let response: [String: Any?] = [
        "success": false,
        "status": nil,
        "message": "getCardholderInfoPrime is not implemented on iOS without card info. Use getCardPrime with cardholder parameter.",
        "prime": nil,
        "cardholder": nil
      ]
      result(response)

    case "initGooglePay":
      // Not implemented on iOS (Google Pay is Android-only)
      let res: [String: Any?] = [
        "success": false,
        "message": "Google Pay is only available on Android."
      ]
      result(res)

    case "requestGooglePay":
      let res: [String: Any?] = [
        "success": false,
        "message": "Google Pay is only available on Android."
      ]
      result(res)

    case "initApplePay":
      result(applePay.configure(args ?? [:]).toDictionary())

    case "requestApplePay":
      guard didInitializeTapPay else {
        result(ApplePayPaymentResult(success: false, status: nil, message: "Call initTapPay first.", prime: nil).toDictionary())
        return
      }
      applePay.request(args ?? [:]) { response in
        result(response.toDictionary())
      }

    case "applePayResult":
      result(applePay.report(args?["result"] as? Bool).toDictionary())

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Init TapPay
  private func initTapPay(appId: Int?, appKey: String?, isSandbox: Bool, onResult: @escaping ([String:Any?]) -> Void) {
    guard let appId = appId, appId > 0, let nativeId = Int32(exactly: appId),
          let appKey = appKey, !appKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      didInitializeTapPay = false
      onResult(["success": false, "message": "A positive 32-bit appId and a nonblank appKey are required."])
      return
    }

    let serverType: TPDServerType = isSandbox ? .sandBox : .production
    TPDSetup.setWithAppId(nativeId, withAppKey: appKey, with: serverType)
    didInitializeTapPay = true

    onResult(["success": true, "message": nil])
  }

  // MARK: - Validate Card
  private func validateCard(cardNumber: String?, expiryMonth: String?, expiryYear: String?, cvv: String?) -> Bool {
    guard let cardNumber = cardNumber, let mm = expiryMonth, let yy = expiryYear, let cvv = cvv else {
      return false
    }
    let validation = TPDCard.validate(withCardNumber: cardNumber, withDueMonth: mm, withDueYear: yy, withCCV: cvv)
    return (validation?.isCardNumberValid ?? false) && (validation?.isExpiryDateValid ?? false) && (validation?.isCCVValid ?? false)
  }

  // MARK: - Create Token by Card Info (getPrimeByCardInfo)
  private func createTokenByCardInfo(cardNumber: String?, expiryMonth: String?, expiryYear: String?, cvv: String?, cardholder: [String:Any]?, onResult: @escaping ([String:Any?]) -> Void) {
    guard let cardNumber = cardNumber, let expiryMonth = expiryMonth, let expiryYear = expiryYear, let cvv = cvv else {
      let res = CreateCardTokenByCardInfoResult(success: false, status: nil, message: "Missing required parameters for \"getPrimeByCardInfo\" method.", prime: nil)
      onResult(res.toDictionary())
      return
    }

    // TapPay requires createToken for setWithCardNumber. Calling getPrime here returns 88011.
    TPDCard.setWithCardNumber(cardNumber, withDueMonth: expiryMonth, withDueYear: expiryYear, withCCV: cvv)
      .onSuccessCallback({ (prime: String?, cardInfo: TPDCardInfo?, someString: String?, extraInfo: [AnyHashable: Any]?) in
        var result = CreateCardTokenByCardInfoResult(success: true, status: nil, message: nil, prime: prime).toDictionary()
        if let ch = cardholder {
          // echo provided cardholder back to Dart so server can use it
          result["cardholder"] = ch
        }
        onResult(result)
      })
      .onFailureCallback({ (status: Int, message: String) in
        let res = CreateCardTokenByCardInfoResult(success: false, status: status, message: message, prime: nil)
        onResult(res.toDictionary())
      })
      .createToken(withGeoLocation: "UNKNOWN")
  }
}
