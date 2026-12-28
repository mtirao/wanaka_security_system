package com.mtirao.wanakasecurity.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.Podcasts
import androidx.compose.material.icons.rounded.Sensors
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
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
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.mtirao.wanakasecurity.core.CreateSensorRequest
import com.mtirao.wanakasecurity.core.SensorDto
import com.mtirao.wanakasecurity.core.SensorStatus
import com.mtirao.wanakasecurity.core.SensorType
import com.mtirao.wanakasecurity.core.UpdateSensorRequest
import com.mtirao.wanakasecurity.state.AppUiState
import com.mtirao.wanakasecurity.state.AppViewModel
import com.mtirao.wanakasecurity.ui.components.BrandButton
import com.mtirao.wanakasecurity.ui.components.ErrorBanner
import com.mtirao.wanakasecurity.ui.components.FieldErrorText
import com.mtirao.wanakasecurity.ui.components.SectionCard
import com.mtirao.wanakasecurity.ui.components.SensorTypeGrid
import com.mtirao.wanakasecurity.ui.components.SheetHeader
import com.mtirao.wanakasecurity.ui.components.SheetSectionCard
import com.mtirao.wanakasecurity.ui.components.SheetSwitchCard
import com.mtirao.wanakasecurity.ui.components.StatusPill
import com.mtirao.wanakasecurity.ui.components.sensorStatusTint
import com.mtirao.wanakasecurity.ui.components.sensorTypeIcon
import com.mtirao.wanakasecurity.ui.theme.BrandEmerald
import com.mtirao.wanakasecurity.ui.theme.BrandSky
import com.mtirao.wanakasecurity.ui.theme.StatusRed
import com.mtirao.wanakasecurity.ui.theme.tabular
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SensorsScreen(
    vm: AppViewModel,
    state: AppUiState,
    menuButton: (@Composable () -> Unit)? = null
) {
    val clipboard = LocalClipboardManager.current
    var typeFilter by remember { mutableStateOf<SensorType?>(null) }
    var showNewSensor by remember { mutableStateOf(false) }
    var editingSensor by remember { mutableStateOf<SensorDto?>(null) }
    var sensorToDelete by remember { mutableStateOf<SensorDto?>(null) }

    val filtered = remember(state.sensors, typeFilter) {
        if (typeFilter == null) state.sensors else state.sensors.filter { it.type == typeFilter }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Sensors", fontWeight = FontWeight.SemiBold) },
                navigationIcon = { menuButton?.invoke() }
            )
        },
        floatingActionButton = {
            if (state.canOperate) {
                FloatingActionButton(
                    onClick = { showNewSensor = true },
                    containerColor = BrandEmerald,
                    contentColor = Color.White
                ) {
                    Icon(Icons.Rounded.Add, contentDescription = "Add Sensor")
                }
            }
        }
    ) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            state.bannerMessage?.let { msg ->
                item {
                    ErrorBanner(message = msg, isSuccess = state.bannerIsSuccess, onDismiss = { vm.clearBanner() })
                }
            }

            // 3-Hour ESP32-C6 Auto Configuration Card
            if (state.canOperate || state.dashboard?.discovery?.active == true) {
                item {
                    val disc = state.dashboard?.discovery
                    SectionCard {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            Icon(Icons.Rounded.Podcasts, contentDescription = null, tint = BrandSky)
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = if (disc?.active == true) "Discovery Window Open (3h)" else "ESP32-C6 Auto Configuration",
                                    style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold)
                                )
                                Text(
                                    text = if (disc?.active == true) {
                                        "Sensors can register over MQTT info using this requestId."
                                    } else {
                                        "Broadcast MQTT discover so ESP32-C6 & Zigbee sensors self-register."
                                    },
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }

                        val activeReqId = disc?.requestId
                        if (disc?.active == true && activeReqId != null) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Text(
                                    text = activeReqId,
                                    style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace),
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.weight(1f)
                                )
                                IconButton(
                                    onClick = {
                                        clipboard.setText(AnnotatedString(activeReqId))
                                        vm.showBanner("Copied discovery requestId.", isSuccess = true)
                                    },
                                    modifier = Modifier.size(32.dp)
                                ) {
                                    Icon(Icons.Rounded.ContentCopy, contentDescription = "Copy", modifier = Modifier.size(16.dp))
                                }
                            }
                        }

                        if (state.canOperate) {
                            BrandButton(
                                text = if (disc?.active == true) "Re-Broadcast Discovery" else "Start Auto Configuration",
                                tint = BrandSky,
                                leadingIcon = Icons.Rounded.Podcasts,
                                onClick = { vm.startAutoConfigure() }
                            )
                        }
                    }
                }
            }

            // Sensor Type Filter Chips
            item {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    FilterChip(
                        selected = typeFilter == null,
                        onClick = { typeFilter = null },
                        label = { Text("All (${state.sensors.size})", style = MaterialTheme.typography.labelMedium.tabular()) }
                    )
                    SensorType.entries.forEach { kind ->
                        val count = state.sensors.count { it.type == kind }
                        FilterChip(
                            selected = typeFilter == kind,
                            onClick = { typeFilter = kind },
                            label = { Text("${kind.displayName} ($count)", style = MaterialTheme.typography.labelMedium.tabular()) }
                        )
                    }
                }
            }

            // Sensor List
            if (filtered.isEmpty()) {
                item {
                    SectionCard {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 20.dp, horizontal = 12.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.Sensors,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.size(40.dp)
                            )
                            Text(
                                text = if (state.sensors.isEmpty()) "No Sensors" else "No Matching Sensors",
                                style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold),
                                textAlign = TextAlign.Center
                            )
                            Text(
                                text = if (state.sensors.isEmpty()) {
                                    "Tap Start Auto Configuration to discover ESP32-C6 / Zigbee sensors over MQTT, or add one manually."
                                } else {
                                    "No sensors match the selected type filter."
                                },
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                textAlign = TextAlign.Center
                            )
                            if (state.canOperate) {
                                BrandButton(
                                    text = "Add Sensor",
                                    leadingIcon = Icons.Rounded.Add,
                                    modifier = Modifier.widthIn(max = 240.dp),
                                    onClick = { showNewSensor = true }
                                )
                            }
                        }
                    }
                }
            } else {
                items(filtered, key = { it.id }) { sensor ->
                    val statusTint = sensorStatusTint(sensor.status)
                    val zoneNames = state.zones.filter { it.id in sensor.zoneIds }.map { it.name }
                    SectionCard(
                        modifier = Modifier.clickable(enabled = state.canOperate) {
                            editingSensor = sensor
                        }
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            Icon(sensorTypeIcon(sensor.type), contentDescription = null, tint = statusTint, modifier = Modifier.size(24.dp))
                            Column(modifier = Modifier.weight(1f)) {
                                Text(sensor.displayName, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold))
                                Text(
                                    "${sensor.type.displayName} · ${sensor.location}",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            StatusPill(sensor.status.displayName, statusTint)
                            if (state.canOperate) {
                                IconButton(onClick = { sensorToDelete = sensor }, modifier = Modifier.size(32.dp)) {
                                    Icon(Icons.Rounded.Delete, contentDescription = "Delete", tint = StatusRed.copy(alpha = 0.8f), modifier = Modifier.size(18.dp))
                                }
                            }
                        }

                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            if (sensor.armStay) StatusPill("STAY", BrandEmerald)
                            if (sensor.armAway) StatusPill("AWAY", BrandSky)
                            if (zoneNames.isNotEmpty()) {
                                Text(
                                    zoneNames.joinToString(", "),
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.weight(1f)
                                )
                            } else {
                                Text("", modifier = Modifier.weight(1f))
                            }
                            Text(
                                sensor.sensorId.take(8),
                                style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace),
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                }
            }
        }
    }

    if (showNewSensor) {
        SensorEditorSheet(vm = vm, state = state, editing = null, onDismiss = { showNewSensor = false })
    }

    editingSensor?.let { s ->
        SensorEditorSheet(vm = vm, state = state, editing = s, onDismiss = { editingSensor = null })
    }

    sensorToDelete?.let { s ->
        AlertDialog(
            onDismissRequest = { sensorToDelete = null },
            title = { Text("Delete \"${s.displayName}\"?") },
            text = { Text("This removes the sensor and its zone assignments from your hub.") },
            confirmButton = {
                TextButton(onClick = {
                    vm.deleteSensor(s.id)
                    sensorToDelete = null
                }) { Text("Delete", color = StatusRed, fontWeight = FontWeight.SemiBold) }
            },
            dismissButton = {
                TextButton(onClick = { sensorToDelete = null }) { Text("Cancel") }
            }
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SensorEditorSheet(
    vm: AppViewModel,
    state: AppUiState,
    editing: SensorDto?,
    onDismiss: () -> Unit
) {
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var sensorType by remember(editing) { mutableStateOf(editing?.type ?: SensorType.DOOR) }
    var name by remember(editing) { mutableStateOf(editing?.name.orEmpty()) }
    var location by remember(editing) { mutableStateOf(editing?.location.orEmpty()) }
    var hardwareUuid by remember(editing) { mutableStateOf("") }
    var status by remember(editing) { mutableStateOf(editing?.status ?: SensorStatus.ACTIVE) }
    var armStay by remember(editing) { mutableStateOf(editing?.armStay ?: true) }
    var armAway by remember(editing) { mutableStateOf(editing?.armAway ?: true) }
    var selectedZones by remember(editing) { mutableStateOf(setOf<String>()) }
    var isSaving by remember { mutableStateOf(false) }
    var locationError by remember { mutableStateOf<String?>(null) }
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
                icon = Icons.Rounded.Sensors,
                title = if (editing == null) "New Sensor" else "Edit Sensor",
                subtitle = if (editing == null) "Register an ESP32-C6 or Zigbee sensor manually." else "HW ID: ${editing.sensorId.take(18)}…",
                onDismiss = onDismiss,
                dismissEnabled = !isSaving
            )

            serverError?.let { ErrorBanner(message = it, onDismiss = { serverError = null }) }

            SensorTypeGrid(
                selected = sensorType,
                onSelect = { next ->
                    sensorType = next
                    if (editing == null) {
                        armStay = next.defaultArmStay
                    }
                }
            )

            SheetSectionCard {
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it },
                    label = { Text("Name (Optional)") },
                    placeholder = { Text("e.g. Front Door Contact") },
                    singleLine = true,
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = location,
                    onValueChange = {
                        location = it
                        locationError = null
                    },
                    label = { Text("Location") },
                    placeholder = { Text("e.g. Front Entrance") },
                    singleLine = true,
                    isError = locationError != null,
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth()
                )
                locationError?.let { FieldErrorText(it) }

                if (editing == null) {
                    OutlinedTextField(
                        value = hardwareUuid,
                        onValueChange = { hardwareUuid = it },
                        label = { Text("Physical Hardware UUID (Optional)") },
                        placeholder = { Text("Auto-generated if empty") },
                        singleLine = true,
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.fillMaxWidth()
                    )
                }

                Text("Status", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    SensorStatus.entries.forEach { st ->
                        FilterChip(
                            selected = status == st,
                            onClick = { status = st },
                            label = { Text(st.displayName) }
                        )
                    }
                }
            }

            SheetSwitchCard(
                title = "Arm in STAY Mode",
                subtitle = "Perimeter doors, windows, smoke & sirens typically arm in STAY.",
                checked = armStay,
                onCheckedChange = { armStay = it }
            )
            SheetSwitchCard(
                title = "Arm in AWAY Mode",
                subtitle = "Monitor this sensor when nobody is home.",
                checked = armAway,
                onCheckedChange = { armAway = it }
            )

            if (editing == null && state.zones.isNotEmpty()) {
                Text("Assign to Zones (Optional)", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                state.zones.forEach { zone ->
                    val selected = zone.id in selectedZones
                    SelectableRowCard(
                        title = zone.name,
                        subtitle = zone.state.displayName,
                        icon = Icons.Rounded.GridView,
                        selected = selected,
                        onClick = {
                            selectedZones = if (selected) selectedZones - zone.id else selectedZones + zone.id
                        }
                    )
                }
            }

            BrandButton(
                text = if (editing == null) "Register Sensor" else "Save Changes",
                isLoading = isSaving,
                enabled = location.isNotBlank(),
                onClick = {
                    val trimmedLoc = location.trim()
                    if (trimmedLoc.isEmpty()) {
                        locationError = "Location is required"
                        return@BrandButton
                    }
                    scope.launch {
                        isSaving = true
                        serverError = null
                        try {
                            if (editing == null) {
                                vm.createSensor(
                                    CreateSensorRequest(
                                        sensorId = hardwareUuid.trim().ifBlank { null },
                                        name = name.trim().ifBlank { null },
                                        type = sensorType,
                                        location = trimmedLoc,
                                        status = status,
                                        armStay = armStay,
                                        armAway = armAway,
                                        zoneIds = selectedZones.toList()
                                    )
                                )
                            } else {
                                vm.updateSensor(
                                    editing.id,
                                    UpdateSensorRequest(
                                        name = name.trim(),
                                        location = trimmedLoc,
                                        type = sensorType,
                                        status = status,
                                        armStay = armStay,
                                        armAway = armAway
                                    )
                                )
                            }
                            onDismiss()
                        } catch (e: Exception) {
                            serverError = e.message ?: "Failed to save sensor"
                        } finally {
                            isSaving = false
                        }
                    }
                }
            )
        }
    }
}
