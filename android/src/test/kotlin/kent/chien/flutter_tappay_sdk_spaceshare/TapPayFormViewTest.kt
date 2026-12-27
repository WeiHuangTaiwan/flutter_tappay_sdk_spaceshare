package kent.chien.flutter_tappay_sdk_spaceshare

import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import tech.cherri.tpdirect.model.TPDStatus

class TapPayFormViewTest {
  private class TestHost : FormHost {
    val listeners = mutableListOf<(TPDStatus) -> Unit>()
    val tokens = mutableListOf<NativeReply>()
    var detachCount = 0
    var failAttach = false
    var failToken = false

    override fun attach(update: (TPDStatus) -> Unit) {
      listeners.add(update)
      if (failAttach) error("private failure details")
    }

    override fun getPrime(reply: NativeReply) {
      if (failToken) error("private failure details")
      tokens.add(reply)
    }

    override fun detach() { detachCount++ }
  }

  private val timers = mutableListOf<Runnable>()
  private val requests = NativeRequests(
    schedule = { task, _ -> timers.add(task) },
    cancel = { timers.remove(it) },
    dispatch = { task -> task() }
  )
  private val cards = object : TapPayCards() {
    override fun setup(appId: Int, appKey: String, sandbox: Boolean) {}
    override fun deviceId() = "provider-device"
    override fun tokenize(card: CardInput, reply: NativeReply) = throw AssertionError("Raw path reached")
  }
  private val engine = FlutterTapPaySdkPlugin(requests, cards)
  private val host = TestHost()
  private val id = mapOf("viewId" to 4, "bindingId" to "first")
  private val next = id + ("bindingId" to "next")
  private val config = mapOf("appId" to 1, "appKey" to "test", "isSandbox" to true)
  private val events = mutableListOf<Pair<String, Map<String, Any>>>()
  private val valid = TPDStatus().apply {
    cardNumberStatus = 0
    expirationDateStatus = 0
    ccvStatus = 0
  }

  init {
    engine.forms.register(4, host)
    engine.forms.notify = { name, args -> events.add(name to args) }
  }

  @After
  fun tearDown() {
    engine.forms.clearHosts()
    assertTrue(timers.isEmpty())
  }

  private fun call(method: String, args: Map<String, Any> = id, plugin: FlutterTapPaySdkPlugin = engine): List<Any?> {
    val replies = mutableListOf<Any?>()
    plugin.onMethodCall(MethodCall(method, args), object : MethodChannel.Result {
      override fun success(result: Any?) { replies.add(result) }
      override fun error(code: String, message: String?, details: Any?) = error(code)
      override fun notImplemented() = error("Missing channel method")
    })
    return replies
  }

  private fun invoke(method: String, args: Map<String, Any> = id) =
    call(method, args).single() as Map<*, *>

  private fun prepare() {
    assertEquals(true, invoke("initPayment", config)["success"])
    assertEquals(true, invoke("attachNativeForm")["success"])
  }

  @Test
  fun emptyHostNeedsExplicitSetupAndCorrectIdentity() {
    assertEquals("invalidConfiguration", invoke("attachNativeForm")["code"])
    invoke("initPayment", config)
    assertEquals("invalidInput", invoke("attachNativeForm", id - "bindingId")["code"])
    assertEquals("invalidInput", invoke("attachNativeForm", id + ("extra" to 1))["code"])
    assertEquals("unavailable", invoke("attachNativeForm", id + ("viewId" to 3))["code"])
    assertTrue(host.listeners.isEmpty())
    assertEquals(true, invoke("attachNativeForm")["success"])
    assertEquals(true, invoke("attachNativeForm")["success"])
    assertEquals("busy", invoke("attachNativeForm", next)["code"])
    assertEquals(1, host.listeners.size)
    assertEquals("invalidInput", invoke("getPrimeByForm")["code"])
    assertTrue(host.tokens.isEmpty())
  }

  @Test
  fun statusContainsOnlyNormalizedFieldsAndRawMethodsAreBlocked() {
    prepare()
    val status = TPDStatus().apply {
      cardNumberStatus = 3
      expirationDateStatus = 2
      ccvStatus = 9
    }
    host.listeners.single()(status)
    assertEquals("nativeFormStatus", events.single().first)
    assertEquals(id + mapOf("number" to 3, "expiry" to 2, "ccv" to 1, "canGetPrime" to false),
      events.single().second)
    assertEquals("invalidInput", invoke("getPrimeByForm")["code"])
    host.listeners.single()(valid)
    assertEquals(true, events.last().second["canGetPrime"])
    val raw = mapOf("cardNumber" to "4242424242424242", "mm" to "12", "yy" to "99", "cvv" to "123")
    assertEquals(false, call("isValidCard", raw).single())
    assertEquals("invalidInput", invoke("getPrimeByCardInfo", raw)["code"])
    invoke("detachNativeForm")
    assertEquals(true, call("isValidCard", raw).single())
  }

  @Test
  fun matchingDetachCancelsPendingRequestAndStaleUpdatesCannotAuthorizeANewForm() {
    prepare()
    host.listeners.single()(valid)
    val old = call("getPrimeByForm")
    assertTrue(old.isEmpty())
    assertEquals("busy", invoke("getPrimeByForm")["code"])
    assertEquals("busy", invoke("initPayment", config)["code"])
    assertEquals(true, invoke("detachNativeForm", next)["success"])
    assertTrue(old.isEmpty())
    repeat(2) { assertEquals(true, invoke("detachNativeForm")["success"]) }
    assertEquals(1, host.detachCount)
    assertEquals("nativeFormDisposed" to id, events.last())
    assertEquals("cancelled", (old.single() as Map<*, *>)["code"])
    invoke("attachNativeForm", next)
    host.listeners.first()(valid)
    assertEquals("invalidInput", invoke("getPrimeByForm", next)["code"])
    assertEquals("unavailable", invoke("getPrimeByForm")["code"])
    host.listeners.last()(valid)
    val fresh = call("getPrimeByForm", next)
    host.tokens.first()(primeResult("old"))
    assertTrue(fresh.isEmpty())
    host.tokens.last()(primeResult("new", "0016"))
    host.tokens.last()(primeResult("duplicate"))
    assertEquals(mapOf("success" to true, "prime" to "new", "cardLastFour" to "0016",
      "deviceId" to "provider-device"), fresh.single())
  }

  @Test
  fun timeoutAndProviderErrorsReleaseTheSlotAndIsolateRetries() {
    prepare()
    host.listeners.single()(valid)
    val first = call("getPrimeByForm")
    timers.single().run()
    assertEquals("timedOut", (first.single() as Map<*, *>)["code"])
    val retry = call("getPrimeByForm")
    host.tokens.first()(primeResult("old"))
    assertTrue(retry.isEmpty())
    host.tokens.last()(primeResult(""))
    assertEquals("providerFailure", (retry.single() as Map<*, *>)["code"])
    host.failToken = true
    val failure = invoke("getPrimeByForm")
    assertEquals("providerFailure", failure["code"])
    assertFalse(failure.toString().contains("private"))
    assertNull(requests.pending)
  }

  @Test
  fun disposalAndActivityLossInvalidateOnlyTheMatchingHost() {
    prepare()
    host.listeners.single()(valid)
    val first = call("getPrimeByForm")
    engine.forms.unregister(4, host)
    assertEquals("cancelled", (first.single() as Map<*, *>)["code"])
    assertEquals("nativeFormDisposed" to id, events.last())
    val replacement = TestHost()
    engine.forms.register(4, replacement)
    invoke("attachNativeForm", next)
    engine.forms.unregister(4, host)
    assertEquals(0, replacement.detachCount)
    engine.onDetachedFromActivityForConfigChanges()
    assertEquals(1, replacement.detachCount)
    assertEquals("nativeFormDisposed" to next, events.last())
    assertEquals("unavailable", invoke("attachNativeForm", next)["code"])
  }

  @Test
  fun sameSetupPreservesFormAndOtherEnginesCannotStealIt() {
    prepare()
    invoke("initPayment", config)
    val other = FlutterTapPaySdkPlugin(requests, cards)
    assertEquals("busy", (call("initPayment", config, other).single() as Map<*, *>)["code"])
    assertEquals(0, host.detachCount)
    assertEquals(true, invoke("initPayment", config + ("appId" to 2))["success"])
    assertEquals("nativeFormDisposed" to id, events.single())
    assertEquals(1, host.detachCount)
    assertEquals("unavailable", invoke("getPrimeByForm")["code"])
  }

  @Test
  fun failedAttachmentDoesNotLeaveAnOwnerOrLeakProviderMessages() {
    invoke("initPayment", config)
    host.failAttach = true
    val failed = invoke("attachNativeForm")
    assertEquals("providerFailure", failed["code"])
    assertFalse(failed.toString().contains("private"))
    assertEquals(1, host.detachCount)
    host.failAttach = false
    assertEquals(true, invoke("attachNativeForm", next)["success"])
  }
}
