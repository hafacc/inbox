package cc.hafa.inbox.data

import android.util.Log
import cc.hafa.inbox.core.todo.Tags
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.SetOptions
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

private const val TAG = "TagRecordStore"

/**
 * when the user last typed or applied each tag or label, at `users/{uid}/meta/tagUses`, for
 * ranking tag suggestions; the same as web's TagRecordStore. Each use is written at once as a
 * merge, so devices recording at once keep both. Main-thread only.
 */
class TagRecordStore(
    private val firestore: FirebaseFirestore,
    private val uid: String,
) {
    private val state = MutableStateFlow<Map<String, Long>>(emptyMap())

    /** the record by tag key, epoch milliseconds, this device's own uses shown before Firestore confirms them. */
    val record: StateFlow<Map<String, Long>> = state

    private fun document() = firestore.collection("users").document(uid).collection("meta").document("tagUses")

    private val listener = FirestoreListener<DocumentSnapshot>("tagUses", { document().addSnapshotListener(it) }) { snapshot ->
        state.value = read(snapshot?.get("uses"))
    }

    /** start following the record. */
    fun start() = listener.start()

    /** follow again after a listener error. */
    fun reattach() = listener.reattach()

    /** stop following. */
    fun stop() = listener.stop()

    /** record that the user typed or applied the tags or labels [names] (as tags or label names) now. */
    fun use(names: List<String>) {
        val change = Tags.record(state.value, names)
        if (change.set.isEmpty()) return
        val now = System.currentTimeMillis()
        state.value = Tags.withRecord(state.value, change, now)
        val uses = change.drop.associateWith<String, Any> { FieldValue.delete() } + change.set.associateWith { now }
        document().set(mapOf("uses" to uses), SetOptions.merge())
            .addOnFailureListener { Log.w(TAG, "tag use write failed", it) }
    }

    private fun read(uses: Any?): Map<String, Long> =
        (uses as? Map<*, *>).orEmpty().entries
            .mapNotNull { (key, time) -> (key as? String)?.let { name -> (time as? Number)?.let { name to it.toLong() } } }
            .toMap()
}
