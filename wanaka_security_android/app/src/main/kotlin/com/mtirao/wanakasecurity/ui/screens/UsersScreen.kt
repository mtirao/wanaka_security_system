package com.mtirao.wanakasecurity.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Key
import androidx.compose.material.icons.rounded.PersonAdd
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.mtirao.wanakasecurity.core.CreateUserRequest
import com.mtirao.wanakasecurity.core.TenantRole
import com.mtirao.wanakasecurity.core.UserSummary
import com.mtirao.wanakasecurity.state.AppUiState
import com.mtirao.wanakasecurity.state.AppViewModel
import com.mtirao.wanakasecurity.ui.components.BrandButton
import com.mtirao.wanakasecurity.ui.components.ErrorBanner
import com.mtirao.wanakasecurity.ui.components.SectionCard
import com.mtirao.wanakasecurity.ui.components.SheetHeader
import com.mtirao.wanakasecurity.ui.components.StatusPill
import com.mtirao.wanakasecurity.ui.theme.BrandEmerald
import com.mtirao.wanakasecurity.ui.theme.BrandSky
import com.mtirao.wanakasecurity.ui.theme.StatusIndigo
import com.mtirao.wanakasecurity.ui.theme.StatusOrange
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun UsersScreen(
    vm: AppViewModel,
    state: AppUiState,
    onBack: (() -> Unit)?,
    menuButton: (@Composable () -> Unit)? = null
) {
    var showCreateUser by remember { mutableStateOf(false) }
    var resetTarget by remember { mutableStateOf<UserSummary?>(null) }

    LaunchedEffect(Unit) {
        vm.loadUsers()
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Users & Access", fontWeight = FontWeight.SemiBold) },
                navigationIcon = {
                    if (onBack != null) {
                        IconButton(onClick = onBack) {
                            Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = "Back")
                        }
                    } else {
                        menuButton?.invoke()
                    }
                }
            )
        },
        floatingActionButton = {
            if (state.isAdmin) {
                FloatingActionButton(
                    onClick = { showCreateUser = true },
                    containerColor = BrandEmerald,
                    contentColor = Color.White
                ) {
                    Icon(Icons.Rounded.PersonAdd, contentDescription = "Add User")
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

            items(state.users, key = { it.id }) { user ->
                val isSelf = state.currentUser?.id == user.id
                var roleMenuOpen by remember { mutableStateOf(false) }
                val roleTint = when (user.role) {
                    TenantRole.ADMIN -> StatusIndigo
                    TenantRole.OPERATOR -> BrandEmerald
                    TenantRole.VIEWER -> Color(0xFF64748B)
                }

                SectionCard {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Text(user.username, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold))
                        if (isSelf) StatusPill("You", BrandSky)
                        Text("", modifier = Modifier.weight(1f))
                        StatusPill(user.role.displayName, roleTint)
                        StatusPill(
                            if (user.isEnabled) "Enabled" else "Disabled",
                            if (user.isEnabled) BrandEmerald else Color(0xFF64748B)
                        )
                    }

                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Box {
                            OutlinedButton(
                                onClick = { roleMenuOpen = true },
                                shape = RoundedCornerShape(10.dp),
                                contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp)
                            ) {
                                Text("Role", style = MaterialTheme.typography.labelMedium)
                            }
                            DropdownMenu(expanded = roleMenuOpen, onDismissRequest = { roleMenuOpen = false }) {
                                TenantRole.entries.forEach { role ->
                                    DropdownMenuItem(
                                        text = { Text(role.displayName) },
                                        onClick = {
                                            roleMenuOpen = false
                                            vm.updateUserRole(user.id, role)
                                        }
                                    )
                                }
                            }
                        }

                        OutlinedButton(
                            onClick = { resetTarget = user },
                            shape = RoundedCornerShape(10.dp),
                            contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp)
                        ) {
                            Text("Password", style = MaterialTheme.typography.labelMedium)
                        }

                        if (!isSelf) {
                            OutlinedButton(
                                onClick = { vm.toggleUserStatus(user) },
                                shape = RoundedCornerShape(10.dp),
                                contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp)
                            ) {
                                Text(
                                    if (user.isEnabled) "Disable" else "Enable",
                                    style = MaterialTheme.typography.labelMedium,
                                    color = if (user.isEnabled) StatusOrange else BrandEmerald
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    if (showCreateUser) {
        CreateUserSheet(vm = vm, onDismiss = { showCreateUser = false })
    }

    resetTarget?.let { u ->
        ResetPasswordSheet(vm = vm, user = u, onDismiss = { resetTarget = null })
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CreateUserSheet(vm: AppViewModel, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var role by remember { mutableStateOf(TenantRole.OPERATOR) }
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
                icon = Icons.Rounded.PersonAdd,
                title = "New User",
                subtitle = "Assign Admin, Operator, or Viewer permissions.",
                onDismiss = onDismiss,
                dismissEnabled = !isSaving,
                accentColor = StatusIndigo
            )
            serverError?.let { ErrorBanner(message = it, onDismiss = { serverError = null }) }

            OutlinedTextField(
                value = username,
                onValueChange = { username = it },
                label = { Text("Username") },
                singleLine = true,
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth()
            )
            OutlinedTextField(
                value = password,
                onValueChange = { password = it },
                label = { Text("Password (min 6 chars)") },
                singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth()
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TenantRole.entries.forEach { r ->
                    FilterChip(
                        selected = role == r,
                        onClick = { role = r },
                        label = { Text(r.displayName) }
                    )
                }
            }
            BrandButton(
                text = "Create User",
                isLoading = isSaving,
                enabled = username.isNotBlank() && password.length >= 6,
                onClick = {
                    scope.launch {
                        isSaving = true
                        serverError = null
                        try {
                            vm.createUser(CreateUserRequest(username.trim(), password, role))
                            onDismiss()
                        } catch (e: Exception) {
                            serverError = e.message ?: "Failed to create user"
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
private fun ResetPasswordSheet(vm: AppViewModel, user: UserSummary, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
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
                title = "Reset Password",
                subtitle = "Set a new password for ${user.username}.",
                onDismiss = onDismiss,
                dismissEnabled = !isSaving,
                accentColor = StatusOrange
            )
            serverError?.let { ErrorBanner(message = it, onDismiss = { serverError = null }) }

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
                enabled = newPassword.length >= 6,
                onClick = {
                    scope.launch {
                        isSaving = true
                        serverError = null
                        try {
                            vm.resetUserPassword(user.id, newPassword)
                            vm.showBanner("Password updated for ${user.username}.", isSuccess = true)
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
