package kent.chien.flutter_tappay_sdk_spaceshare

import android.content.Context
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import tech.cherri.tpdirect.api.TPDCard
import tech.cherri.tpdirect.api.TPDForm
import tech.cherri.tpdirect.model.TPDStatus

/** A host holds no provider controls until the app explicitly attaches a prepared controller. */
internal interface FormHost {
  fun attach(update: (TPDStatus) -> Unit)
  fun detach()
  fun getPrime(reply: NativeReply)
}

internal class TapPayFormView(
  context: Context,
  private val viewId: Int,
  private val views: TapPayFormViews
) : PlatformView, FormHost {
  private val container = FrameLayout(context).apply { isSaveFromParentEnabled = false }
  private var form: TPDForm? = null

  init {
    views.register(viewId, this)
  }

  override fun getView(): View = container

  override fun attach(update: (TPDStatus) -> Unit) {
    // The bundled base form contains only number, expiration and CCV.
    val input = TPDForm(container.context)
    form = input
    input.setOnFormUpdateListener { status -> update(status) }
    container.addView(input, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
  }

  override fun detach() {
    val input = form ?: return
    form = null
    input.setOnFormUpdateListener(null)
    container.removeView(input)
    input.clearAll()
  }

  override fun getPrime(reply: NativeReply) {
    val input = form ?: return reply(failure("unavailable", "The card form was detached."))
    // TPDirect may otherwise return without a callback. Its status is shared across forms.
    if (!TPDStatus.getInstance().isCanGetPrime) {
      return reply(failure("invalidInput", "Complete the card form before submitting."))
    }
    // Keep each pair of callbacks on its own TPDCard, even when retrying on the same form.
    TPDCard.setup(input)
      .onSuccessCallback { prime, info, _, _ -> reply(primeResult(prime, info?.lastFour)) }
      .onFailureCallback { status, _ ->
        reply(failure("providerFailure", "Could not get a card prime.", status))
      }
      .getPrime()
  }

  override fun dispose() = views.unregister(viewId, this)
}

/** Each engine owns its empty hosts. TPDirect's shared status permits one live form per process. */
internal class TapPayFormViews(private val requests: NativeRequests) : PlatformViewFactory(null) {
  companion object {
    const val TYPE = "flutter_tappay_sdk_spaceshare/tpd_form"
    // Never retain an activity or a Flutter engine in this process-wide slot.
    private var occupied = false
  }

  private class Binding(val viewId: Int, val id: String, val host: FormHost) {
    val identity = mapOf("viewId" to viewId, "bindingId" to id)
    var ready = false
  }

  var notify: ((String, Map<String, Any>) -> Unit)? = null
  private val hosts = mutableMapOf<Int, FormHost>()
  private var active: Binding? = null
  val attached: Boolean get() = occupied
  val ownedByAnotherEngine: Boolean get() = occupied && active == null

  override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
    TapPayFormView(context, viewId, this)

  fun register(viewId: Int, host: FormHost) {
    if (active?.viewId == viewId) detach()
    hosts[viewId] = host
  }

  fun unregister(viewId: Int, host: FormHost) {
    if (hosts[viewId] !== host) return
    hosts.remove(viewId)
    if (active?.host === host) detach()
  }

  fun clearHosts() {
    detach()
    hosts.clear()
  }

  fun detach() {
    val old = active ?: return
    active = null
    occupied = false
    old.ready = false
    try {
      old.host.detach()
    } catch (_: Exception) {
      // Even a provider cleanup failure must release the request and invalidate Dart state.
    }
    requests.pending?.takeIf { it.owner === old }?.finish(
      failure("cancelled", "The card form was detached.")
    )
    notify?.invoke("nativeFormDisposed", old.identity)
  }

  fun handle(method: String, args: Map<*, *>, reply: NativeReply) {
    val viewId = args["viewId"] as? Int
    val id = args["bindingId"] as? String
    if (viewId == null || viewId < 0 || id.isNullOrBlank() || args.size != 2) {
      return reply(failure("invalidInput", "A view ID and binding ID are required."))
    }
    val match = active?.takeIf { it.viewId == viewId && it.id == id }
    when (method) {
      "detachNativeForm" -> {
        if (match != null) detach()
        reply(mapOf("success" to true))
      }
      "attachNativeForm" -> {
        if (match != null) return reply(mapOf("success" to true))
        if (occupied || requests.pending != null) {
          return reply(failure("busy", "A TapPay form or operation is already active."))
        }
        val host = hosts[viewId] ?: return reply(failure("unavailable", "Mount the native form host first."))
        val binding = Binding(viewId, id, host)
        occupied = true
        active = binding
        try {
          host.attach { status ->
            // Read the mutable TPDirect status synchronously on the UI thread.
            if (active !== binding) return@attach
            fun code(value: Int) = if (value in 0..3) value else TPDStatus.STATUS_EMPTY
            val number = code(status.cardNumberStatus)
            val expiry = code(status.expirationDateStatus)
            val ccv = code(status.ccvStatus)
            binding.ready = status.isCanGetPrime && number == 0 && expiry == 0 && ccv == 0
            notify?.invoke("nativeFormStatus", binding.identity + mapOf(
              "number" to number,
              "expiry" to expiry,
              "ccv" to ccv,
              "canGetPrime" to binding.ready
            ))
          }
        } catch (_: Exception) {
          detach()
          return reply(failure("providerFailure", "Could not attach the card form."))
        }
        reply(mapOf("success" to true))
      }
      "getPrimeByForm" -> {
        val binding = match ?: return reply(failure("unavailable", "Attach the native card form first."))
        if (!binding.ready) return reply(failure("invalidInput", "Complete the card form before submitting."))
        val request = requests.begin(binding, reply) ?: return
        try {
          binding.host.getPrime { result ->
            requests.dispatch { request.finish(result) }
          }
        } catch (_: Exception) {
          request.finish(failure("providerFailure", "Could not get a card prime."))
        }
      }
    }
  }
}
