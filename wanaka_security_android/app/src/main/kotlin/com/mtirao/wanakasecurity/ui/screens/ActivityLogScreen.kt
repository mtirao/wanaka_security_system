package com.mtirao.wanakasecurity.ui.screens

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.NotificationsActive
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.mtirao.wanakasecurity.core.MessageType
import com.mtirao.wanakasecurity.core.SensorEventSeverity
import com.mtirao.wanakasecurity.state.AppUiState
import com.mtirao.wanakasecurity.state.AppViewModel
import com.mtirao.wanakasecurity.ui.components.SectionCard
import com.mtirao.wanakasecurity.ui.components.StatusPill
import com.mtirao.wanakasecurity.ui.components.statusAlertTint
import com.mtirao.wanakasecurity.ui.theme.BrandSky
import com.mtirao.wanakasecurity.ui.theme.StatusOrange
import com.mtirao.wanakasecurity.ui.theme.StatusRed

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ActivityLogScreen(
    vm: AppViewModel,
    state: AppUiState,
    menuButton: (@Composable () -> Unit)? = null
) {
    var selectedTab by remember { mutableIntStateOf(0) }
    var messageFilter by remember { mutableStateOf<MessageType?>(null) }

    LaunchedEffect(messageFilter) {
        vm.loadActivityLog(messageFilter)
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Activity", fontWeight = FontWeight.SemiBold) },
                navigationIcon = { menuButton?.invoke() },
                actions = {
                    if (selectedTab == 0 && state.canOperate && state.dashboard?.activeEvents?.isNotEmpty() == true) {
                        TextButton(onClick = { vm.clearAllEvents() }) {
                            Text("Clear All", fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            )
        }
    ) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            item {
                val tabs = listOf("Sensor Notices", "System Log")
                SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                    tabs.forEachIndexed { idx, title ->
                        SegmentedButton(
                            selected = selectedTab == idx,
                            onClick = { selectedTab = idx },
                            shape = SegmentedButtonDefaults.itemShape(index = idx, count = tabs.size),
                            label = { Text(title) }
                        )
                    }
                }
            }

            if (selectedTab == 0) {
                if (state.sensorEvents.isEmpty()) {
                    item {
                        SectionCard {
                            Text("No sensor notices recorded yet.", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                } else {
                    items(state.sensorEvents, key = { it.id }) { ev ->
                        val tint = statusAlertTint(ev.severity == SensorEventSeverity.CRITICAL)
                        SectionCard(modifier = Modifier.alpha(if (ev.acknowledged) 0.72f else 1f)) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp)
                            ) {
                                Text(ev.sensorName, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold))
                                StatusPill(ev.eventTopic.displayName, tint)
                                if (ev.sirenFired) {
                                    StatusPill("Siren", StatusRed, icon = Icons.Rounded.NotificationsActive)
                                }
                                Text("", modifier = Modifier.weight(1f))
                                if (ev.acknowledged) {
                                    Text("Ack", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                            Text(ev.content, style = MaterialTheme.typography.bodyMedium)
                            Text(
                                listOfNotNull(ev.sensorLocation.ifBlank { null }, ev.createdAt.take(19).replace('T', ' '))
                                    .joinToString(" · "),
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            if (!ev.acknowledged && state.canOperate) {
                                OutlinedButton(
                                    onClick = { vm.acknowledgeEvent(ev.id) },
                                    shape = RoundedCornerShape(10.dp)
                                ) {
                                    Text("Acknowledge")
                                }
                            }
                        }
                    }
                }
            } else {
                item {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        FilterChip(
                            selected = messageFilter == null,
                            onClick = { messageFilter = null },
                            label = { Text("All") }
                        )
                        MessageType.entries.forEach { t ->
                            FilterChip(
                                selected = messageFilter == t,
                                onClick = { messageFilter = t },
                                label = { Text(t.displayName) }
                            )
                        }
                    }
                }
                if (state.auditMessages.isEmpty()) {
                    item {
                        SectionCard {
                            Text("No audit messages found.", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                } else {
                    items(state.auditMessages, key = { it.messageId ?: "${it.messageDate}-${it.messageContent.hashCode()}" }) { msg ->
                        val tint = when (msg.messageType) {
                            MessageType.ALERT, MessageType.ERROR -> StatusRed
                            MessageType.WARN -> StatusOrange
                            MessageType.INFO -> BrandSky
                        }
                        SectionCard {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                StatusPill(msg.messageType.displayName, tint)
                                Text("", modifier = Modifier.weight(1f))
                                Text(
                                    msg.createdAt?.take(19)?.replace('T', ' ').orEmpty(),
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            Text(msg.messageContent, style = MaterialTheme.typography.bodyMedium)
                        }
                    }
                }
            }
        }
    }
}
