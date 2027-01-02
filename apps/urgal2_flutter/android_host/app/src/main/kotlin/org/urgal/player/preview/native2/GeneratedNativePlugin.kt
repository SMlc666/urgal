package org.urgal.player.preview.native2

import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

/** One generated native renderer session. Main owns Flutter surfaces/channel;
 * one dedicated owner thread owns all JNI calls except scalar invalidation.
 * No pixel copies, Flutter ticks, native pointer or per-frame Dart messages. */
class GeneratedNativePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    companion object {
        private const val CHANNEL = "org.urgal/native2-generated"
        private const val TAG = "UrgalGenerated"
        private const val OK = 0
        private const val STALE = 1
        private const val RETRY = 2
        private const val REPLACE = 3
        // Only the optional real upstream-generated Ethornell owner emits these.
        private const val DIRECT_FOLLOWUP = 4
        private const val DIRECT_RETIRED_POISONED = 5
        private const val DIRECT_CLOSED_POISONED = 6
        private const val DIRECT_CLOSE_UNVERIFIED = 7
        private const val DIRECT_INPUT_STORED = 8
        private const val ENTIS_STAGE_ZERO = 9
        private const val ENTIS_STAGE_ONE = 10
        private const val ENTIS_STAGE_TWO = 11
        private const val GPU_ERROR = -2
        private const val BRIDGE_ERROR = -6
        private const val DEADLINE_MS = 25_000L
        private val nextSession = AtomicLong(0)
        private val nextReceipt = AtomicLong(0)

        // A single process-wide ordered sequence, not a per-session counter.
        // A failed delivery is observable as a gap at the next actual receipt.
        @Synchronized
        private fun record(level: Int, payload: String) {
            val sequence = nextReceipt.incrementAndGet()
            check(sequence > 0) { "Generated receipt sequence exhausted" }
            Log.println(level, TAG, "seq=$sequence $payload")
        }
        private val processPoisoned = AtomicBoolean(false)
    }

    private enum class Engine { DEMO, ETHORNELL, ENTIS }
    private enum class Phase { START_NATIVE, WAITING, DRAWING, READY, RETIRING, CLOSING }
    private enum class Action { CONFIRM, RESIZE, PAUSE, RESUME }
    private data class Extent(val width: Int, val height: Int) {
        val positive: Boolean get() = width > 0 && height > 0
    }
    private class Reply(private var result: MethodChannel.Result?) {
        val pending: Boolean get() = result != null
        fun success(value: Any = true) {
            val r = result; result = null
            try { r?.success(value) } catch (_: RuntimeException) { record(Log.WARN, "reply_delivery_failed") }
        }
        fun error(code: String, message: String) {
            val r = result; result = null
            try { r?.error(code, message, null) } catch (_: RuntimeException) { record(Log.WARN, "reply_delivery_failed") }
        }
    }
    private data class Control(val action: Action, val reply: Reply)
    private class Active(val id: Long, val bridge: NativeGeneratedBridge, val engine: Engine, val extentAtStart: Extent, val start: Reply) {
        val thread = HandlerThread("urgal-generated-owner-$id").apply { start() }
        val owner = Handler(thread.looper)
        var phase = Phase.START_NATIVE
        var nativeStarted = false
        var producer: TextureRegistry.SurfaceProducer? = null
        var extent = extentAtStart
        var producerExtent: Extent? = null
        var epoch = 0L
        var epochActive = false
        var available = false
        var changingProducer = false
        var forceSurface = false
        var retryScheduled = false
        var retries = 0
        var replacements = 0
        var followups = 0
        var directStored = false
        var entisStage = 0
        var closing = false
        var poisoned = false
        var control: Control? = null
        var close: Reply? = null
        var watchdog = 0L
    }

    private val main = Handler(Looper.getMainLooper())
    private var registry: TextureRegistry? = null
    private var channel: MethodChannel? = null
    private var active: Active? = null
    private var hostResumed = false
    private var hostFocused = false
    private var dartPaused = false

    private fun assertMain() = check(Looper.myLooper() == Looper.getMainLooper())
    private fun live(a: Active) = active === a
    private fun eligible(a: Active) = live(a) && !a.closing && !a.poisoned && hostResumed && hostFocused && !dartPaused && a.available && a.extent.positive

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        assertMain()
        check(registry == null)
        registry = binding.textureRegistry
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        assertMain()
        // Invalidate admission synchronously before the texture registry can be
        // destroyed. Native refs survive only until the owner's actual drain.
        hostResumed = false
        hostFocused = false
        val a = active
        if (a != null) {
            if (a.engine != Engine.DEMO && a.control?.action == Action.CONFIRM) {
                poison(a, "direct_input_interrupted", "Engine detached during direct input")
            }
            a.start.error("cancelled", "Engine detached")
            a.control?.reply?.error("cancelled", "Engine detached")
            a.control = null
            a.close?.error("cancelled", "Engine detached")
            a.close = null
            requestClose(a, "detach")
            try { a.producer?.setCallback(null) }
            catch (_: RuntimeException) { poison(a, "surface_callback", "Producer callback removal failed") }
        }
        channel?.setMethodCallHandler(null)
        channel = null
        registry = null
    }

    fun onHostResumed(value: Boolean) {
        assertMain(); hostResumed = value; reconcileHost()
    }
    fun onHostFocused(value: Boolean) {
        assertMain(); hostFocused = value; reconcileHost()
    }
    private fun reconcileHost() {
        val a = active ?: return
        if (!hostResumed || !hostFocused || dartPaused) {
            cancelVisualControl(a, "suspended", "Host is suspended")
            retire(a)
        } else {
            maybeDraw(a)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        assertMain()
        val args = call.arguments as? Map<*, *>
        if (call.method == "start") {
            val size = extent(args, setOf("width", "height", "engine"), false)
            val engine = when (args?.get("engine")) {
                "demo" -> Engine.DEMO
                "ethornell" -> Engine.ETHORNELL
                "entis" -> Engine.ENTIS
                else -> null
            }
            if (size == null || engine == null) return result.error("invalid", "Invalid engine or extent", null)
            start(engine, size, Reply(result))
            return
        }
        if (call.method !in setOf("confirm", "resize", "pause", "resume", "close")) {
            result.notImplemented(); return
        }
        val keys = if (call.method == "resize") setOf("sessionId", "width", "height") else setOf("sessionId")
        if (args == null || args.keys != keys) return result.error("invalid", "Invalid command arguments", null)
        val id = integer(args["sessionId"])
        val a = active
        if (a == null || id != a.id) return result.error("stale", "No matching session", null)
        val reply = Reply(result)
        if (call.method == "close") {
            if (a.close != null || a.closing) return reply.error("busy", "Close already pending")
            a.close = reply
            requestClose(a)
            return
        }
        if (a.closing || a.poisoned) return reply.error("failed", "Session unavailable")
        if (a.start.pending) return reply.error("busy", "Session is not ready")
        when (call.method) {
            "confirm" -> {
                if (a.engine == Engine.ETHORNELL && a.directStored) return reply.error("already_stored", "Generated input already stored")
                if (a.engine == Engine.ENTIS && a.entisStage >= 2) return reply.error("end_of_fixture", "Generated Entis advances complete")
                if (a.phase != Phase.READY || a.control != null || !eligible(a)) return reply.error("busy", "Not ready")
                a.control = Control(Action.CONFIRM, reply)
                a.retries = 0
                a.replacements = 0; a.followups = 0
                arm(a)
                draw(a, true)
            }
            "resize" -> {
                val size = extent(args, keys, true) ?: return reply.error("invalid", "Invalid extent")
                // A new accepted extent can queue behind an already-retiring
                // old target. Never change the actual producer before its ack.
                if (a.control != null || a.phase == Phase.START_NATIVE) return reply.error("busy", "Another command is pending")
                if (a.extent == size && a.phase == Phase.READY && eligible(a)) return reply.success()
                a.extent = size
                a.control = Control(Action.RESIZE, reply)
                a.retries = 0; a.replacements = 0; a.followups = 0
                arm(a)
                retire(a)
            }
            "pause" -> {
                dartPaused = true
                cancelVisualControl(a, "suspended", "Session paused")
                if (a.poisoned) { reply.error("failed", "Direct input interrupted"); retire(a); return }
                if (a.control?.action == Action.PAUSE) return reply.error("busy", "Pause already pending")
                a.control = Control(Action.PAUSE, reply)
                arm(a)
                retire(a)
            }
            "resume" -> {
                if (a.control != null) return reply.error("busy", "Another command is pending")
                dartPaused = false
                if (a.phase == Phase.READY && eligible(a)) return reply.success()
                a.control = Control(Action.RESUME, reply)
                a.retries = 0; a.replacements = 0; a.followups = 0
                arm(a)
                maybeDraw(a)
            }
        }
    }

    private fun integer(value: Any?): Long? = when (value) { is Int -> value.toLong(); is Long -> value; else -> null }
    private fun extent(args: Map<*, *>?, keys: Set<String>, zeroAllowed: Boolean): Extent? {
        if (args == null || args.keys != keys) return null
        val width = integer(args["width"]) ?: return null
        val height = integer(args["height"]) ?: return null
        val min = if (zeroAllowed) 0L else 1L
        if (width !in min..4096L || height !in min..4096L) return null
        return Extent(width.toInt(), height.toInt())
    }

    private fun start(engine: Engine, size: Extent, reply: Reply) {
        if (registry == null || processPoisoned.get()) return reply.error("failed", "Native owner unavailable")
        if (active != null) return reply.error("busy", "A session is already active")
        val id = nextSession.incrementAndGet()
        if (id <= 0) { processPoisoned.set(true); return reply.error("failed", "Session IDs exhausted") }
        val bridge = try { NativeGeneratedBridge() } catch (_: LinkageError) { return reply.error("native_unavailable", "Native library unavailable") }
        dartPaused = false
        val a = try { Active(id, bridge, engine, size, reply) } catch (_: RuntimeException) {
            processPoisoned.set(true)
            return reply.error("owner", "Native owner thread unavailable")
        }
        active = a
        arm(a)
        postOwner(a, {
            when (a.engine) {
                Engine.DEMO -> a.bridge.nativeStart(a.id)
                Engine.ETHORNELL -> a.bridge.nativeStartEthornell(a.id)
                Engine.ENTIS -> a.bridge.nativeStartEntis(a.id)
            }
        }) { status ->
            if (status != OK) {
                // Start failure never grants an owner slot. Panic/quarantine
                // cannot be retried in this process; nativeClose is not called.
                if (status != GPU_ERROR || a.poisoned) processPoisoned.set(true)
                a.start.error("native_start", "Native start status $status")
                a.control?.reply?.error("native_start", "Native start failed")
                a.close?.error("native_start", "Native start failed")
                disarm(a); active = null; a.thread.quitSafely()
                return@postOwner
            }
            a.nativeStarted = true
            a.phase = Phase.WAITING
            if (a.closing) { closeNative(a); return@postOwner }
            val ownerRegistry = registry ?: run { requestClose(a); return@postOwner }
            try {
                val p = ownerRegistry.createSurfaceProducer()
                a.producer = p
                p.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
                    override fun onSurfaceAvailable() {
                        assertMain()
                        if (!live(a) || a.closing) return
                        a.available = true
                        if (!a.changingProducer) maybeDraw(a)
                    }
                    override fun onSurfaceCleanup() {
                        assertMain()
                        if (!live(a)) return
                        a.available = false
                        // A synchronous callback from our own setSize/forced
                        // replacement cannot cancel the command that already
                        // drained its old epoch. No new epoch exists yet.
                        if (a.changingProducer && !a.epochActive) return
                        cancelVisualControl(a, "surface_lost", "Surface invalidated")
                        // This synchronous native barrier prevents new admission
                        // before Flutter can destroy its Java Surface.
                        retire(a, "cleanup")
                    }
                })
                configureProducer(a)
                maybeDraw(a)
            } catch (_: RuntimeException) { fail(a, "surface", "Surface producer failed") }
        }
    }

    private fun configureProducer(a: Active) {
        val p = a.producer ?: return
        if (!a.extent.positive || a.producerExtent == a.extent && !a.forceSurface) return
        check(!a.epochActive && a.phase != Phase.RETIRING && a.phase != Phase.DRAWING)
        a.changingProducer = true
        try {
            p.setSize(a.extent.width, a.extent.height)
            if (a.forceSurface) p.getForcedNewSurface()
            a.forceSurface = false
            a.producerExtent = a.extent
            a.available = true
        } finally { a.changingProducer = false }
    }

    private fun maybeDraw(a: Active) {
        if (!live(a) || a.phase != Phase.WAITING || a.retryScheduled || a.changingProducer || a.closing || a.poisoned) return
        if (a.producer == null) return
        if (!a.extent.positive) { completeSuspended(a); return }
        if (!hostResumed || !hostFocused || dartPaused) return
        try { configureProducer(a) } catch (_: RuntimeException) { fail(a, "surface", "Surface configuration failed"); return }
        if (!eligible(a)) return
        draw(a, false)
    }

    private fun draw(a: Active, confirm: Boolean) {
        if (!eligible(a) || a.phase == Phase.DRAWING || a.phase == Phase.RETIRING || a.phase == Phase.CLOSING) return
        val p = a.producer ?: return
        val surface = try { p.surface } catch (_: RuntimeException) { fail(a, "surface", "Surface unavailable"); return }
        if (!surface.isValid) { fail(a, "surface", "Producer returned invalid surface"); return }
        if (!a.epochActive) {
            if (a.epoch == Long.MAX_VALUE) { fail(a, "epoch", "Surface epochs exhausted"); return }
            a.epoch++
            a.epochActive = true
        }
        val epoch = a.epoch
        val extent = a.extent
        a.phase = Phase.DRAWING
        arm(a)
        postOwner(a, { a.bridge.nativeDraw(surface, a.id, epoch, extent.width, extent.height, confirm) }) { status ->
            // Surface cleanup may have overtaken this completion on main.
            if (!a.epochActive || a.epoch != epoch || a.phase != Phase.DRAWING) return@postOwner
            when (status) {
                OK -> {
                    if (a.engine == Engine.ENTIS) {
                        fail(a, "entis_missing_stage", "Entis frame has no actual stage receipt")
                        return@postOwner
                    }
                    if (a.engine == Engine.ETHORNELL && (confirm || a.control?.action == Action.CONFIRM)) {
                        fail(a, "direct_missing_store", "Direct input has no actual store receipt")
                        return@postOwner
                    }
                    a.phase = Phase.READY
                    a.retries = 0; a.replacements = 0; a.followups = 0
                    record(Log.INFO, "PRESENTED session=${a.id} epoch=$epoch confirm=${if (confirm) 1 else 0} width=${extent.width} height=${extent.height}")
                    if (a.start.pending) record(Log.INFO, "READY session=${a.id} epoch=$epoch texture=${p.id()}")
                    a.start.success(mapOf("sessionId" to a.id, "textureId" to p.id()))
                    a.control?.reply?.success(); a.control = null
                    disarm(a)
                }
                DIRECT_FOLLOWUP -> {
                    if (a.engine != Engine.ETHORNELL || a.directStored ||
                        (!a.start.pending && a.control?.action != Action.CONFIRM) ||
                        ++a.followups > 8) {
                        fail(a, "direct_followup", "Unexpected or exhausted direct followup")
                        return@postOwner
                    }
                    // A real frame was presented, but authored readiness/store
                    // is still pending. Never resolve or replay the input edge.
                    record(Log.INFO, "PRESENTED session=${a.id} epoch=$epoch confirm=0 width=${extent.width} height=${extent.height}")
                    a.phase = Phase.WAITING
                    a.retryScheduled = true
                    main.postDelayed({
                        if (live(a) && a.epochActive && a.epoch == epoch && a.phase == Phase.WAITING && a.retryScheduled) {
                            a.retryScheduled = false
                            if (eligible(a)) draw(a, false)
                        }
                    }, 16)
                }
                DIRECT_INPUT_STORED -> {
                    val control = a.control
                    if (a.engine != Engine.ETHORNELL || a.start.pending || a.directStored || control == null || control.action != Action.CONFIRM) {
                        fail(a, "direct_unexpected_store", "No matching direct input owner")
                        return@postOwner
                    }
                    a.directStored = true
                    a.phase = Phase.READY
                    a.retries = 0; a.replacements = 0; a.followups = 0
                    record(Log.INFO, "PRESENTED session=${a.id} epoch=$epoch confirm=1 width=${extent.width} height=${extent.height}")
                    record(Log.INFO, "STORED session=${a.id} epoch=$epoch")
                    control.reply.success(); a.control = null
                    disarm(a)
                }
                ENTIS_STAGE_ZERO, ENTIS_STAGE_ONE, ENTIS_STAGE_TWO -> {
                    val stage = status - ENTIS_STAGE_ZERO
                    val control = a.control
                    val expected = a.entisStage + if (confirm) 1 else 0
                    if (a.engine != Engine.ENTIS || stage != expected ||
                        (confirm && (a.start.pending || control?.action != Action.CONFIRM)) ||
                        (!confirm && control?.action == Action.CONFIRM)) {
                        fail(a, "entis_stage_mismatch", "Entis stage has no matching actual frame owner")
                        return@postOwner
                    }
                    a.entisStage = stage
                    a.phase = Phase.READY
                    a.retries = 0; a.replacements = 0; a.followups = 0
                    record(Log.INFO, "PRESENTED session=${a.id} epoch=$epoch confirm=${if (confirm) 1 else 0} width=${extent.width} height=${extent.height}")
                    record(Log.INFO, "ENTIS_STAGE session=${a.id} epoch=$epoch stage=$stage revision=${stage + 1}")
                    if (a.start.pending) record(Log.INFO, "READY session=${a.id} epoch=$epoch texture=${p.id()}")
                    a.start.success(mapOf("sessionId" to a.id, "textureId" to p.id()))
                    control?.reply?.success(); a.control = null
                    disarm(a)
                }
                RETRY -> {
                    if (++a.retries > 2) { fail(a, "native_retry", "Native present retry exhausted"); return@postOwner }
                    a.phase = Phase.WAITING
                    a.retryScheduled = true
                    main.postDelayed({
                        if (live(a) && a.epochActive && a.epoch == epoch && a.phase == Phase.WAITING && a.retryScheduled) {
                            a.retryScheduled = false
                            if (eligible(a)) draw(a, confirm)
                        }
                    }, 16)
                }
                REPLACE -> {
                    if (++a.replacements > 2) { fail(a, "native_replace", "Surface replacement exhausted"); return@postOwner }
                    // Never replay an input edge across epochs. The replacement
                    // presents a fresh unconfirmed generated frame.
                    if (confirm || a.engine != Engine.DEMO && a.control?.action == Action.CONFIRM) cancelVisualControl(a, "surface_replaced", "Input cancelled by replacement")
                    a.forceSurface = true
                    retire(a)
                }
                STALE -> fail(a, "native_stale", "Live surface unexpectedly stale")
                else -> fail(a, "native_draw", "Native draw status $status")
            }
        }
    }

    private fun cancelVisualControl(a: Active, code: String, message: String) {
        // An interrupted direct input may already have mutated the upstream
        // game. Do not advertise a recoverable second input or next epoch.
        if (a.engine != Engine.DEMO && a.control?.action == Action.CONFIRM) {
            poison(a, "direct_input_interrupted", message)
            return
        }
        if (a.control?.action != Action.PAUSE) { a.control?.reply?.error(code, message); a.control = null }
    }

    private fun invalidate(a: Active, epoch: Long, source: String, phase: Phase): Boolean {
        val platform = source == "cleanup" || source == "detach"
        val start = SystemClock.elapsedRealtime()
        val status = nativeStatus { a.bridge.nativeInvalidate(a.id, epoch, platform) }
        if (status == OK) return true
        val elapsed = SystemClock.elapsedRealtime() - start
        val base = when (status) {
            in -109..-100 -> 100
            in -209..-200 -> 200
            else -> 0
        }
        val reason = when (base) {
            100 -> "deadline"
            200 -> "poisoned_guard"
            else -> "admission"
        }
        val gpuPhase = if (base == 0) 0 else -status - base
        val diagnostic = "native_invalidate session=${a.id} epoch=$epoch source=$source phase=$phase status=$status reason=$reason gpu_phase=$gpuPhase elapsed_ms=$elapsed"
        poison(a, "native_invalidate", "Native invalidate status $status", diagnostic)
        return false
    }

    private fun retire(a: Active, source: String = "app") {
        if (!live(a) || a.phase == Phase.START_NATIVE || a.phase == Phase.CLOSING) return
        if (a.phase == Phase.RETIRING) {
            // A real platform cleanup can overtake an app retirement before
            // the owner has exited its operation. Upgrade the same watermark
            // to the synchronous barrier without duplicating the receipt.
            if (source == "cleanup" || source == "detach") invalidate(a, a.epoch, source, a.phase)
            return
        }
        a.retryScheduled = false
        if (!a.epochActive) {
            a.phase = Phase.WAITING
            if (a.closing) closeNative(a) else { completeSuspended(a); maybeDraw(a) }
            return
        }
        val epoch = a.epoch
        val priorPhase = a.phase
        a.epochActive = false
        a.phase = Phase.RETIRING
        arm(a)
        if (invalidate(a, epoch, source, priorPhase)) record(Log.INFO, "INVALIDATED session=${a.id} epoch=$epoch")
        // NativeInvalidate is only admission. Even a timeout must attempt
        // owner cleanup. Direct status5 proves target retirement but
        // prohibits replacement; the remaining owner must still be closed.
        postOwner(a, { a.bridge.nativeRetire(a.id, epoch) }) { retired ->
            val directPoisoned = a.engine != Engine.DEMO && retired == DIRECT_RETIRED_POISONED
            if (retired != OK && !directPoisoned) { poison(a, "native_retire", "Native retire status $retired"); return@postOwner }
            record(Log.INFO, "RETIRED session=${a.id} epoch=$epoch")
            if (directPoisoned) poison(a, "direct_retire_poisoned", "Direct target retired after interrupted play")
            a.phase = Phase.WAITING
            if (a.closing || a.poisoned) closeNative(a)
            else {
                completeSuspended(a)
                if (!a.start.pending && a.control == null) disarm(a)
                maybeDraw(a)
            }
        }
    }

    private fun completeSuspended(a: Active) {
        if (a.phase != Phase.WAITING || a.epochActive) return
        val c = a.control ?: return
        if (c.action == Action.PAUSE || c.action == Action.RESIZE && !a.extent.positive) {
            c.reply.success(); a.control = null; disarm(a)
        }
    }

    private fun requestClose(a: Active, source: String = "app") {
        if (!live(a)) return
        if (a.engine != Engine.DEMO && a.control?.action == Action.CONFIRM) {
            poison(a, "direct_input_interrupted", "Session closed during direct input")
        }
        a.closing = true
        a.start.error("cancelled", "Session closing")
        a.control?.reply?.error("cancelled", "Session closing"); a.control = null
        arm(a)
        if (a.phase == Phase.START_NATIVE || a.phase == Phase.CLOSING) return
        retire(a, source)
    }

    private fun closeNative(a: Active) {
        check(a.nativeStarted && !a.epochActive && a.phase != Phase.RETIRING)
        if (a.phase == Phase.CLOSING) return
        a.phase = Phase.CLOSING
        arm(a)
        postOwner(a, { a.bridge.nativeClose(a.id) }) { status ->
            val directDropped = (a.engine == Engine.ETHORNELL && status in setOf(DIRECT_CLOSED_POISONED, DIRECT_CLOSE_UNVERIFIED)) ||
                (a.engine == Engine.ENTIS && status == DIRECT_CLOSED_POISONED)
            if (status != OK && !directDropped) { poison(a, "native_close", "Native close status $status"); return@postOwner }
            if (directDropped) poison(a, "direct_close_unverified", "Direct owner dropped with unverified play/close")
            // Actual owner close is the proof; never release the producer or
            // stop its thread on earlier invalidate/retire failures.
            try { a.producer?.setCallback(null); a.producer?.release() }
            catch (_: RuntimeException) { poison(a, "surface_release", "Producer release failed") }
            a.producer = null
            if (!a.poisoned) a.close?.success()
            disarm(a); active = null; a.thread.quitSafely()
            // Keep CLOSED the terminal receipt, after any reply-delivery warning.
            record(Log.INFO, "CLOSED session=${a.id} clean=${if (a.poisoned) 0 else 1}")
        }
    }

    private fun poison(a: Active, code: String, message: String, diagnostic: String = code) {
        a.poisoned = true; a.closing = true; processPoisoned.set(true)
        a.start.error(code, message); a.control?.reply?.error(code, message); a.control = null
        a.close?.error(code, message); a.close = null
        record(Log.ERROR, diagnostic)
    }
    private fun fail(a: Active, code: String, message: String) {
        if (!live(a)) return
        poison(a, code, message)
        if (a.phase != Phase.START_NATIVE && a.phase != Phase.RETIRING && a.phase != Phase.CLOSING) retire(a)
    }
    private fun arm(a: Active) {
        val generation = ++a.watchdog
        main.postDelayed({ if (live(a) && a.watchdog == generation) fail(a, "timeout", "Native session deadline exceeded") }, DEADLINE_MS)
    }
    private fun disarm(a: Active) { a.watchdog++ }
    private fun nativeStatus(action: () -> Int): Int = try { action() } catch (_: RuntimeException) { BRIDGE_ERROR } catch (_: LinkageError) { BRIDGE_ERROR }
    private fun postOwner(a: Active, action: () -> Int, finished: (Int) -> Unit) {
        if (!a.owner.post { val status = nativeStatus(action); main.post { if (live(a)) finished(status) } }) {
            poison(a, "owner", "Native owner thread unavailable")
        }
    }
}
