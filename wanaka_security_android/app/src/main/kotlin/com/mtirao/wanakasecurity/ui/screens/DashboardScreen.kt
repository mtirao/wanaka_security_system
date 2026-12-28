package com.mtirao.wanakasecurity.ui.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.automirrored.rounded.DirectionsWalk
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.GppBad
import androidx.compose.material.icons.rounded.GppGood
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.LockOpen
import androidx.compose.material.icons.rounded.NotificationsActive
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Sensors
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.mtirao.wanakasecurity.core.ArmStatusResponse
import com.mtirao.wanakasecurity.core.DashboardResponse
import com.mtirao.wanakasecurity.core.RealtimeConnectionState
import com.mtirao.wanakasecurity.core.SensorEventDto
import com.mtirao.wanakasecurity.core.SensorEventSeverity
import com.mtirao.wanakasecurity.core.SensorStatus
import com.mtirao.wanakasecurity.state.AppUiState
import com.mtirao.wanakasecurity.state.AppViewModel
import com.mtirao.wanakasecurity.ui.components.BrandButton
import com.mtirao.wanakasecurity.ui.components.ErrorBanner
import com.mtirao.wanakasecurity.ui.components.SectionCard
import com.mtirao.wanakasecurity.ui.components.SheetHeader
import com.mtirao.wanakasecurity.ui.components.StatusPill
import com.mtirao.wanakasecurity.ui.components.formatDurationShort
import com.mtirao.wanakasecurity.ui.components.sensorStatusTint
import com.mtirao.wanakasecurity.ui.components.sensorTypeIcon
import com.mtirao.wanakasecurity.ui.components.statusAlertTint
import com.mtirao.wanakasecurity.ui.theme.ArmedGradient
import com.mtirao.wanakasecurity.ui.theme.BrandEmerald
import com.mtirao.wanakasecurity.ui.theme.BrandSky
import com.mtirao.wanakasecurity.ui.theme.CriticalGradient
import com.mtirao.wanakasecurity.ui.theme.DisarmedGradient
import com.mtirao.wanakasecurity.ui.theme.StatusIndigo
import com.mtirao.wanakasecurity.ui.theme.StatusOrange
import com.mtirao.wanakasecurity.ui.theme.StatusRed
import com.mtirao.wanakasecurity.ui.theme.tabular
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DashboardScreen(
    vm: AppViewModel,
    state: AppUiState,
    menuButton: (@Composable () -> Unit)? = null
) {
    var showCustomArmSheet by remember { mutableStateOf(false) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Dashboard", fontWeight = FontWeight.SemiBold) },
                navigationIcon = { menuButton?.invoke() },
                actions = {
                    val (liveLabel, liveColor) = when (state.realtimeState) {
                        RealtimeConnectionState.CONNECTED -> "Live" to BrandEmerald
                        RealtimeConnectionState.CONNECTING -> "Syncing" to StatusOrange
                        RealtimeConnectionState.DISCONNECTED -> "Offline" to Color(0xFF64748B)
                    }
                    StatusPill(text = liveLabel, tint = liveColor)
                    IconButton(onClick = { vm.refreshAll() }, enabled = !state.isRefreshing) {
                        if (state.isRefreshing) {
                            CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                        } else {
                            Icon(Icons.Rounded.Refresh, contentDescription = "Refresh")
                        }
                    }
                }
            )
        }
    ) { padding ->
        val dash = state.dashboard
        if (dash == null) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding),
                contentAlignment = Alignment.Center
            ) {
                if (state.lastError != null) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.padding(24.dp)
                    ) {
                        ErrorBanner(message = state.lastError)
                        BrandButton(text = "Try Again", onClick = { vm.refreshAll() })
                    }
                } else {
                    CircularProgressIndicator()
                }
            }
        } else {
            LazyColumn(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding),
                contentPadding = PaddingValues(16.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                state.bannerMessage?.let { msg ->
                    item {
                        ErrorBanner(
                            message = msg,
                            isSuccess = state.bannerIsSuccess,
                            onDismiss = { vm.clearBanner() }
                        )
                    }
                }

                // Hero Security Status Card
                item { HeroStatusCard(dash) }

                // Live MQTT Arm/Disarm Confirmation Tracker
                if (!dash.armCommand.isIdle) {
                    item {
                        ArmConfirmationCard(
                            cmd = dash.armCommand,
                            onDismiss = { vm.dismissArmBanner() }
                        )
                    }
                }

                // Active Sensor Notices (Red critical + Amber warning)
                if (dash.activeEvents.isNotEmpty()) {
                    item {
                        SectionCard {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Text(
                                    text = "Active Notices (${dash.activeEvents.size})",
                                    style = MaterialTheme.typography.titleMedium.tabular().copy(fontWeight = FontWeight.SemiBold),
                                    modifier = Modifier.weight(1f)
                                )
                                if (state.canOperate) {
                                    TextButton(onClick = { vm.clearAllEvents() }) {
                                        Text("Clear All", fontWeight = FontWeight.SemiBold)
                                    }
                                }
                            }
                            dash.activeEvents.forEach { ev ->
                                ActiveEventRow(
                                    event = ev,
                                    canOperate = state.canOperate,
                                    onAcknowledge = { vm.acknowledgeEvent(ev.id) }
                                )
                            }
                        }
                    }
                }

                // Alarm Controls (Operator / Admin)
                if (state.canOperate) {
                    item {
                        SectionCard {
                            Text(
                                text = "Alarm Controls",
                                style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold)
                            )
                            if (dash.isArmed || dash.sirenActive) {
                                BrandButton(
                                    text = if (dash.sirenActive) "Disarm & Silence Siren" else "Disarm System",
                                    isLoading = state.isArmBusy,
                                    tint = if (dash.sirenActive) StatusRed else StatusOrange,
                                    leadingIcon = Icons.Rounded.LockOpen,
                                    onClick = { vm.disarm() }
                                )
                            }
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(10.dp)
                            ) {
                                ArmPresetTile(
                                    title = "Arm Stay",
                                    subtitle = "${dash.stayPreview.sensorCount} sensors",
                                    icon = Icons.Rounded.Home,
                                    tint = BrandEmerald,
                                    enabled = !state.isArmBusy,
                                    modifier = Modifier.weight(1f),
                                    onClick = { vm.armStay() }
                                )
                                ArmPresetTile(
                                    title = "Arm Away",
                                    subtitle = "${dash.awayPreview.sensorCount} sensors",
                                    icon = Icons.AutoMirrored.Rounded.DirectionsWalk,
                                    tint = BrandSky,
                                    enabled = !state.isArmBusy,
                                    modifier = Modifier.weight(1f),
                                    onClick = { vm.armAway() }
                                )
                                ArmPresetTile(
                                    title = "Custom",
                                    subtitle = "Pick zones",
                                    icon = Icons.Rounded.Tune,
                                    tint = StatusIndigo,
                                    enabled = !state.isArmBusy,
                                    modifier = Modifier.weight(1f),
                                    onClick = { showCustomArmSheet = true }
                                )
                            }
                        }
                    }
                }

                // Currently Monitored Summary
                if (dash.isArmed) {
                    item {
                        SectionCard {
                            Text(
                                text = "Currently Monitored",
                                style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold)
                            )
                            SummaryMetricRow("Armed Zones", dash.armedZones.size.toString())
                            SummaryMetricRow("Armed Sensors", dash.armedSensors.size.toString())
                            dash.armedSensors.take(6).forEach { s ->
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                                ) {
                                    Icon(
                                        sensorTypeIcon(s.type),
                                        contentDescription = null,
                                        tint = BrandEmerald,
                                        modifier = Modifier.size(20.dp)
                                    )
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(s.displayName, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium))
                                        Text(s.location, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                    StatusPill(text = s.status.displayName, tint = sensorStatusTint(s.status))
                                }
                            }
                        }
                    }
                }

                // System Overview
                item {
                    SectionCard {
                        Text(
                            text = "System Overview",
                            style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold)
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("Mosquitto MQTT", style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                            StatusPill(
                                text = if (dash.mqttConnected) "Connected" else "Disconnected",
                                tint = if (dash.mqttConnected) BrandEmerald else StatusOrange
                            )
                        }
                        SummaryMetricRow("Zones", dash.counts.zones.toString())
                        SummaryMetricRow("Sensors", dash.counts.sensors.toString())
                    }
                }
            }
        }
    }

    if (showCustomArmSheet) {
        CustomArmSheet(
            vm = vm,
            state = state,
            onDismiss = { showCustomArmSheet = false }
        )
    }
}

@Composable
private fun HeroStatusCard(dash: DashboardResponse) {
    val isCritical = dash.sirenActive || dash.counts.criticalEvents > 0
    val gradient = when {
        isCritical -> CriticalGradient
        dash.isArmed -> ArmedGradient
        else -> DisarmedGradient
    }
    val heroIcon = when {
        isCritical -> Icons.Rounded.GppBad
        dash.isArmed -> Icons.Rounded.GppGood
        else -> Icons.Rounded.Shield
    }

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(20.dp))
            .background(gradient)
            .padding(18.dp)
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                Box(
                    modifier = Modifier
                        .size(54.dp)
                        .clip(RoundedCornerShape(16.dp))
                        .background(Color.White.copy(alpha = 0.2f)),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(heroIcon, contentDescription = null, tint = Color.White, modifier = Modifier.size(30.dp))
                }
                Column {
                    Text(
                        text = if (dash.sirenActive) "ALARM ACTIVE" else dash.mode.displayName,
                        style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.Bold),
                        color = Color.White
                    )
                    Text(
                        text = if (dash.isArmed) "Monitoring ${dash.armedSensors.size} sensor(s)" else "All sensors standing by",
                        style = MaterialTheme.typography.bodySmall.tabular(),
                        color = Color.White.copy(alpha = 0.85f)
                    )
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                HeroPill(if (dash.mqttConnected) "MQTT Online" else "MQTT Offline")
                if (dash.sirenActive) HeroPill("Siren Firing")
                if (dash.counts.criticalEvents > 0) HeroPill("${dash.counts.criticalEvents} Critical")
                else if (dash.counts.warningEvents > 0) HeroPill("${dash.counts.warningEvents} Warnings")
            }
        }
    }
}

@Composable
private fun HeroPill(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.labelSmall.tabular().copy(fontWeight = FontWeight.SemiBold),
        color = Color.White,
        modifier = Modifier
            .clip(CircleShape)
            .background(Color.White.copy(alpha = 0.20f))
            .padding(horizontal = 10.dp, vertical = 4.dp)
    )
}

@Composable
private fun ArmPresetTile(
    title: String,
    subtitle: String,
    icon: ImageVector,
    tint: Color,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit
) {
    Surface(
        modifier = modifier
            .height(84.dp)
            .clip(RoundedCornerShape(14.dp))
            .clickable(enabled = enabled, onClick = onClick),
        shape = RoundedCornerShape(14.dp),
        color = tint.copy(alpha = 0.11f),
        border = BorderStroke(1.dp, tint.copy(alpha = 0.25f))
    ) {
        Column(
            modifier = Modifier.padding(8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center
        ) {
            Icon(icon, contentDescription = title, tint = tint, modifier = Modifier.size(22.dp))
            Spacer(Modifier.height(4.dp))
            Text(title, style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold))
            Text(
                subtitle,
                style = MaterialTheme.typography.labelSmall.tabular(),
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

@Composable
private fun ArmConfirmationCard(
    cmd: ArmStatusResponse,
    onDismiss: () -> Unit
) {
    SectionCard {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            when {
                cmd.isPending -> CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                cmd.hasErrors -> Icon(Icons.Rounded.Warning, contentDescription = null, tint = StatusRed)
                else -> Icon(Icons.Rounded.CheckCircle, contentDescription = null, tint = BrandEmerald)
            }
            Text(
                text = when {
                    cmd.isPending -> "Waiting for ESP32-C6 ACKs"
                    cmd.hasErrors -> "Completed with Errors"
                    else -> "Confirmed"
                },
                style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                modifier = Modifier.weight(1f)
            )
            if (cmd.confirmedCount != null && cmd.totalCount != null) {
                StatusPill(
                    text = "${cmd.confirmedCount}/${cmd.totalCount}",
                    tint = if (cmd.hasErrors) StatusRed else BrandEmerald
                )
            }
        }

        val summary = cmd.summaryMessage
        val remaining = cmd.remainingSeconds
        if (summary != null) {
            Text(summary, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else if (remaining != null) {
            Text(
                text = "Waiting up to ${formatDurationShort(remaining)} for sensor confirmations…",
                style = MaterialTheme.typography.bodySmall.tabular(),
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }

        cmd.targets?.forEach { target ->
            val (icon, tint) = when (target.status) {
                "CONFIRMED" -> Icons.Rounded.CheckCircle to BrandEmerald
                "FAILED" -> Icons.Rounded.Cancel to StatusRed
                else -> Icons.Rounded.Schedule to StatusOrange
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(16.dp))
                Text(target.name, style = MaterialTheme.typography.bodySmall.copy(fontWeight = FontWeight.Medium), modifier = Modifier.weight(1f))
                Text(target.error ?: target.status, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }

        if (!cmd.isPending) {
            TextButton(onClick = onDismiss) { Text("Dismiss") }
        }
    }
}

@Composable
private fun ActiveEventRow(
    event: SensorEventDto,
    canOperate: Boolean,
    onAcknowledge: () -> Unit
) {
    val isCritical = event.severity == SensorEventSeverity.CRITICAL
    val tint = statusAlertTint(isCritical)
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(12.dp),
        color = tint.copy(alpha = 0.08f),
        border = BorderStroke(1.dp, tint.copy(alpha = 0.25f))
    ) {
        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Text(event.sensorName, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold))
                StatusPill(event.eventTopic.displayName, tint)
                if (event.sirenFired) {
                    StatusPill("Siren", StatusRed, icon = Icons.Rounded.NotificationsActive)
                }
            }
            Text(event.content, style = MaterialTheme.typography.bodySmall)
            if (event.sensorLocation.isNotBlank()) {
                Text(event.sensorLocation, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (canOperate) {
                OutlinedButton(
                    onClick = onAcknowledge,
                    shape = RoundedCornerShape(10.dp),
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp)
                ) {
                    Text("Acknowledge", style = MaterialTheme.typography.labelMedium)
                }
            }
        }
    }
}

@Composable
private fun SummaryMetricRow(label: String, value: String) {
    Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
        Text(
            text = value,
            style = MaterialTheme.typography.bodyMedium.tabular().copy(fontWeight = FontWeight.SemiBold),
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CustomArmSheet(
    vm: AppViewModel,
    state: AppUiState,
    onDismiss: () -> Unit
) {
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var selectedZones by remember { mutableStateOf(setOf<String>()) }
    var selectedSensors by remember { mutableStateOf(setOf<String>()) }
    var isSaving by remember { mutableStateOf(false) }
    var serverError by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(
        onDismissRequest = { if (!isSaving) onDismiss() },
        sheetState = sheetState
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            SheetHeader(
                icon = Icons.Rounded.Tune,
                title = "Custom Arm",
                subtitle = "Select zones and/or individual sensors to arm over MQTT.",
                onDismiss = onDismiss,
                dismissEnabled = !isSaving,
                accentColor = StatusIndigo
            )

            serverError?.let { ErrorBanner(message = it, onDismiss = { serverError = null }) }

            Text("Zones", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            state.zones.forEach { z ->
                val selected = z.id in selectedZones
                SelectableRowCard(
                    title = z.name,
                    subtitle = "${z.sensorIds.size} sensor(s) · ${z.state.displayName}",
                    icon = Icons.Rounded.GridView,
                    selected = selected,
                    onClick = {
                        selectedZones = if (selected) selectedZones - z.id else selectedZones + z.id
                    }
                )
            }

            Text("Active Sensors", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            state.sensors.filter { it.status != SensorStatus.INACTIVE }.forEach { s ->
                val selected = s.id in selectedSensors
                SelectableRowCard(
                    title = s.displayName,
                    subtitle = "${s.type.displayName} · ${s.location}",
                    icon = sensorTypeIcon(s.type),
                    selected = selected,
                    onClick = {
                        selectedSensors = if (selected) selectedSensors - s.id else selectedSensors + s.id
                    }
                )
            }

            BrandButton(
                text = if (isSaving) "Sending MQTT Command…" else "Arm Custom Selection",
                isLoading = isSaving,
                enabled = selectedZones.isNotEmpty() || selectedSensors.isNotEmpty(),
                onClick = {
                    scope.launch {
                        isSaving = true
                        serverError = null
                        try {
                            vm.armCustom(selectedZones.toList(), selectedSensors.toList())
                            onDismiss()
                        } catch (e: Exception) {
                            serverError = e.message ?: "Custom arm failed"
                        } finally {
                            isSaving = false
                        }
                    }
                }
            )
        }
    }
}

@Composable
internal fun SelectableRowCard(
    title: String,
    subtitle: String,
    icon: ImageVector,
    selected: Boolean,
    onClick: () -> Unit
) {
    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .clickable(onClick = onClick),
        shape = RoundedCornerShape(12.dp),
        color = if (selected) BrandEmerald.copy(alpha = 0.11f) else MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.42f),
        border = BorderStroke(
            width = 1.dp,
            color = if (selected) BrandEmerald.copy(alpha = 0.6f) else MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.45f)
        )
    ) {
        Row(
            modifier = Modifier.padding(12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Icon(
                icon,
                contentDescription = null,
                tint = if (selected) BrandEmerald else MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(20.dp)
            )
            Column(modifier = Modifier.weight(1f)) {
                Text(title, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium))
                Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Icon(
                imageVector = if (selected) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked,
                contentDescription = null,
                tint = if (selected) BrandEmerald else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f)
            )
        }
    }
}
