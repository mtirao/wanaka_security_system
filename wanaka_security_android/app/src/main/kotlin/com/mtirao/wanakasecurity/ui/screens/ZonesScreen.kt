package com.mtirao.wanakasecurity.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.automirrored.rounded.DirectionsWalk
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.mtirao.wanakasecurity.core.CreateZoneRequest
import com.mtirao.wanakasecurity.core.UpdateZoneRequest
import com.mtirao.wanakasecurity.core.ZoneDto
import com.mtirao.wanakasecurity.core.ZoneState
import com.mtirao.wanakasecurity.state.AppUiState
import com.mtirao.wanakasecurity.state.AppViewModel
import com.mtirao.wanakasecurity.ui.components.BrandButton
import com.mtirao.wanakasecurity.ui.components.ErrorBanner
import com.mtirao.wanakasecurity.ui.components.FieldErrorText
import com.mtirao.wanakasecurity.ui.components.SectionCard
import com.mtirao.wanakasecurity.ui.components.SheetHeader
import com.mtirao.wanakasecurity.ui.components.SheetSwitchCard
import com.mtirao.wanakasecurity.ui.components.StatusPill
import com.mtirao.wanakasecurity.ui.components.sensorTypeIcon
import com.mtirao.wanakasecurity.ui.theme.BrandEmerald
import com.mtirao.wanakasecurity.ui.theme.BrandSky
import com.mtirao.wanakasecurity.ui.theme.StatusRed
import com.mtirao.wanakasecurity.ui.theme.tabular
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ZonesScreen(
    vm: AppViewModel,
    state: AppUiState,
    menuButton: (@Composable () -> Unit)? = null
) {
    var showNewZone by remember { mutableStateOf(false) }
    var editingZone by remember { mutableStateOf<ZoneDto?>(null) }
    var zoneToDelete by remember { mutableStateOf<ZoneDto?>(null) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Zones", fontWeight = FontWeight.SemiBold) },
                navigationIcon = { menuButton?.invoke() }
            )
        },
        floatingActionButton = {
            if (state.canOperate) {
                FloatingActionButton(
                    onClick = { showNewZone = true },
                    containerColor = BrandEmerald,
                    contentColor = Color.White
                ) {
                    Icon(Icons.Rounded.Add, contentDescription = "Add Zone")
                }
            }
        }
    ) { padding ->
        if (state.zones.isEmpty()) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
                    .padding(24.dp),
                contentAlignment = Alignment.Center
            ) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Icon(
                        Icons.Rounded.GridView,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(44.dp)
                    )
                    Text("No Zones Yet", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold), textAlign = TextAlign.Center)
                    Text(
                        "Group perimeter and interior sensors into zones for STAY and AWAY presets.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center
                    )
                    if (state.canOperate) {
                        BrandButton(
                            text = "Add Zone",
                            leadingIcon = Icons.Rounded.Add,
                            modifier = Modifier.widthIn(max = 240.dp),
                            onClick = { showNewZone = true }
                        )
                    }
                }
            }
        } else {
            LazyColumn(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding),
                contentPadding = PaddingValues(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                items(state.zones, key = { it.id }) { zone ->
                    val linked = state.sensors.filter { it.id in zone.sensorIds }
                    SectionCard(
                        modifier = Modifier.clickable(enabled = state.canOperate) {
                            editingZone = zone
                        }
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(zone.name, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold))
                                Text(
                                    "${linked.size} sensor${if (linked.size == 1) "" else "s"}",
                                    style = MaterialTheme.typography.bodySmall.tabular(),
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            StatusPill(
                                text = zone.state.displayName,
                                tint = if (zone.state == ZoneState.ENABLED) BrandEmerald else Color(0xFF64748B)
                            )
                            if (state.canOperate) {
                                IconButton(onClick = { zoneToDelete = zone }, modifier = Modifier.size(32.dp)) {
                                    Icon(
                                        Icons.Rounded.Delete,
                                        contentDescription = "Delete Zone",
                                        tint = StatusRed.copy(alpha = 0.8f),
                                        modifier = Modifier.size(18.dp)
                                    )
                                }
                            }
                        }

                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            if (zone.armStay) StatusPill("STAY", BrandEmerald, icon = Icons.Rounded.Home)
                            if (zone.armAway) StatusPill("AWAY", BrandSky, icon = Icons.AutoMirrored.Rounded.DirectionsWalk)
                            if (!zone.armStay && !zone.armAway) {
                                Text(
                                    "Not in STAY/AWAY presets",
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }

                        if (linked.isNotEmpty()) {
                            Text(
                                text = linked.joinToString(" · ") { it.displayName },
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                }
            }
        }
    }

    if (showNewZone) {
        ZoneEditorSheet(
            vm = vm,
            state = state,
            editing = null,
            onDismiss = { showNewZone = false }
        )
    }

    editingZone?.let { z ->
        ZoneEditorSheet(
            vm = vm,
            state = state,
            editing = z,
            onDismiss = { editingZone = null }
        )
    }

    zoneToDelete?.let { z ->
        AlertDialog(
            onDismissRequest = { zoneToDelete = null },
            title = { Text("Delete \"${z.name}\"?") },
            text = { Text("Sensors assigned to this zone will remain registered and become unassigned.") },
            confirmButton = {
                TextButton(onClick = {
                    vm.deleteZone(z.id)
                    zoneToDelete = null
                }) {
                    Text("Delete", color = StatusRed, fontWeight = FontWeight.SemiBold)
                }
            },
            dismissButton = {
                TextButton(onClick = { zoneToDelete = null }) { Text("Cancel") }
            }
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ZoneEditorSheet(
    vm: AppViewModel,
    state: AppUiState,
    editing: ZoneDto?,
    onDismiss: () -> Unit
) {
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var name by remember(editing) { mutableStateOf(editing?.name.orEmpty()) }
    var enabled by remember(editing) { mutableStateOf(editing?.state != ZoneState.DISABLED) }
    var armStay by remember(editing) { mutableStateOf(editing?.armStay ?: false) }
    var armAway by remember(editing) { mutableStateOf(editing?.armAway ?: true) }
    var selectedSensors by remember(editing) { mutableStateOf(editing?.sensorIds?.toSet() ?: emptySet()) }
    var isSaving by remember { mutableStateOf(false) }
    var nameError by remember { mutableStateOf<String?>(null) }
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
                icon = Icons.Rounded.GridView,
                title = if (editing == null) "New Zone" else "Edit Zone",
                subtitle = if (editing == null) "Create a zone and set STAY/AWAY presets." else "Update zone presets and linked sensors.",
                onDismiss = onDismiss,
                dismissEnabled = !isSaving
            )

            serverError?.let { ErrorBanner(message = it, onDismiss = { serverError = null }) }

            OutlinedTextField(
                value = name,
                onValueChange = {
                    name = it
                    nameError = null
                },
                label = { Text("Zone Name") },
                placeholder = { Text("e.g. Perimeter") },
                singleLine = true,
                isError = nameError != null,
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth()
            )
            nameError?.let { FieldErrorText(it) }

            SheetSwitchCard(
                title = "Zone Enabled",
                subtitle = "Disabled zones are excluded from STAY and AWAY arming.",
                checked = enabled,
                onCheckedChange = { enabled = it }
            )
            SheetSwitchCard(
                title = "Include in Arm STAY",
                subtitle = "Arm when people are home (doors & windows).",
                checked = armStay,
                onCheckedChange = { armStay = it }
            )
            SheetSwitchCard(
                title = "Include in Arm AWAY",
                subtitle = "Arm when nobody is home.",
                checked = armAway,
                onCheckedChange = { armAway = it }
            )

            if (editing != null && state.sensors.isNotEmpty()) {
                Text("Assigned Sensors", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                state.sensors.forEach { sensor ->
                    val selected = sensor.id in selectedSensors
                    SelectableRowCard(
                        title = sensor.displayName,
                        subtitle = "${sensor.type.displayName} · ${sensor.location}",
                        icon = sensorTypeIcon(sensor.type),
                        selected = selected,
                        onClick = {
                            selectedSensors = if (selected) selectedSensors - sensor.id else selectedSensors + sensor.id
                        }
                    )
                }
            }

            BrandButton(
                text = if (editing == null) "Create Zone" else "Save Changes",
                isLoading = isSaving,
                enabled = name.isNotBlank(),
                onClick = {
                    val trimmed = name.trim()
                    if (trimmed.isEmpty()) {
                        nameError = "Zone name is required"
                        return@BrandButton
                    }
                    scope.launch {
                        isSaving = true
                        serverError = null
                        val zState = if (enabled) ZoneState.ENABLED else ZoneState.DISABLED
                        try {
                            if (editing == null) {
                                vm.createZone(CreateZoneRequest(trimmed, zState, armStay, armAway))
                            } else {
                                vm.updateZone(
                                    id = editing.id,
                                    req = UpdateZoneRequest(trimmed, zState, armStay, armAway),
                                    desiredSensors = selectedSensors,
                                    currentSensors = editing.sensorIds.toSet()
                                )
                            }
                            onDismiss()
                        } catch (e: Exception) {
                            serverError = e.message ?: "Failed to save zone"
                        } finally {
                            isSaving = false
                        }
                    }
                }
            )
        }
    }
}
