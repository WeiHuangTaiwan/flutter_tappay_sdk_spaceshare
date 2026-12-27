import Flutter
import TPDirect
import UIKit

/// Flutter owns the platform view. Creating it must not mount provider UI.
/// Each checkout has a fresh binding even when Flutter reuses the view ID.
struct TapPayFormID: Equatable {
  let viewId: Int64
  let bindingId: String

  init?(_ args: [String: Any]) {
    guard args.count == 2, let number = args["viewId"] as? NSNumber, channelBool(number) == nil,
          !CFNumberIsFloatType(number), let viewId = number as? Int64, (0...Int64(Int32.max)).contains(viewId),
          let bindingId = args["bindingId"] as? String,
          !bindingId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    self.viewId = viewId
    self.bindingId = bindingId
  }

  var arguments: [String: Any] { ["viewId": viewId, "bindingId": bindingId] }
}

final class TapPayFormView: NSObject, FlutterPlatformView {
  final class Factory: NSObject, FlutterPlatformViewFactory {
    private let hosts = NSMapTable<NSNumber, TapPayFormView>.strongToWeakObjects()
    private let currentExpiry: (TPDForm) -> Bool

    init(currentExpiry: @escaping (TPDForm) -> Bool = {
      TapPayFormView.validExpiry(month: $0.getDueMonth(), year: $0.getDueYear())
    }) {
      self.currentExpiry = currentExpiry
    }

    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
      let key = NSNumber(value: viewId)
      hosts.object(forKey: key)?.dispose()
      let host = TapPayFormView(frame: frame, currentExpiry: currentExpiry)
      hosts.setObject(host, forKey: key)
      return host
    }

    func host(for id: TapPayFormID) -> TapPayFormView? {
      hosts.object(forKey: NSNumber(value: id.viewId))
    }
  }

  private let container: UIView
  private let currentExpiry: (TPDForm) -> Bool
  private var onDisposed: (() -> Void)?
  private var onStatus: ((Int, Int, Int, Bool) -> Void)?
  private(set) var form: TPDForm?
  private(set) var canGetPrime = false

  private init(frame: CGRect, currentExpiry: @escaping (TPDForm) -> Bool) {
    container = UIView(frame: frame)
    self.currentExpiry = currentExpiry
  }

  // TPDirect can report OK for a previous month. Only read the two expiry
  // components locally, and never include them in a channel message.
  static func validExpiry(month: String?, year: String?, now: Date = Date()) -> Bool {
    guard let month = month, let year = year else { return false }
    let mm = month.utf8.count == 1 ? "0" + month : month
    let yy = year.utf8.count == 4 && year.hasPrefix("20") ? String(year.dropFirst(2)) : year
    return FlutterTapPaySdkPlugin.validExpiry(month: mm, year: yy, now: now)
  }

  func view() -> UIView { container }

  func mount(id: TapPayFormID, notify: @escaping (String, [String: Any]) -> Void,
             onDisposed: @escaping () -> Void) -> Bool {
    // An isolated content view discards all SDK subviews and constraints on detach.
    let content = UIView(frame: container.bounds)
    content.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    guard let field = TPDForm.setup(withContainer: content) else { return false }
    container.addSubview(content)
    self.form = field
    self.onDisposed = onDisposed
    onStatus = { number, expiry, ccv, ready in
      var args = id.arguments
      args["number"] = number
      args["expiry"] = expiry
      args["ccv"] = ccv
      args["canGetPrime"] = ready
      notify("nativeFormStatus", args)
    }
    onStatus?(1, 1, 1, false)
    _ = field.onFormUpdated { [weak self, weak field] status in
      if let field = field { self?.receive(status, from: field) }
    }
    return true
  }

  func receive(_ status: TPDStatus, from field: TPDForm) {
    // Copy the validation codes before leaving the provider callback.
    let number = status.cardNumberStatus.rawValue
    let sdkExpiry = status.expirationDateStatus.rawValue
    let ccv = status.ccvStatus.rawValue
    let sdkReady = status.isCanGetPrime()
    let update = { [weak self, weak field] in
      guard let self = self, let field = field, self.form === field else { return }
      let expiry = sdkExpiry == 0 && !self.currentExpiry(field) ? 2 : sdkExpiry
      let ready = sdkReady && number == 0 && expiry == 0 && ccv == 0
      self.canGetPrime = ready
      self.onStatus?(number, expiry, ccv, ready)
    }
    if Thread.isMainThread { update() } else { DispatchQueue.main.async(execute: update) }
  }

  func readyForm() -> TPDForm? {
    guard let field = form, canGetPrime else { return nil }
    // A checkout may stay open across a month boundary.
    guard currentExpiry(field) else {
      canGetPrime = false
      onStatus?(0, 2, 0, false)
      return nil
    }
    return field
  }

  func dispose() {
    let notify = onDisposed
    onDisposed = nil
    onStatus = nil
    form = nil
    canGetPrime = false
    container.endEditing(true)
    container.subviews.forEach { $0.removeFromSuperview() }
    notify?()
  }

  deinit {
    // The engine releases its FlutterPlatformView on platform-view disposal.
    // Do not retain the host via a plugin registry or SDK callback.
    if let notify = onDisposed {
      if Thread.isMainThread { notify() } else { DispatchQueue.main.async(execute: notify) }
    }
  }
}
