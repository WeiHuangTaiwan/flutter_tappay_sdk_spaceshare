package kent.chien.flutter_tappay_sdk_spaceshare

import android.content.Context
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import kent.chien.flutter_tappay_sdk_spaceshare.models.CreateCardTokenByCardInfoResult
import kent.chien.flutter_tappay_sdk_spaceshare.models.TapPaySdkCommonResult
import tech.cherri.tpdirect.api.TPDCard
import tech.cherri.tpdirect.api.TPDServerType
import tech.cherri.tpdirect.api.TPDSetup

/** FlutterTapPaySdkPlugin */
class FlutterTapPaySdkPlugin : FlutterPlugin, MethodCallHandler, ActivityAware {
  private lateinit var channel: MethodChannel

  private lateinit var context: Context

  private val googlePayHandler = GooglePayHandler()
  private var tapPayReady = false
  private var activityPluginBinding: ActivityPluginBinding? = null

  override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
    channel = MethodChannel(flutterPluginBinding.binaryMessenger, "flutter_tappay_sdk_spaceshare")
    channel.setMethodCallHandler(this)
    context = flutterPluginBinding.applicationContext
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
    googlePayHandler.detach()
  }

  override fun onMethodCall(call: MethodCall, result: Result) {
    if (!tapPayReady && (call.method == "initGooglePay" || call.method == "requestGooglePay")) {
      result.success(TapPaySdkCommonResult(false, "Call initTapPay before Google Pay.").toHashMap())
      return
    }
    when (call.method) {

      // Get TapPay SDK version
      "sdkVersion" -> result.success(TPDSetup.getVersion())

      // Initialize TapPay SDK
      "initPayment" -> {
        val appId = call.argument<Any>("appId") as? Int
        val appKey = call.argument<Any>("appKey") as? String
        val isSandbox = call.argument<Boolean?>("isSandbox")

        initTapPay(appId, appKey, isSandbox) {
          result.success(it)
        }
      }

      // Validate card
      "isValidCard" -> {
        val carNumber = call.argument<String?>("cardNumber")
        val expiryMonth = call.argument<String?>("mm")
        val expiryYear = call.argument<String?>("yy")
        val cvv = call.argument<String?>("cvv")

        result.success(validateCard(carNumber, expiryMonth, expiryYear, cvv))
      }

      // Create token (prime) by card information
      "getPrimeByCardInfo" -> {
        val carNumber: String? = call.argument<String?>("cardNumber")
        val expiryMonth: String? = call.argument<String?>("mm")
        val expiryYear: String? = call.argument<String?>("yy")
        val cvv: String? = call.argument<String?>("cvv")
        // NEW: read optional cardholder map from Dart
        val cardholderMap: HashMap<String, Any?>? = call.argument<HashMap<String, Any?>>("cardholder")

        createTokenByCardInfo(carNumber, expiryMonth, expiryYear, cvv, cardholderMap, onResult = {
          result.success(it)
        })
      }

      // New: get cardholder-info prime (native fallback)
      "getCardholderInfoPrime" -> {
        // At native layer we currently require card info to generate prime.
        // Since Dart's getCardholderInfoPrime() on native path doesn't supply card info,
        // we respond with informative message. If you want native to produce cardholder-prime
        // without card info, implement the SDK-specific flow here.
        val response = HashMap<String, Any?>()
        response["success"] = false
        response["status"] = null
        response["message"] = "getCardholderInfoPrime is not implemented on Android without card info. Use getCardPrime with cardholder parameter."
        response["prime"] = null
        response["cardholder"] = null
        result.success(response)
      }

      "initGooglePay" -> googlePayHandler.initialize(
        merchantName = call.argument("merchantName"),
        cardTypes = call.argument("cardTypes"),
        authMethods = call.argument("authMethods"),
        phoneRequired = call.argument<Boolean>("isPhoneNumberRequired") == true,
        // TapPay 3.9.1 only exposes a shipping address flag. Keep the legacy wire name.
        shippingRequired = call.argument<Boolean>("isBillingAddressRequired") == true,
        emailRequired = call.argument<Boolean>("isEmailRequired") == true,
        reply = result::success
      )

      "requestGooglePay" -> googlePayHandler.requestPayment(
        price = call.argument<Number>("price")?.toDouble(),
        currencyCode = call.argument("currencyCode"),
        reply = result::success
      )

      else -> result.notImplemented()
    }
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    tapPayReady = false
    onDetachedFromActivity()
    channel.setMethodCallHandler(null)
  }

  /**
   * Initialize TapPay SDK
   */
  private fun initTapPay(
    appId: Int?, appKey: String?, isSandbox: Boolean?,
    onResult: (HashMap<String, Any?>) -> (Unit)
  ) {
    // A client created for a previous merchant or environment cannot be reused.
    tapPayReady = false
    googlePayHandler.reset("TapPay setup changed. Initialize Google Pay again.")
    if (appId == null || appId <= 0 || appKey.isNullOrBlank()) {
      onResult(TapPaySdkCommonResult(false, "A positive appId and nonblank appKey are required.").toHashMap())
      return
    }

    val serverType = if (isSandbox == true) TPDServerType.Sandbox else TPDServerType.Production
    try {
      TPDSetup.initInstance(context, appId, appKey, serverType)
      tapPayReady = true
    } catch (_: Exception) {
      onResult(TapPaySdkCommonResult(false, "TapPay initialization failed.").toHashMap())
      return
    }
    onResult(TapPaySdkCommonResult(true, "").toHashMap())
  }

  /**
   * Validate card
   */
  private fun validateCard(
    cardNumber: String?, expiryMonth: String?, expiryYear: String?,
    cvv: String?
  ): Boolean {
    if (cardNumber.isNullOrEmpty() || expiryMonth.isNullOrEmpty() || expiryYear.isNullOrEmpty() ||
      cvv.isNullOrEmpty()
    ) {
      return false
    }

    val result = TPDCard.validate(
      StringBuffer(cardNumber), StringBuffer(expiryMonth),
      StringBuffer(expiryYear), StringBuffer(cvv)
    )
    return result.isCardNumberValid && result.isExpiryDateValid && result.isCCVValid
  }

  /**
   * Create token (prime)
   *
   * Modified to accept optional cardholder HashMap and echo it in the success result.
   * It also attempts to inject cardholder into the TPDCard/SDK via reflection for
   * common method names if the official SDK exposes such APIs.
   */
  private fun createTokenByCardInfo(
    cardNumber: String?, expiryMonth: String?, expiryYear: String?,
    cvv: String?, cardholder: HashMap<String, Any?>?,
    onResult: (HashMap<String, Any?>) -> (Unit)
  ) {
    if (cardNumber.isNullOrEmpty() || expiryMonth.isNullOrEmpty() || expiryYear.isNullOrEmpty() ||
      cvv.isNullOrEmpty()
    ) {
      onResult(
        CreateCardTokenByCardInfoResult(
          false,
          null,
          "Missing required parameters for \"getPrimeByCardInfo\" method.",
          null
        ).toHashMap()
      )
      return
    }

    val tpdCard = TPDCard(
      context, StringBuffer(cardNumber), StringBuffer(expiryMonth),
      StringBuffer(expiryYear), StringBuffer(cvv)
    )

    // === Attempt to inject cardholder into SDK via reflection (if SDK exposes such API) ===
    if (cardholder != null) {
      val phone = cardholder["phone_number"]?.toString()
      val email = cardholder["email"]?.toString()
      val nameEn = cardholder["name_en"]?.toString()
      val countryCode = cardholder["phone_number_country_code"]?.toString()

      // Candidate method names (common patterns). If TapPay SDK provides a formal API,
      // replace this reflection code with direct API calls to the SDK.
      val candidateMethodNames = arrayOf(
        "setCardholderInfo",
        "setCardHolderInfo",
        "setCardholder",
        "setCardHolder",
        "setConsumer",
        "setConsumerInfo"
      )

      var injected = false
      for (name in candidateMethodNames) {
        try {
          val m = tpdCard.javaClass.getMethod(name, String::class.java, String::class.java, String::class.java, String::class.java)
          m.invoke(tpdCard, phone, email, nameEn, countryCode)
          injected = true
          break
        } catch (e: NoSuchMethodException) {
          // not found, try next candidate
        } catch (e: Exception) {
          // ignore other exceptions
        }
      }

      // Try static/class method variants
      if (!injected) {
        for (name in candidateMethodNames) {
          try {
            val clazz = TPDCard::class.java
            val m2 = clazz.getMethod(name, String::class.java, String::class.java, String::class.java, String::class.java)
            m2.invoke(null, phone, email, nameEn, countryCode)
            injected = true
            break
          } catch (e: NoSuchMethodException) {
          } catch (e: Exception) {
          }
        }
      }

      // If injected == true, we've attempted to set cardholder in SDK.
      // If not, we will still echo the cardholder in the result map so the server can perform an update.
    }

    tpdCard.onSuccessCallback { prime, _, _, cardInfo ->
      val resultMap = CreateCardTokenByCardInfoResult(true, null, null, prime).toHashMap()

      // Echo the original cardholder to result so server can use it if SDK couldn't accept it
      if (cardholder != null) {
        resultMap["cardholder"] = cardholder
      } else {
        // If SDK returns cardInfo containing cardholder fields, parse and include them here.
        try {
          // TODO: parse cardInfo if it contains cardholder data
        } catch (e: Exception) {
        }
      }

      onResult(resultMap)
    }.onFailureCallback { status, reportMsg ->
      onResult(CreateCardTokenByCardInfoResult(false, status, reportMsg, null).toHashMap())
    }

    tpdCard.createToken("UNKNOWN")
  }
}
