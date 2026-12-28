package com.shinsaikou.reader.viewer

import com.shinsaikou.domain.manga.model.ReadingMode
import com.shinsaikou.domain.preferences.TappingInvertMode
import com.shinsaikou.domain.preferences.TappingInvertMode.BOTH
import com.shinsaikou.domain.preferences.TappingInvertMode.HORIZONTAL
import com.shinsaikou.domain.preferences.TappingInvertMode.NONE
import com.shinsaikou.domain.preferences.TappingInvertMode.VERTICAL
import io.kotest.matchers.shouldBe
import kotlin.test.Test

class TapZonesTest {

    /** The nine parts of the screen, row by row, by the first letter of what a tap there does. */
    private fun grid(layout: TapLayout, invert: TappingInvertMode = NONE): String =
        listOf(0.1f, 0.5f, 0.9f).joinToString(" ") { y ->
            listOf(0.1f, 0.5f, 0.9f).joinToString("") { x -> layout.actionAt(x, y, invert).name.take(1) }
        }

    @Test
    fun `each layout matches its picture`() {
        grid(TapLayout.L_SHAPED) shouldBe "PPP PMN NNN"
        grid(TapLayout.KINDLISH) shouldBe "MMM PNN PNN"
        grid(TapLayout.EDGE) shouldBe "NMN NMN NPN"
        grid(TapLayout.RIGHT_AND_LEFT) shouldBe "LMR LMR LMR"
        grid(TapLayout.DISABLED) shouldBe "MMM MMM MMM"
    }

    @Test
    fun `inverting mirrors the zones`() {
        grid(TapLayout.L_SHAPED, HORIZONTAL) shouldBe "PPP NMP NNN"
        grid(TapLayout.L_SHAPED, VERTICAL) shouldBe "NNN PMN PPP"
        grid(TapLayout.L_SHAPED, BOTH) shouldBe "NNN NMP PPP"
        grid(TapLayout.RIGHT_AND_LEFT, HORIZONTAL) shouldBe "RML RML RML"
    }

    @Test
    fun `the default follows the reading mode`() {
        TapLayout.of(0, ReadingMode.RIGHT_TO_LEFT) shouldBe TapLayout.RIGHT_AND_LEFT
        TapLayout.of(0, ReadingMode.VERTICAL) shouldBe TapLayout.L_SHAPED
        TapLayout.of(0, ReadingMode.WEBTOON) shouldBe TapLayout.L_SHAPED
        TapLayout.of(3, ReadingMode.WEBTOON) shouldBe TapLayout.EDGE
        TapLayout.of(5, ReadingMode.LEFT_TO_RIGHT) shouldBe TapLayout.DISABLED
    }
}
