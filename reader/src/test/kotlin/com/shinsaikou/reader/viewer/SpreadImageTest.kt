package com.shinsaikou.reader.viewer

import com.shinsaikou.reader.pipeline.ImageFormat
import com.shinsaikou.reader.pipeline.PageRoute
import com.shinsaikou.reader.pipeline.TargetSize
import eu.kanade.tachiyomi.ui.reader.model.ReaderPage
import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

/** The pairing itself is tested in :core:reader; this is what draws a pair. */
class SpreadImageTest {

    @Test
    fun `a page found animated after it was paired goes alone before anything decodes it`() {
        val animated = ReaderPage(1).apply {
            route = PageRoute.Animated(ImageFormat.GIF, 400, 600)
            stream = { error("an animated page is never decoded for a spread") }
        }
        val still = ReaderPage(2).apply { route = PageRoute.Region(ImageFormat.JPEG, 800, 1200) }

        SpreadImage.draw(listOf(animated, still), cropBorders = false, TargetSize(1080, 1920, 4_000_000L)) shouldBe
            SpreadImage.Result.Alone(animated)
    }
}
