package com.shinsaikou.reader.viewer

import com.shinsaikou.domain.manga.model.ReadingMode
import com.shinsaikou.domain.preferences.TappingInvertMode

/** What a tap on a part of the page does. [LEFT] and [RIGHT] turn by the screen, not by reading order. */
enum class TapAction { MENU, PREV, NEXT, LEFT, RIGHT }

/** A part of the page, its edges as shares of the page's width and height. */
data class TapZone(val left: Float, val top: Float, val right: Float, val bottom: Float, val action: TapAction) {

    operator fun contains(point: Pair<Float, Float>): Boolean =
        point.first >= left && point.first < right && point.second >= top && point.second < bottom

    fun inverted(mode: TappingInvertMode): TapZone {
        val horizontal = mode == TappingInvertMode.HORIZONTAL || mode == TappingInvertMode.BOTH
        val vertical = mode == TappingInvertMode.VERTICAL || mode == TappingInvertMode.BOTH
        return copy(
            left = if (horizontal) 1f - right else left,
            right = if (horizontal) 1f - left else right,
            top = if (vertical) 1f - bottom else top,
            bottom = if (vertical) 1f - top else bottom,
        )
    }
}

/**
 * The tap layouts, a tap outside every zone being the menu's. P is previous, N next, M the menu, and
 * for [RIGHT_AND_LEFT] L and R the two sides of the screen.
 */
enum class TapLayout(val zones: List<TapZone>) {
    /**
     * ```
     * P P P
     * P M N
     * N N N
     * ```
     */
    L_SHAPED(
        listOf(
            TapZone(0f, 0.33f, 0.33f, 0.66f, TapAction.PREV),
            TapZone(0f, 0f, 1f, 0.33f, TapAction.PREV),
            TapZone(0.66f, 0.33f, 1f, 0.66f, TapAction.NEXT),
            TapZone(0f, 0.66f, 1f, 1f, TapAction.NEXT),
        ),
    ),

    /**
     * ```
     * M M M
     * P N N
     * P N N
     * ```
     */
    KINDLISH(
        listOf(
            TapZone(0.33f, 0.33f, 1f, 1f, TapAction.NEXT),
            TapZone(0f, 0.33f, 0.33f, 1f, TapAction.PREV),
        ),
    ),

    /**
     * ```
     * N M N
     * N M N
     * N P N
     * ```
     */
    EDGE(
        listOf(
            TapZone(0f, 0f, 0.33f, 1f, TapAction.NEXT),
            TapZone(0.33f, 0.66f, 0.66f, 1f, TapAction.PREV),
            TapZone(0.66f, 0f, 1f, 1f, TapAction.NEXT),
        ),
    ),

    /**
     * ```
     * L M R
     * L M R
     * L M R
     * ```
     */
    RIGHT_AND_LEFT(
        listOf(
            TapZone(0f, 0f, 0.33f, 1f, TapAction.LEFT),
            TapZone(0.66f, 0f, 1f, 1f, TapAction.RIGHT),
        ),
    ),

    /** Every tap opens the menu. */
    DISABLED(emptyList()),
    ;

    /** The action of a tap at ([x], [y]), both shares of the page's size, with the zones mirrored by [invert]. */
    fun actionAt(x: Float, y: Float, invert: TappingInvertMode): TapAction =
        zones.firstOrNull { (x to y) in it.inverted(invert) }?.action ?: TapAction.MENU

    companion object {
        /**
         * The layout for the stored setting [value]. 0, the default, is the two sides for the
         * horizontal paged modes and the L for the vertical ones.
         */
        fun of(value: Int, mode: ReadingMode): TapLayout = when (value) {
            1 -> L_SHAPED
            2 -> KINDLISH
            3 -> EDGE
            4 -> RIGHT_AND_LEFT
            5 -> DISABLED
            else -> if (mode == ReadingMode.VERTICAL || mode.isWebtoon) L_SHAPED else RIGHT_AND_LEFT
        }
    }
}
