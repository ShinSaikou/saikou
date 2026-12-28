// Vendored from upstream v0.20.4: app/src/main/java/eu/kanade/tachiyomi/ui/reader/viewer/navigation/LNavigation.kt (modified: yes)
package eu.kanade.tachiyomi.ui.reader.viewer.navigation

import com.shinsaikou.reader.viewer.TapLayout
import eu.kanade.tachiyomi.ui.reader.viewer.ViewerNavigation

/**
 * Visualization of default state without any inversion
 * +---+---+---+
 * | P | P | P |   P: Previous
 * +---+---+---+
 * | P | M | N |   M: Menu
 * +---+---+---+
 * | N | N | N |   N: Next
 * +---+---+---+
 */
open class LNavigation : ViewerNavigation() {

    override var regionList: List<Region> = regionsOf(TapLayout.L_SHAPED)
}
