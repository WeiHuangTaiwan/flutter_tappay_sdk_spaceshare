package kent.chien.flutter_tappay_sdk_spaceshare

import android.app.Activity
import android.content.Intent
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

internal class GooglePayHandler(
  private val requests: NativeRequests,
  private val session: Any
) : PluginRegistry.ActivityResultListener {
  private var activity: Activity? = null
  private var wallet: TPDGooglePay? = null

  fun attach(activity: Activity) {
    this.activity = activity
  }

  fun detach() {
    activity = null
    reset()
    requests.detach(session)
  }

  fun reset() {
    wallet = null
  }

  fun initialize(
    merchantName: String?,
    cardTypes: List<*>?,
    authMethods: List<*>?,
    reply: NativeReply
  ) {
    val request = requests.begin(session, reply) ?: return
    wallet = null
    val host = activity
      ?: return request.finish(failure("unavailable", "Google Pay requires an attached activity."))
    val networks = cardTypes.orEmpty().map {
      when (it) {
        "visa" -> TPDCard.CardType.Visa
        "masterCard" -> TPDCard.CardType.MasterCard
        "amex", "americanExpress" -> TPDCard.CardType.AmericanExpress
        "jcb" -> TPDCard.CardType.JCB
        else -> return request.finish(failure("invalidInput", "Unsupported Google Pay card network."))
      }
    }
    val methods = authMethods.orEmpty().map {
      when (it) {
        "cryptogram3DS" -> TPDCard.AuthMethod.Cryptogram3DS
        "panOnly" -> TPDCard.AuthMethod.PanOnly
        else -> return request.finish(failure("invalidInput", "Unsupported Google Pay authentication method."))
      }
    }
    if (merchantName.isNullOrBlank() || networks.isEmpty() || methods.isEmpty()) {
      return request.finish(failure("invalidInput", "Google Pay needs a merchant name, card networks and auth methods."))
    }

    try {
      val merchant = TPDMerchant().apply {
        this.merchantName = merchantName.trim()
        supportedNetworks = networks.toTypedArray()
        supportedAuthMethods = methods.toTypedArray()
      }
      val consumer = TPDConsumer().apply {
        isPhoneNumberRequired = false
        isShippingAddressRequired = false
        isEmailRequired = false
      }
      val client = TPDGooglePay(host, merchant, consumer)
      client.isGooglePayAvailable { ready, _ ->
        requests.dispatch {
          if (requests.pending !== request || activity !== host) return@dispatch
          if (ready) {
            wallet = client
            request.finish(mapOf("success" to true))
          } else {
            request.finish(failure("unavailable", "Google Pay is unavailable."))
          }
        }
      }
    } catch (_: Exception) {
      request.finish(failure("providerFailure", "Could not initialize Google Pay."))
    }
  }

  fun requestPayment(price: Double?, currencyCode: String?, reply: NativeReply) {
    val request = requests.begin(session, reply, payment = true) ?: return
    val currency = currencyCode?.trim()?.uppercase(Locale.ROOT).orEmpty()
    if (price == null || !price.isFinite() || price <= 0 || !currency.matches(Regex("[A-Z]{3}"))) {
      return request.finish(failure("invalidInput", "Google Pay needs a positive price and a three-letter currency code."))
    }
    val client = wallet ?: return request.finish(failure("unavailable", "Initialize Google Pay first."))
    try {
      val transaction = TransactionInfo.newBuilder()
        .setTotalPriceStatus(WalletConstants.TOTAL_PRICE_STATUS_FINAL)
        .setTotalPrice(BigDecimal.valueOf(price).stripTrailingZeros().toPlainString())
        .setCurrencyCode(currency)
        .build()
      client.requestPayment(transaction, checkNotNull(request.code))
    } catch (_: Exception) {
      request.finish(failure("providerFailure", "Could not open Google Pay."))
    }
  }

  override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
    val request = requests.consumeSheet(session, requestCode) ?: return false
    try {
      when (resultCode) {
        Activity.RESULT_CANCELED -> request.finish(failure("cancelled", "User cancelled Google Pay."))
        AutoResolveHelper.RESULT_ERROR -> {
          val status = data?.let { AutoResolveHelper.getStatusFromIntent(it) }?.statusCode
          request.finish(failure("providerFailure", "Google Pay returned an error.", status))
        }
        Activity.RESULT_OK -> {
          val payment = data?.let { PaymentData.getFromIntent(it) }
          val client = wallet
          if (payment == null || client == null) {
            request.finish(failure("providerFailure", "Google Pay did not return payment data."))
          } else {
            client.getPrime(payment, { prime, info, _ ->
              requests.dispatch { request.finish(primeResult(prime, info?.lastFour)) }
            }, { status, _ ->
              requests.dispatch {
                request.finish(failure("providerFailure", "Could not get a Google Pay prime.", status))
              }
            })
          }
        }
        else -> request.finish(failure("providerFailure", "Unexpected Google Pay result."))
      }
    } catch (_: Exception) {
      request.finish(failure("providerFailure", "Could not process the Google Pay result."))
    }
    return true
  }
}
