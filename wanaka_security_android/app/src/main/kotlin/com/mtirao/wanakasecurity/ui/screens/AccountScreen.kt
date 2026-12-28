package com.mtirao.wanakasecurity.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Logout
import androidx.compose.material.icons.rounded.ContactPhone
import androidx.compose.material.icons.rounded.Key
import androidx.compose.material.icons.rounded.People
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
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
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.mtirao.wanakasecurity.core.ProfileDto
import com.mtirao.wanakasecurity.core.RealtimeConnectionState
import com.mtirao.wanakasecurity.state.AppUiState
import com.mtirao.wanakasecurity.state.AppViewModel
import com.mtirao.wanakasecurity.ui.components.BrandButton
import com.mtirao.wanakasecurity.ui.components.ErrorBanner
import com.mtirao.wanakasecurity.ui.components.SecondaryButton
import com.mtirao.wanakasecurity.ui.components.SectionCard
import com.mtirao.wanakasecurity.ui.components.SheetHeader
import com.mtirao.wanakasecurity.ui.components.StatusPill
import com.mtirao.wanakasecurity.ui.theme.BrandEmerald
import com.mtirao.wanakasecurity.ui.theme.BrandGradient
import com.mtirao.wanakasecurity.ui.theme.StatusOrange
import com.mtirao.wanakasecurity.ui.theme.StatusRed
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AccountScreen(
    vm: AppViewModel,
    state: AppUiState,
    showAdminUsersLink: Boolean,
    onOpenUsers: () -> Unit,
    menuButton: (@Composable () -> Unit)? = null
) {
    var showProfileSheet by remember { mutableStateOf(false) }
    var showPasswordSheet by remember { mutableStateOf(false) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Account", fontWeight = FontWeight.SemiBold) },
                navigationIcon = { menuButton?.invoke() }
            )
        }
    ) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            state.currentUser?.let { user ->
                item {
                    SectionCard {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(14.dp)
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(48.dp)
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(BrandGradient),
                                contentAlignment = Alignment.Center
                            ) {
                                Text(
                                    text = user.username.take(1).uppercase(),
                                    style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold),
                                    color = Color.White
                                )
                            }
                            Column(modifier = Modifier.weight(1f)) {
                                Text(user.username, style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold))
                                Text("Role: ${user.role.displayName}", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            StatusPill(user.role.displayName, BrandEmerald)
                        }

                        SecondaryButton(
                            text = if (state.currentProfile == null) "Set Up Contact Profile" else "Edit Contact Profile",
                            leadingIcon = Icons.Rounded.ContactPhone,
                            onClick = { showProfileSheet = true }
                        )
                        SecondaryButton(
                            text = "Change Password",
                            leadingIcon = Icons.Rounded.Key,
                            onClick = { showPasswordSheet = true }
                        )
                    }
                }
            }

            if (showAdminUsersLink) {
                item {
                    SectionCard {
                        Text("Administration", style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold))
                        SecondaryButton(
                            text = "Users & Access",
                            leadingIcon = Icons.Rounded.People,
                            onClick = onOpenUsers
                        )
                    }
                }
            }

            item {
                SectionCard {
                    Text("Hub Connection", style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold))
                    Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text("Server URL", style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                        Text(
                            state.serverUrl,
                            style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace),
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text("Live Stream", style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                        val (label, tint) = when (state.realtimeState) {
                            RealtimeConnectionState.CONNECTED -> "Connected" to BrandEmerald
                            RealtimeConnectionState.CONNECTING -> "Reconnecting…" to StatusOrange
                            RealtimeConnectionState.DISCONNECTED -> "Disconnected" to Color(0xFF64748B)
                        }
                        StatusPill(label, tint)
                    }
                    state.dashboard?.let { dash ->
                        Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            Text("Mosquitto MQTT", style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                            StatusPill(
                                if (dash.mqttConnected) "Connected" else "Disconnected",
                                if (dash.mqttConnected) BrandEmerald else StatusOrange
                            )
                        }
                    }
                }
            }

            item {
                BrandButton(
                    text = "Sign Out & Change Server",
                    tint = StatusRed,
                    leadingIcon = Icons.AutoMirrored.Rounded.Logout,
                    onClick = { vm.signOut() }
                )
            }
        }
    }

    if (showProfileSheet) {
        ProfileEditorSheet(vm = vm, state = state, onDismiss = { showProfileSheet = false })
    }

    if (showPasswordSheet) {
        ChangeOwnPasswordSheet(vm = vm, onDismiss = { showPasswordSheet = false })
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ProfileEditorSheet(
    vm: AppViewModel,
    state: AppUiState,
    onDismiss: () -> Unit
) {
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val initial = state.currentProfile
    var firstName by remember { mutableStateOf(initial?.firstname.orEmpty()) }
    var lastName by remember { mutableStateOf(initial?.lastname.orEmpty()) }
    var email by remember { mutableStateOf(initial?.email.orEmpty()) }
    var cellPhone by remember { mutableStateOf(initial?.cellphone.orEmpty()) }
    var phone by remember { mutableStateOf(initial?.phone.orEmpty()) }
    var address by remember { mutableStateOf(initial?.address.orEmpty()) }
    var city by remember { mutableStateOf(initial?.city.orEmpty()) }
    var isSaving by remember { mutableStateOf(false) }
    var serverError by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(onDismissRequest = { if (!isSaving) onDismiss() }, sheetState = sheetState) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            SheetHeader(
                icon = Icons.Rounded.ContactPhone,
                title = "Contact Profile",
                subtitle = "Keep emergency contact details updated on your hub.",
                onDismiss = onDismiss,
                dismissEnabled = !isSaving
            )
            serverError?.let { ErrorBanner(message = it, onDismiss = { serverError = null }) }

            OutlinedTextField(value = firstName, onValueChange = { firstName = it }, label = { Text("First Name") }, singleLine = true, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth())
            OutlinedTextField(value = lastName, onValueChange = { lastName = it }, label = { Text("Last Name") }, singleLine = true, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth())
            OutlinedTextField(value = email, onValueChange = { email = it }, label = { Text("Email") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email), shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth())
            OutlinedTextField(value = cellPhone, onValueChange = { cellPhone = it }, label = { Text("Mobile Phone") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone), shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth())
            OutlinedTextField(value = phone, onValueChange = { phone = it }, label = { Text("Home Phone (Optional)") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone), shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth())
            OutlinedTextField(value = address, onValueChange = { address = it }, label = { Text("Address (Optional)") }, singleLine = true, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth())
            OutlinedTextField(value = city, onValueChange = { city = it }, label = { Text("City (Optional)") }, singleLine = true, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth())

            BrandButton(
                text = "Save Profile",
                isLoading = isSaving,
                enabled = firstName.isNotBlank() && lastName.isNotBlank() && email.isNotBlank() && cellPhone.isNotBlank(),
                onClick = {
                    scope.launch {
                        isSaving = true
                        serverError = null
                        try {
                            vm.saveProfile(
                                ProfileDto(
                                    cellphone = cellPhone.trim(),
                                    email = email.trim(),
                                    firstname = firstName.trim(),
                                    lastname = lastName.trim(),
                                    phone = phone.trim(),
                                    gender = initial?.gender.orEmpty(),
                                    address = address.trim(),
                                    city = city.trim(),
                                    profileid = state.currentUser?.id
                                )
                            )
                            onDismiss()
                        } catch (e: Exception) {
                            serverError = e.message ?: "Failed to save profile"
                        } finally {
                            isSaving = false
                        }
                    }
                }
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ChangeOwnPasswordSheet(vm: AppViewModel, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var currentPassword by remember { mutableStateOf("") }
    var newPassword by remember { mutableStateOf("") }
    var isSaving by remember { mutableStateOf(false) }
    var serverError by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(onDismissRequest = { if (!isSaving) onDismiss() }, sheetState = sheetState) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            SheetHeader(
                icon = Icons.Rounded.Key,
                title = "Change Password",
                subtitle = "Update your Wanaka Security password.",
                onDismiss = onDismiss,
                dismissEnabled = !isSaving
            )
            serverError?.let { ErrorBanner(message = it, onDismiss = { serverError = null }) }

            OutlinedTextField(
                value = currentPassword,
                onValueChange = { currentPassword = it },
                label = { Text("Current Password") },
                singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth()
            )
            OutlinedTextField(
                value = newPassword,
                onValueChange = { newPassword = it },
                label = { Text("New Password (min 6 chars)") },
                singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth()
            )
            BrandButton(
                text = "Update Password",
                isLoading = isSaving,
                enabled = currentPassword.isNotEmpty() && newPassword.length >= 6,
                onClick = {
                    scope.launch {
                        isSaving = true
                        serverError = null
                        try {
                            vm.changeOwnPassword(currentPassword, newPassword)
                            vm.showBanner("Password updated.", isSuccess = true)
                            onDismiss()
                        } catch (e: Exception) {
                            serverError = e.message ?: "Failed to update password"
                        } finally {
                            isSaving = false
                        }
                    }
                }
            )
        }
    }
}
