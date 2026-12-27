package kent.chien.flutter_tappay_sdk_spaceshare

import android.app.Activity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar
import java.util.GregorianCalendar
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class FlutterTapPaySdkPluginTest {
  private val replies = mutableListOf<Map<String, Any?>>()
  private val timers = mutableListOf<Runnable>()
  private val session = Any()
  private val requests = NativeRequests(
    schedule = { task, _ -> timers.add(task) },
    cancel = { timers.remove(it) },
    dispatch = { task -> task() }
  )
  private val reply: NativeReply = { replies.add(it) }
  private val provider = object : TapPayCards() {
    val setups = mutableListOf<Boolean>()
    val tokens = mutableListOf<NativeReply>()
    var failSetup = false
    var failToken = false
    var id: String? = null
    var deviceReads = 0
    var failDevice = false

    override fun deviceId(): String? {
      deviceReads++
      if (failDevice) error("private provider details")
      return id
    }

    override fun setup(appId: Int, appKey: String, sandbox: Boolean) {
      setups.add(sandbox)
      if (failSetup) error("private provider details")
    }

    override fun tokenize(card: CardInput, reply: NativeReply) {
      if (failToken) error("private provider details")
      tokens.add(reply)
    }
  }
  private val plugin = FlutterTapPaySdkPlugin(requests, provider)
  private val config = mapOf("appId" to 1, "appKey" to "test", "isSandbox" to true)
  private val card = mapOf("cardNumber" to "4242424242424242", "mm" to "12", "yy" to "99", "cvv" to "123")

  private fun call(
    method: String,
    args: Map<String, Any?> = emptyMap(),
    engine: FlutterTapPaySdkPlugin = plugin
  ): List<Any?> {
    val results = mutableListOf<Any?>()
    engine.onMethodCall(MethodCall(method, args), object : MethodChannel.Result {
      override fun success(result: Any?) { results.add(result) }
      override fun error(code: String, message: String?, details: Any?) = error(code)
      override fun notImplemented() = error("Unexpected method")
    })
    return results
  }

  private fun invoke(
    method: String, args: Map<String, Any?> = emptyMap(), engine: FlutterTapPaySdkPlugin = plugin
  ): Map<*, *> = call(method, args, engine).single() as Map<*, *>

  @Test
  fun directCardRejectsBeforeSetup() {
    val result = invoke("getPrimeByCardInfo", card)
    assertEquals("invalidConfiguration", result["code"])
    assertTrue(provider.tokens.isEmpty())
  }

  @Test
  fun walletMethodsRequireSuccessfulTapPaySetup() {
    for (method in listOf("initGooglePay", "requestGooglePay")) {
      val result = invoke(method)
      assertEquals(false, result["success"])
      assertEquals("invalidConfiguration", result["code"])
      assertNull(result["prime"])
    }
  }

  @Test
  fun setupRejectsInvalidCredentialsBeforeCallingTapPay() {
    for (args in listOf(
      config + ("appId" to 0), config + ("appId" to -1), config + ("appId" to 2147483648L),
      config + ("appKey" to "   "), config - "isSandbox", config + ("isSandbox" to "false")
    )) {
      assertEquals("invalidConfiguration", invoke("initPayment", args)["code"])
    }
    assertTrue(provider.setups.isEmpty())
  }

  @Test
  fun setupIsIdempotentOnlyForThisEngineAndConfiguration() {
    repeat(2) { assertEquals(true, invoke("initPayment", config)["success"]) }
    val production = config + ("isSandbox" to false)
    assertEquals(true, invoke("initPayment", production)["success"])
    assertEquals(true, invoke("initPayment", production + ("appKey" to "another"))["success"])
    val other = FlutterTapPaySdkPlugin(requests, provider)
    assertEquals(true, invoke("initPayment", production, other)["success"])
    assertEquals("invalidConfiguration", invoke("getPrimeByCardInfo", card)["code"])
    assertEquals(true, invoke("initPayment", production)["success"])
    assertEquals(listOf(true, false, false, false, false), provider.setups)
  }

  @Test
  fun perRequestEnvironmentOverridesCannotSilentlyUseTheActiveConfiguration() {
    invoke("initPayment", config)
    val result = invoke("getPrimeByCardInfo", card + ("isSandbox" to false))
    assertEquals("invalidConfiguration", result["code"])
    assertTrue(provider.tokens.isEmpty())
    assertTrue(timers.isEmpty())
  }

  @Test
  fun failedSetupRevokesAllPreviousAuthorization() {
    invoke("initPayment", config)
    assertEquals("invalidConfiguration", invoke("initPayment", config - "isSandbox")["code"])
    assertEquals("invalidConfiguration", invoke("getPrimeByCardInfo", card)["code"])
    invoke("initPayment", config)
    provider.failSetup = true
    val failure = invoke("initPayment", config + ("appId" to 2))
    assertEquals("providerFailure", failure["code"])
    assertFalse(failure.toString().contains("private"))
    for (method in listOf("getPrimeByCardInfo", "initGooglePay", "requestGooglePay")) {
      assertEquals("invalidConfiguration", invoke(method, card)["code"])
    }
    assertTrue(provider.tokens.isEmpty())
  }

  @Test
  fun expiryRejectsExpiredMonths() {
    val expired = card + mapOf("mm" to "01", "yy" to "20")
    assertEquals(false, call("isValidCard", expired).single())
    assertEquals(true, call("isValidCard", card).single())
    invoke("initPayment", config)
    for (invalid in listOf(expired, card + ("mm" to "13"), card + ("cvv" to "abc"),
      card + ("cardNumber" to "4242424242424241"), card + ("yy" to "2028"))) {
      assertEquals("invalidInput", invoke("getPrimeByCardInfo", invalid)["code"])
    }
    assertTrue(provider.tokens.isEmpty())
    assertTrue(timers.isEmpty())
  }

  @Test
  fun expiryIncludesCurrentMonthAcrossYearBoundary() {
    val december = GregorianCalendar(2026, Calendar.DECEMBER, 31)
    assertFalse(CardInput.validExpiry("11", "26", december))
    assertTrue(CardInput.validExpiry("12", "26", december))
    assertTrue(CardInput.validExpiry("01", "27", december))
    val january = GregorianCalendar(2027, Calendar.JANUARY, 1)
    assertFalse(CardInput.validExpiry("12", "26", january))
    assertTrue(CardInput.validExpiry("01", "27", january))
    assertTrue(CardInput.validExpiry("02", "27", january))
    for (month in listOf("", "1", "00", "13", "+1", "ab")) {
      assertFalse(CardInput.validExpiry(month, "27", january))
    }
    for (year in listOf("", "1", "2027", "+9", "ab")) {
      assertFalse(CardInput.validExpiry("01", year, january))
    }
  }

  @Test
  fun cardBlocksSetupAndWalletAndCompletesOnce() {
    invoke("initPayment", config)
    val results = call("getPrimeByCardInfo", card)
    assertTrue(results.isEmpty())
    for (method in listOf("initPayment", "getPrimeByCardInfo", "initGooglePay", "requestGooglePay")) {
      assertEquals("busy", invoke(method, config)["code"])
    }
    val other = FlutterTapPaySdkPlugin(requests, provider)
    assertEquals("busy", invoke("initPayment", config, other)["code"])
    assertEquals(listOf(true), provider.setups)
    provider.tokens.single()(primeResult("test-prime"))
    provider.tokens.single()(primeResult("another"))
    assertEquals("test-prime", (results.single() as Map<*, *>)["prime"])
    assertTrue(timers.isEmpty())
  }

  @Test
  fun primeMetadataIsOptionalAndOnlyUsesTapPayValues() {
    invoke("initPayment", config)
    fun complete(lastFour: String?): Map<*, *> {
      val results = call("getPrimeByCardInfo", card)
      provider.tokens.last()(primeResult("test-prime", lastFour))
      return results.single() as Map<*, *>
    }

    provider.id = "provider-device"
    val success = complete("0027")
    assertEquals("0027", success["cardLastFour"])
    assertEquals("provider-device", success["deviceId"])
    assertEquals(setOf("success", "prime", "cardLastFour", "deviceId"), success.keys)
    provider.id = "   "
    for (invalid in listOf(null, "", "12", "12345", "123x", "１２３４")) {
      assertEquals(setOf("success", "prime"), complete(invalid).keys)
    }
    provider.failDevice = true
    assertEquals(mapOf("success" to true, "prime" to "test-prime"), complete(null))
  }

  @Test
  fun failedAndStaleRepliesDoNotFetchMetadata() {
    invoke("initPayment", config)
    val results = call("getPrimeByCardInfo", card)
    provider.tokens.single()(primeResult(" ", "0012"))
    provider.tokens.single()(primeResult("stale", "0012"))
    val result = results.single() as Map<*, *>
    assertFalse(result.containsKey("cardLastFour"))
    assertFalse(result.containsKey("deviceId"))
    assertEquals(0, provider.deviceReads)
  }

  @Test
  fun cardProviderFailuresRejectBlankPrimesAndClearTheSlot() {
    invoke("initPayment", config)
    for (prime in listOf(null, "", "  ")) {
      val results = call("getPrimeByCardInfo", card)
      provider.tokens.last()(primeResult(prime))
      val result = results.single() as Map<*, *>
      assertEquals("providerFailure", result["code"])
      assertNull(result["prime"])
    }
    val declined = call("getPrimeByCardInfo", card)
    provider.tokens.last()(failure("providerFailure", "Declined", 42))
    assertEquals(42, (declined.single() as Map<*, *>)["status"])
    provider.failToken = true
    val failed = invoke("getPrimeByCardInfo", card)
    assertEquals("providerFailure", failed["code"])
    assertFalse(failed.toString().contains("private"))
    assertTrue(timers.isEmpty())
  }

  @Test
  fun timedOutAndDetachedCardCallbacksCannotCompleteTheNextRequest() {
    invoke("initPayment", config)
    val first = call("getPrimeByCardInfo", card)
    timers.single().run()
    assertEquals("timedOut", (first.single() as Map<*, *>)["code"])
    val second = call("getPrimeByCardInfo", card)
    plugin.onDetachedFromActivityForConfigChanges()
    assertEquals("cancelled", (second.single() as Map<*, *>)["code"])
    val third = call("getPrimeByCardInfo", card)
    provider.tokens[0](primeResult("old"))
    provider.tokens[1](primeResult("old"))
    assertTrue(third.isEmpty())
    provider.tokens[2](primeResult("new"))
    assertEquals("new", (third.single() as Map<*, *>)["prime"])
    assertTrue(timers.isEmpty())
  }

  @Test
  fun paymentRejectsOverlapAndAcceptsOnlyOneMatchingActivityResult() {
    invoke("initPayment", config)
    val request = requests.begin(session, reply, payment = true)!!
    val code = request.code!!
    assertNull(requests.begin(session, reply))
    assertEquals("busy", replies.single()["code"])
    assertEquals("busy", invoke("initPayment", config)["code"])
    assertEquals("busy", invoke("getPrimeByCardInfo", card)["code"])
    assertNull(requests.consumeSheet(Any(), code))
    assertNull(requests.consumeSheet(session, code + 1))
    assertSame(request, requests.consumeSheet(session, code))
    assertNull(requests.consumeSheet(session, code))
    request.finish(mapOf("success" to true))
    request.finish(mapOf("success" to false))
    assertEquals(listOf(false, true), replies.map { it["success"] })
    assertTrue(timers.isEmpty())
  }

  @Test
  fun lateCallbacksCannotCompleteTheNextPayment() {
    val old = requests.begin(session, reply, payment = true)!!
    timers.single().run()
    val next = requests.begin(session, reply, payment = true)!!
    assertNull(requests.consumeSheet(session, old.code!!))
    old.finish(mapOf("success" to true))
    assertSame(next, requests.pending)
    assertEquals("timedOut", replies.single()["code"])
    next.finish(mapOf("success" to false))
    assertTrue(timers.isEmpty())
  }

  @Test
  fun cancellationAndMissingPaymentDataAlwaysFinishOnce() {
    val handler = GooglePayHandler(requests, session)
    for (resultCode in listOf(Activity.RESULT_CANCELED, Activity.RESULT_OK, 999)) {
      val code = requests.begin(session, reply, payment = true)!!.code!!
      assertTrue(handler.onActivityResult(code, resultCode, null))
      assertFalse(handler.onActivityResult(code, resultCode, null))
    }
    assertEquals(listOf("cancelled", "providerFailure", "providerFailure"), replies.map { it["code"] })
    assertTrue(timers.isEmpty())
  }

  @Test
  fun detachCompletesOnlyTheOwningOperationAndIgnoresLateResults() {
    val handler = GooglePayHandler(requests, session)
    val request = requests.begin(session, reply, payment = true)!!
    GooglePayHandler(requests, Any()).detach()
    assertSame(request, requests.pending)
    handler.detach()
    handler.detach()
    assertFalse(handler.onActivityResult(request.code!!, Activity.RESULT_OK, null))
    request.finish(mapOf("success" to true))
    assertEquals("cancelled", replies.single()["code"])
    assertTrue(timers.isEmpty())
  }

  @Test
  fun missingActivityAndInvalidAmountsCompleteWithoutOpeningWallet() {
    val handler = GooglePayHandler(requests, session)
    handler.initialize("Test", listOf("visa"), listOf("panOnly"), reply)
    handler.requestPayment(Double.NaN, "TWD", reply)
    handler.requestPayment(0.0, "TWD", reply)
    handler.requestPayment(1.0, "TW", reply)
    handler.requestPayment(1.0, "TWD", reply)
    assertEquals(listOf("unavailable", "invalidInput", "invalidInput", "invalidInput", "unavailable"),
      replies.map { it["code"] })
    assertFalse(handler.onActivityResult(1, 0, null))
    handler.detach()
    assertTrue(timers.isEmpty())
  }
}
