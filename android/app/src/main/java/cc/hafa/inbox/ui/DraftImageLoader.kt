package cc.hafa.inbox.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import cc.hafa.inbox.core.compose.DraftFile
import cc.hafa.inbox.ui.theme.paper
import coil3.compose.AsyncImagePainter
import coil3.compose.rememberAsyncImagePainter
import coil3.request.ImageRequest
import com.mohamedrejeb.richeditor.annotation.ExperimentalRichTextApi
import com.mohamedrejeb.richeditor.model.ImageData
import com.mohamedrejeb.richeditor.model.ImageLoader
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// read no larger than this on its longer side; the field shows it no wider than itself.
private const val INLINE_IMAGE_PX = 2048

/**
 * draws the composer's inline images (`cid:` models) from the draft's [files], whose bytes [read]
 * opens off the main thread; an image whose file isn't in yet shows as a gray box.
 */
@OptIn(ExperimentalRichTextApi::class)
class DraftImageLoader(
    private val files: () -> List<DraftFile>,
    private val read: (DraftFile) -> ByteArray,
) : ImageLoader {
    @Composable
    override fun load(model: Any): ImageData {
        val contentId = (model as? String)?.takeIf { it.startsWith("cid:", ignoreCase = true) }?.substring("cid:".length)
        val file = files().firstOrNull { contentId != null && it.contentId == contentId }
        val context = LocalContext.current
        // draft files are sealed on disk, so the image loader gets the opened bytes.
        val request by produceState<ImageRequest?>(null, file?.id) {
            value = file?.let { found ->
                withContext(Dispatchers.IO) { runCatching { read(found) }.getOrNull() }?.let { bytes ->
                    ImageRequest.Builder(context).data(bytes).size(INLINE_IMAGE_PX).memoryCacheKey("draft-image:${found.id}").build()
                }
            }
        }
        val painter = rememberAsyncImagePainter(request)
        val state by painter.state.collectAsState()
        val shape = RoundedCornerShape(8.dp)
        return ImageData(
            painter = painter,
            contentDescription = file?.filename,
            contentScale = ContentScale.Fit,
            modifier = if (state is AsyncImagePainter.State.Success) Modifier.clip(shape) else Modifier.clip(shape).background(paper.muted),
        )
    }
}
