package kent.chien.flutter_tappay_sdk_spaceshare

import android.os.Handler
import android.os.Looper

internal typealias NativeReply = (Map<String, Any?>) -> Unit

internal fun failure(code: String, message: String, status: Int? = null) =
  mapOf("success" to false, "code" to code, "message" to message, "status" to status, "prime" to null)

internal fun primeResult(prime: String?, lastFour: String? = null): Map<String, Any?> {
  if (prime.isNullOrBlank()) return failure("providerFailure", "TapPay did not return a prime.")
  return buildMap {
    put("success", true)
    put("prime", prime)
    if (lastFour != null && lastFour.matches(Regex("[0-9]{4}"))) put("cardLastFour", lastFour)
  }
}

private val main by lazy { Handler(Looper.getMainLooper()) }

/**
 * TPDirect setup is process-wide. Share one in-flight slot across card and wallet operations
 * and Flutter engines. A session is an opaque token that retains neither an activity nor a key.
 * Only the main thread changes this state, including callbacks dispatched from TPDirect.
 */
internal class NativeRequests(
  private val schedule: (Runnable, Long) -> Unit = { task, delay -> main.postDelayed(task, delay) },
  private val cancel: (Runnable) -> Unit = { task -> main.removeCallbacks(task) },
  val dispatch: (() -> Unit) -> Unit = { task -> main.post { task() } }
) {
  var configuredSession: Any? = null
  private var nextCode = 0x5400
  var pending: Request? = null
    private set

  inner class Request(val owner: Any, private val reply: NativeReply, var code: Int?) {
    val timeout = Runnable { finish(failure("timedOut", "The TapPay operation timed out.")) }

    fun finish(result: Map<String, Any?>) {
      if (pending !== this) return
      pending = null
      cancel(timeout)
      reply(result)
    }
  }

  fun begin(owner: Any, reply: NativeReply, payment: Boolean = false): Request? {
    if (pending != null) {
      reply(failure("busy", "Another TapPay operation is in progress."))
      return null
    }
    // Never reuse the code of a sheet that may be returning after an activity change.
    val code = if (payment) nextCode else null
    if (payment) nextCode = if (nextCode == 0x7fff) 0x5400 else nextCode + 1
    val request = Request(owner, reply, code)
    pending = request
    schedule(request.timeout, if (payment) 300_000L else 30_000L)
    return request
  }

  fun consumeSheet(owner: Any, code: Int): Request? {
    val request = pending ?: return null
    if (request.owner !== owner || request.code != code) return null
    request.code = null
    return request
  }

  fun detach(owner: Any) {
    pending?.takeIf { it.owner === owner }?.finish(
      failure("cancelled", "The activity detached. Initialize Google Pay again.")
    )
  }
}
