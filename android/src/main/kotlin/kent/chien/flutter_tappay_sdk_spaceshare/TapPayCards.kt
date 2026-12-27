package kent.chien.flutter_tappay_sdk_spaceshare

import android.content.Context
import java.util.Calendar
import java.util.Locale
import tech.cherri.tpdirect.api.TPDCard
import tech.cherri.tpdirect.api.TPDServerType
import tech.cherri.tpdirect.api.TPDSetup

/** Never use a data class here. Its generated toString would contain raw card data. */
internal class CardInput private constructor(
  val number: String, val month: String, val year: String, val cvv: String
) {
  companion object {
    // The bundled TPDirect version checks the format of MM/YY but does not reject past months.
    fun validExpiry(month: String, year: String, now: Calendar = Calendar.getInstance(Locale.ROOT)): Boolean {
      if (!month.matches(Regex("[0-9]{2}")) || !year.matches(Regex("[0-9]{2}"))) return false
      val mm = month.toInt()
      if (mm !in 1..12) return false
      val yyyy = 2000 + year.toInt()
      val currentYear = now.get(Calendar.YEAR)
      return yyyy > currentYear || (yyyy == currentYear && mm >= now.get(Calendar.MONTH) + 1)
    }

    fun validated(args: Map<*, *>): CardInput? {
      val number = args["cardNumber"] as? String ?: return null
      val month = args["mm"] as? String ?: return null
      val year = args["yy"] as? String ?: return null
      val cvv = args["cvv"] as? String ?: return null
      if (!validExpiry(month, year) || !number.matches(Regex("[0-9]{12,19}")) ||
        !cvv.matches(Regex("[0-9]{3,4}"))) return null
      val validation = try {
        TPDCard.validate(StringBuffer(number), StringBuffer(month), StringBuffer(year), StringBuffer(cvv))
      } catch (_: Exception) {
        return null
      }
      if (!validation.isCardNumberValid || !validation.isExpiryDateValid || !validation.isCCVValid) return null
      return CardInput(number, month, year, cvv)
    }
  }
}

/** Android SDK calls are isolated so the method channel can be tested without a device or network. */
internal open class TapPayCards {
  lateinit var context: Context

  open fun setup(appId: Int, appKey: String, sandbox: Boolean) {
    val server = if (sandbox) TPDServerType.Sandbox else TPDServerType.Production
    TPDSetup.initInstance(context, appId, appKey, server)
  }

  open fun deviceId(): String? = TPDSetup.getInstance(context).rbaDeviceId

  open fun tokenize(card: CardInput, reply: NativeReply) {
    val client = TPDCard(
      context, StringBuffer(card.number), StringBuffer(card.month),
      StringBuffer(card.year), StringBuffer(card.cvv)
    )
    client.onSuccessCallback { prime, info, _, _ -> reply(primeResult(prime, info?.lastFour)) }
      .onFailureCallback { status, _ ->
        reply(failure("providerFailure", "Could not get a card prime.", status))
      }
    // getPrime() requires the provider's input form. Direct card entry uses createToken().
    client.createToken("UNKNOWN")
  }
}
