package kent.chien.flutter_tappay_sdk_spaceshare

import android.app.Activity
import android.content.Intent
import android.os.Handler
import android.os.Looper
import com.google.android.gms.wallet.AutoResolveHelper
import com.google.android.gms.wallet.PaymentData
import com.google.android.gms.wallet.TransactionInfo
import com.google.android.gms.wallet.WalletConstants
import io.flutter.plugin.common.PluginRegistry
import java.math.BigDecimal
import java.util.Locale
import tech.cherri.tpdirect.api.TPDCard
import tech.cherri.tpdirect.api.TPDConsumer
import tech.cherri.tpdirect.api.TPDGooglePay
import tech.cherri.tpdirect.api.TPDMerchant

private val main by lazy { Handler(Looper.getMainLooper()) }
internal typealias WalletReply = (Map<String, Any?>) -> Unit

private fun failure(message: String, status: Int? = null) =
  mapOf("success" to false, "message" to message, "status" to status, "prime" to null)

/** Owns a single wallet operation. Flutter dispatches calls and activity results on the main thread. */
internal class GooglePayHandler(
  private val requests: WalletRequests = WalletRequests()
) : PluginRegistry.ActivityResultListener {
  private var activity: Activity? = null
  private var wallet: TPDGooglePay? = null

  fun attach(activity: Activity) {
    this.activity = activity
  }

  fun detach() {
    activity = null
    reset("Google Pay activity detached. Initialize Google Pay again.")
  }

  fun reset(reason: String) {
    wallet = null
    requests.pending?.finish(failure(reason))
  }

  fun initialize(
    merchantName: String?,
    cardTypes: List<String>?,
    authMethods: List<String>?,
    phoneRequired: Boolean,
    shippingRequired: Boolean,
    emailRequired: Boolean,
    reply: WalletReply
  ) {
    val host = activity ?: return reply(failure("Google Pay requires an attached activity."))
    val request = requests.begin(reply) ?: return
    wallet = null
    val networks = cardTypes.orEmpty().mapNotNull {
      when (it) {
        "visa" -> TPDCard.CardType.Visa
        "masterCard" -> TPDCard.CardType.MasterCard
        "amex", "americanExpress" -> TPDCard.CardType.AmericanExpress
        "jcb" -> TPDCard.CardType.JCB
        "unionPay" -> TPDCard.CardType.UnionPay
        else -> null
      }
    }
    val methods = authMethods.orEmpty().mapNotNull {
      when (it) {
        "cryptogram3DS" -> TPDCard.AuthMethod.Cryptogram3DS
        "panOnly" -> TPDCard.AuthMethod.PanOnly
        else -> null
      }
    }
    if (merchantName.isNullOrBlank() || networks.isEmpty() || methods.isEmpty()) {
      return request.finish(failure("Google Pay needs a merchant name, card networks and auth methods."))
    }

    try {
      val merchant = TPDMerchant().apply {
        this.merchantName = merchantName.trim()
        supportedNetworks = networks.toTypedArray()
        supportedAuthMethods = methods.toTypedArray()
      }
      val consumer = TPDConsumer().apply {
        isPhoneNumberRequired = phoneRequired
        isShippingAddressRequired = shippingRequired
        isEmailRequired = emailRequired
      }
      val client = TPDGooglePay(host, merchant, consumer)
      client.isGooglePayAvailable { ready, _ ->
        main.post {
          if (requests.pending !== request) return@post
          if (ready) {
            wallet = client
            request.finish(mapOf("success" to true, "message" to "Google Pay is available"))
          } else {
            request.finish(failure("Google Pay is unavailable."))
          }
        }
      }
    } catch (_: Exception) {
      request.finish(failure("Could not initialize Google Pay."))
    }
  }

  fun requestPayment(price: Double?, currencyCode: String?, reply: WalletReply) {
    val currency = currencyCode?.trim()?.uppercase(Locale.ROOT).orEmpty()
    if (price == null || !price.isFinite() || price <= 0 || !currency.matches(Regex("[A-Z]{3}"))) {
      return reply(failure("Google Pay requires a positive price and a three-letter currency code."))
    }
    val client = wallet ?: return reply(failure("Google Pay is not available."))
    val request = requests.begin(reply, payment = true) ?: return
    try {
      val transaction = TransactionInfo.newBuilder()
        .setTotalPriceStatus(WalletConstants.TOTAL_PRICE_STATUS_FINAL)
        .setTotalPrice(BigDecimal.valueOf(price).stripTrailingZeros().toPlainString())
        .setCurrencyCode(currency)
        .build()
      client.requestPayment(transaction, checkNotNull(request.code))
    } catch (_: Exception) {
      request.finish(failure("Could not open Google Pay."))
    }
  }

  override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
    val request = requests.consumeSheet(requestCode) ?: return false
    try {
      when (resultCode) {
        Activity.RESULT_CANCELED -> request.finish(failure("User canceled"))
        AutoResolveHelper.RESULT_ERROR -> {
          val status = data?.let { AutoResolveHelper.getStatusFromIntent(it) }?.statusCode
          request.finish(failure("Google Pay returned an error.", status))
        }
        Activity.RESULT_OK -> {
          val payment = data?.let { PaymentData.getFromIntent(it) }
          val client = wallet
          if (payment == null || client == null) {
            request.finish(failure("Google Pay did not return payment data."))
          } else {
            client.getPrime(payment, { prime, _, _ ->
              main.post {
                if (prime.isNullOrBlank()) {
                  request.finish(failure("TapPay did not return a prime."))
                } else {
                  request.finish(mapOf("success" to true, "prime" to prime))
                }
              }
            }, { status, _ ->
              main.post { request.finish(failure("Could not get a Google Pay prime.", status)) }
            })
          }
        }
        else -> request.finish(failure("Unexpected Google Pay result."))
      }
    } catch (_: Exception) {
      request.finish(failure("Could not process the Google Pay result."))
    }
    return true
  }
}

/** Couples a Flutter reply to one availability check or one payment sheet and its prime. */
internal class WalletRequests(
  private val schedule: (Runnable, Long) -> Unit = { task, delay -> main.postDelayed(task, delay) },
  private val cancel: (Runnable) -> Unit = { task -> main.removeCallbacks(task) }
) {
  private var nextCode = 0x5400
  var pending: Request? = null
    private set

  inner class Request(private val reply: WalletReply, var code: Int? = null) {
    val timeout = Runnable { finish(failure("Google Pay timed out.")) }

    fun finish(result: Map<String, Any?>) {
      if (pending !== this) return
      pending = null
      cancel(timeout)
      reply(result)
    }
  }

  fun begin(reply: WalletReply, payment: Boolean = false): Request? {
    if (pending != null) {
      reply(failure("A Google Pay operation is already in progress."))
      return null
    }
    // A stale sheet from a detached activity must never authorize a new order.
    val code = if (payment) nextCode else null
    if (payment) nextCode = if (nextCode == 0x7fff) 0x5400 else nextCode + 1
    val request = Request(reply, code)
    pending = request
    schedule(request.timeout, if (payment) 300_000L else 30_000L)
    return request
  }

  fun consumeSheet(code: Int): Request? {
    val request = pending ?: return null
    if (request.code != code) return null
    request.code = null
    return request
  }
}
