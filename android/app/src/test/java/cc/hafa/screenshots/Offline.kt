package cc.hafa.screenshots

import android.content.Context
import cc.hafa.inbox.InboxApplication
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.firestore.remote.GrpcCallProvider
import com.google.firebase.firestore.util.Supplier
import io.grpc.ManagedChannelBuilder
import io.grpc.NameResolver
import io.grpc.NameResolverProvider
import io.grpc.NameResolverRegistry
import java.net.URI
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.annotation.RealObject
import org.robolectric.shadows.ShadowApplication
import org.robolectric.util.reflector.Direct
import org.robolectric.util.reflector.ForType
import org.robolectric.util.reflector.Reflector.reflector

/** The made-up Firebase project every Firebase instance in the screenshots belongs to. */
const val DEMO_PROJECT = "demo-inbox"

/** Options for a Firebase app in [DEMO_PROJECT]. */
val DEMO_OPTIONS: FirebaseOptions = FirebaseOptions.Builder()
    .setApiKey("demo-api-key")
    .setApplicationId("1:1:android:1")
    .setProjectId(DEMO_PROJECT)
    .build()

/**
 * The real [InboxApplication], started with Firebase cut off from the network: its default Firebase app is set up
 * first, in [DEMO_PROJECT], so the app's own start leaves it as is and never sets up the real project.
 */
@Implements(value = InboxApplication::class, isInAndroidSdk = false)
class OfflineApplication : ShadowApplication() {
    @RealObject
    private lateinit var app: InboxApplication

    /** Cut Firebase off, then start the app as it would. */
    @Implementation
    fun onCreate() {
        // FCM's own switch, as FirebaseMessaging.isAutoInitEnabled = false keeps it, read when a Firebase app starts.
        app.getSharedPreferences("com.google.firebase.messaging", Context.MODE_PRIVATE)
            .edit().putBoolean("auto_init", false).commit()
        // Firestore opens its channel as soon as it starts, even with its network disabled; this one never resolves
        // an address, so it never connects.
        registerOfflineScheme()
        GrpcCallProvider::class.java.getDeclaredField("overrideChannelBuilderSupplier").apply { isAccessible = true }
            .set(null, Supplier<ManagedChannelBuilder<*>> { ManagedChannelBuilder.forTarget("$OFFLINE:///firestore") })
        if (FirebaseApp.getApps(app).none { it.name == FirebaseApp.DEFAULT_APP_NAME }) {
            FirebaseApp.initializeApp(app, DEMO_OPTIONS)
        }
        reflector(Start::class.java, app).onCreate()
    }

    @ForType(InboxApplication::class)
    private interface Start {
        @Direct
        fun onCreate()
    }

    private companion object {
        const val OFFLINE = "offline"

        var registered = false

        fun registerOfflineScheme() {
            if (registered) return
            registered = true
            NameResolverRegistry.getDefaultRegistry().register(
                object : NameResolverProvider() {
                    override fun isAvailable() = true

                    override fun priority() = 5

                    override fun getDefaultScheme() = OFFLINE

                    override fun newNameResolver(targetUri: URI, args: NameResolver.Args): NameResolver? =
                        if (targetUri.scheme != OFFLINE) {
                            null
                        } else {
                            object : NameResolver() {
                                override fun getServiceAuthority() = OFFLINE

                                override fun start(listener: Listener2) = Unit

                                override fun shutdown() = Unit
                            }
                        }
                },
            )
        }
    }
}
