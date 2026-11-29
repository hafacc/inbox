package cc.hafa.screenshots

import java.lang.invoke.MethodHandle
import java.lang.invoke.MethodHandles
import java.lang.invoke.MethodType
import java.time.Instant
import org.junit.runners.model.FrameworkMethod
import org.robolectric.RobolectricTestRunner
import org.robolectric.internal.bytecode.InstrumentationConfiguration
import org.robolectric.internal.bytecode.Interceptor
import org.robolectric.internal.bytecode.MethodRef
import org.robolectric.internal.bytecode.MethodSignature
import org.robolectric.util.Function

/**
 * The clock the store screenshots are drawn at: Thursday, November 12, 2026, 09:41 in New York, moving on
 * in real time from when the tests start. It sits outside `cc.hafa.inbox`, whose reads of the time it answers.
 */
object DemoClock {
    /** The moment the tests start at, epoch milliseconds. */
    const val START = 1_794_494_460_000L

    private val startedAt = System.nanoTime()

    /** Now, epoch milliseconds. */
    @JvmStatic
    fun currentTimeMillis(): Long = START + (System.nanoTime() - startedAt) / NANOS_PER_MILLI

    /** Now, as an instant. */
    @JvmStatic
    fun now(): Instant = Instant.ofEpochMilli(currentTimeMillis())

    private const val NANOS_PER_MILLI = 1_000_000L
}

/** Sends the app's System.currentTimeMillis() and Instant.now() to [DemoClock]; Robolectric makes its own copy. */
class DemoClockInterceptor : Interceptor(MethodRef(System::class.java, "currentTimeMillis"), MethodRef(Instant::class.java, "now")) {
    override fun handle(signature: MethodSignature): Function<Any?, Any?> = Function { _, _, _ ->
        if (signature.methodName == "now") DemoClock.now() else DemoClock.currentTimeMillis()
    }

    override fun getMethodHandle(methodName: String, type: MethodType): MethodHandle {
        val lookup = MethodHandles.lookup()
        return when {
            methodName == "now" && type.parameterCount() == 0 -> lookup.findStatic(DemoClock::class.java, "now", type)
            methodName == "now" -> lookup.findStatic(Instant::class.java, "now", type)
            else -> lookup.findStatic(DemoClock::class.java, "currentTimeMillis", type)
        }
    }
}

/** Robolectric with the app's code (`cc.hafa.inbox`) reading the time from [DemoClock]. */
class DemoClockRunner(testClass: Class<*>) : RobolectricTestRunner(testClass) {
    override fun findInterceptors(): Collection<Interceptor> = super.findInterceptors() + DemoClockInterceptor()

    override fun createClassLoaderConfig(method: FrameworkMethod): InstrumentationConfiguration =
        InstrumentationConfiguration.Builder(super.createClassLoaderConfig(method)).addInstrumentedPackage("cc.hafa.inbox").build()
}
