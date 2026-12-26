package kent.chien.flutter_tappay_sdk_spaceshare

import android.app.Activity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class FlutterTapPaySdkPluginTest {
  private val replies = mutableListOf<Map<String, Any?>>()
  private val timers = mutableListOf<Runnable>()
  private val requests = WalletRequests(
    schedule = { task, _ -> timers.add(task) },
    cancel = { timers.remove(it) }
  )
  private val reply: WalletReply = { replies.add(it) }

  private fun invoke(method: String, args: Map<String, Any?> = emptyMap()): Map<*, *> {
    val results = mutableListOf<Map<*, *>>()
    FlutterTapPaySdkPlugin().onMethodCall(MethodCall(method, args), object : MethodChannel.Result {
      override fun success(result: Any?) { results.add(result as Map<*, *>) }
      override fun error(code: String, message: String?, details: Any?) = error(code)
      override fun notImplemented() = error("Unexpected method")
    })
    return results.single()
  }

  @Test
  fun walletMethodsRequireSuccessfulTapPaySetup() {
    for (method in listOf("initGooglePay", "requestGooglePay")) {
      val result = invoke(method)
      assertEquals(false, result["success"])
      assertTrue(result["message"].toString().contains("initTapPay"))
      assertNull(result["prime"])
    }
  }

  @Test
  fun setupRejectsInvalidCredentialsBeforeCallingTapPay() {
    for ((id, key) in listOf(0 to "test", -1 to "test", 1 to "   ")) {
      val result = invoke("initPayment", mapOf("appId" to id, "appKey" to key))
      assertEquals(false, result["success"])
      assertTrue(result["message"].toString().contains("appId"))
    }
  }

  @Test
  fun paymentRejectsOverlapAndAcceptsOnlyOneMatchingActivityResult() {
    val request = requests.begin(reply, payment = true)!!
    val code = request.code!!
    assertNull(requests.begin(reply))
    assertEquals(false, replies.single()["success"])
    assertNull(requests.consumeSheet(code + 1))
    assertSame(request, requests.consumeSheet(code))
    assertNull(requests.consumeSheet(code))
    request.finish(mapOf("success" to true))
    request.finish(mapOf("success" to false))
    assertEquals(listOf(false, true), replies.map { it["success"] })
    assertTrue(timers.isEmpty())
  }

  @Test
  fun lateCallbacksCannotCompleteTheNextPayment() {
    val old = requests.begin(reply, payment = true)!!
    val timeout = timers.single()
    timeout.run()
    val next = requests.begin(reply, payment = true)!!
    assertNull(requests.consumeSheet(old.code!!))
    old.finish(mapOf("success" to true))
    assertSame(next, requests.pending)
    assertEquals(false, replies.single()["success"])
    next.finish(mapOf("success" to false))
    assertTrue(timers.isEmpty())
  }

  @Test
  fun cancellationAndMissingPaymentDataAlwaysFinishOnce() {
    val handler = GooglePayHandler(requests)
    for (resultCode in listOf(Activity.RESULT_CANCELED, Activity.RESULT_OK, 999)) {
      val code = requests.begin(reply, payment = true)!!.code!!
      assertTrue(handler.onActivityResult(code, resultCode, null))
      assertFalse(handler.onActivityResult(code, resultCode, null))
    }
    assertEquals("User canceled", replies.first()["message"])
    assertEquals(listOf(false, false, false), replies.map { it["success"] })
    assertTrue(timers.isEmpty())
  }

  @Test
  fun detachCompletesAnOutstandingOperationAndIgnoresItsLateResult() {
    val handler = GooglePayHandler(requests)
    val request = requests.begin(reply, payment = true)!!
    handler.detach()
    handler.detach()
    assertFalse(handler.onActivityResult(request.code!!, Activity.RESULT_OK, null))
    request.finish(mapOf("success" to true))
    assertEquals(false, replies.single()["success"])
    assertTrue(timers.isEmpty())
  }

  @Test
  fun missingActivityAndInvalidAmountsCompleteWithoutOpeningWallet() {
    val handler = GooglePayHandler()
    handler.initialize("Test", listOf("visa"), listOf("panOnly"), false, false, false, reply)
    handler.requestPayment(Double.NaN, "TWD", reply)
    handler.requestPayment(1.0, "TWD", reply)
    assertEquals(listOf(false, false, false), replies.map { it["success"] })
    assertFalse(handler.onActivityResult(1, 0, null))
    handler.detach()
  }
}
