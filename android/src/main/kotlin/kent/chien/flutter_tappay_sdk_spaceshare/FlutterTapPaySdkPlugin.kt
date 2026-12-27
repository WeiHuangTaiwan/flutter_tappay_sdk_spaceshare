package kent.chien.flutter_tappay_sdk_spaceshare

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result

private val processRequests = NativeRequests()

// Keep comparison local to this engine. Avoid a generated toString containing the key.
private class Configuration(val id: Int, val key: String, val sandbox: Boolean)

class FlutterTapPaySdkPlugin internal constructor(
  private val requests: NativeRequests,
  private val cards: TapPayCards
) : FlutterPlugin, MethodCallHandler, ActivityAware {
  constructor() : this(processRequests, TapPayCards())

  private lateinit var channel: MethodChannel
  private val session = Any()
  private var configuration: Configuration? = null
  internal val forms = TapPayFormViews(requests)
  private val googlePayHandler = GooglePayHandler(requests, session)
  private var activityPluginBinding: ActivityPluginBinding? = null

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    cards.context = binding.applicationContext
    channel = MethodChannel(binding.binaryMessenger, "flutter_tappay_sdk_spaceshare")
    channel.setMethodCallHandler(this)
    forms.notify = { method, payload -> channel.invokeMethod(method, payload) }
    binding.platformViewRegistry.registerViewFactory(TapPayFormViews.TYPE, forms)
  }

  override fun onAttachedToActivity(binding: ActivityPluginBinding) {
    activityPluginBinding = binding
    googlePayHandler.attach(binding.activity)
    binding.addActivityResultListener(googlePayHandler)
  }

  override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

  override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
    onAttachedToActivity(binding)

  override fun onDetachedFromActivity() {
    activityPluginBinding?.removeActivityResultListener(googlePayHandler)
    activityPluginBinding = null
    forms.clearHosts()
    googlePayHandler.detach()
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    configuration = null
    if (requests.configuredSession === session) requests.configuredSession = null
    onDetachedFromActivity()
    forms.notify = null
    channel.setMethodCallHandler(null)
  }

  override fun onMethodCall(call: MethodCall, result: Result) {
    val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
    when (call.method) {
      "isValidCard" -> return result.success(!forms.attached && CardInput.validated(args) != null)
      "initPayment" -> return initialize(args, result::success)
      "detachNativeForm" -> return forms.handle(call.method, args, result::success)
      "attachNativeForm", "getPrimeByForm", "getPrimeByCardInfo", "initGooglePay", "requestGooglePay" -> {
        if (requests.configuredSession !== session) {
          return result.success(failure("invalidConfiguration", "Prepare the payment method before requesting a prime."))
        }
      }
      else -> return result.notImplemented()
    }

    when (call.method) {
      "attachNativeForm" -> forms.handle(call.method, args, result::success)
      "getPrimeByForm" -> forms.handle(call.method, args, primeReply(result))
      "getPrimeByCardInfo" -> {
        if (forms.attached) return result.success(failure("invalidInput", "Use the attached card form."))
        tokenize(args, primeReply(result))
      }
      "initGooglePay" -> googlePayHandler.initialize(
        merchantName = args["merchantName"] as? String,
        cardTypes = args["cardTypes"] as? List<*>,
        authMethods = args["authMethods"] as? List<*>,
        reply = result::success
      )
      "requestGooglePay" -> googlePayHandler.requestPayment(
        price = (args["price"] as? Number)?.toDouble(),
        currencyCode = args["currencyCode"] as? String,
        reply = primeReply(result)
      )
    }
  }

  // Fetch optional TapPay metadata only for a successful, still-current request.
  private fun primeReply(result: Result): NativeReply = { response ->
    val deviceId = try {
      if (response["success"] == true) cards.deviceId()?.trim() else null
    } catch (_: Exception) {
      null
    }
    result.success(if (deviceId.isNullOrEmpty()) response else response + ("deviceId" to deviceId))
  }

  private fun initialize(args: Map<*, *>, reply: NativeReply) {
    if (requests.pending != null || forms.ownedByAnotherEngine) {
      return reply(failure("busy", "Cannot reconfigure TapPay during a payment operation."))
    }
    val appId = args["appId"] as? Int
    val appKey = args["appKey"] as? String
    val sandbox = args["isSandbox"] as? Boolean
    // Preparing another method for the same checkout must preserve a ready wallet.
    val current = configuration
    if (requests.configuredSession === session && current != null &&
      current.id == appId && current.key == appKey && current.sandbox == sandbox) {
      return reply(mapOf("success" to true))
    }
    // A failed attempt must never authorize using an old merchant or environment.
    requests.configuredSession = null
    configuration = null
    forms.detach()
    googlePayHandler.reset()
    if (appId == null || appId <= 0 || appKey.isNullOrBlank() || sandbox == null) {
      return reply(failure("invalidConfiguration", "Provide a positive appId, nonblank appKey and explicit isSandbox."))
    }
    try {
      cards.setup(appId, appKey, sandbox)
    } catch (_: Exception) {
      return reply(failure("providerFailure", "TapPay initialization failed."))
    }
    configuration = Configuration(appId, appKey, sandbox)
    requests.configuredSession = session
    reply(mapOf("success" to true))
  }

  private fun tokenize(args: Map<*, *>, reply: NativeReply) {
    val request = requests.begin(session, reply) ?: return
    // Reject legacy per-request overrides rather than silently using a different environment.
    if (args.containsKey("isSandbox")) {
      return request.finish(failure("invalidConfiguration", "Choose the environment during setup only."))
    }
    val input = CardInput.validated(args)
      ?: return request.finish(failure("invalidInput", "Invalid or expired card details."))
    try {
      cards.tokenize(input) { result -> requests.dispatch { request.finish(result) } }
    } catch (_: Exception) {
      request.finish(failure("providerFailure", "Could not get a card prime."))
    }
  }
}
