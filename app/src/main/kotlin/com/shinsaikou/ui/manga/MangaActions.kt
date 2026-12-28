package com.shinsaikou.ui.manga

import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Done
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.outlined.FavoriteBorder
import androidx.compose.material.icons.outlined.HourglassEmpty
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.shinsaikou.i18n.R
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource

/**
 * The entry's actions under its header, an icon over its name in equal columns: the library, the
 * update interval, tracking and the source's page. One in use is in the primary colour: the heart
 * while the entry is in the library, the hourglass while the owner chose the interval, tracking
 * while a signed-in tracker has the entry.
 */
@Composable
internal fun MangaActions(
    state: MangaDetailViewModel.State.Success,
    onToggleFavorite: () -> Unit,
    onEditCategories: () -> Unit,
    onUpdateInterval: () -> Unit,
    onTracking: () -> Unit,
    onOpenInWebView: () -> Unit,
) {
    val favorite = state.manga.favorite
    Row(modifier = Modifier.fillMaxWidth()) {
        MangaAction(
            icon = if (favorite) Icons.Filled.Favorite else Icons.Outlined.FavoriteBorder,
            label = stringResource(if (favorite) R.string.in_library else R.string.action_add_to_library),
            active = favorite,
            onClickLabel = if (favorite) stringResource(R.string.action_remove_from_library) else null,
            onLongClickLabel = stringResource(R.string.action_edit_categories),
            onLongClick = onEditCategories.takeIf { favorite },
            onClick = onToggleFavorite,
        )
        MangaAction(
            icon = Icons.Outlined.HourglassEmpty,
            label = updateCadenceCaption(state.updateCadence),
            description = updateCadenceLabel(state.updateCadence),
            active = state.updateCadence is UpdateCadence.Custom,
            onClickLabel = stringResource(R.string.update_interval_title),
            onClick = onUpdateInterval,
        )
        if (state.tracking.offered) {
            val count = state.tracking.count
            MangaAction(
                icon = if (count > 0) Icons.Filled.Done else Icons.Outlined.Sync,
                label = if (count > 0) {
                    pluralStringResource(R.plurals.num_trackers, count, count)
                } else {
                    stringResource(R.string.manga_tracking)
                },
                active = count > 0,
                modifier = Modifier.testTag(MANGA_TRACKING_TAG),
                onClick = onTracking,
            )
        }
        if (state.webViewUrl != null) {
            MangaAction(
                icon = Icons.Outlined.Public,
                label = stringResource(R.string.manga_web_view),
                description = stringResource(R.string.action_open_in_web_view),
                onClick = onOpenInWebView,
            )
        }
    }
}

/** One column of [MangaActions]. A screen reader says [description] where [label] is too short to stand alone. */
@Composable
private fun RowScope.MangaAction(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    description: String? = null,
    active: Boolean = false,
    onClickLabel: String? = null,
    onLongClickLabel: String? = null,
    onLongClick: (() -> Unit)? = null,
) {
    val color = if (active) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
    Column(
        modifier = modifier
            .weight(1f)
            .clip(MaterialTheme.shapes.small)
            .combinedClickable(
                role = Role.Button,
                onClickLabel = onClickLabel,
                onLongClickLabel = onLongClickLabel.takeIf { onLongClick != null },
                onLongClick = onLongClick,
                onClick = onClick,
            )
            .heightIn(min = 56.dp)
            .padding(horizontal = 4.dp, vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Icon(icon, contentDescription = null, tint = color)
        Text(
            text = label,
            modifier = if (description == null) {
                Modifier
            } else {
                Modifier.clearAndSetSemantics { contentDescription = description }
            },
            style = MaterialTheme.typography.bodySmall,
            color = color,
            textAlign = TextAlign.Center,
        )
    }
}
