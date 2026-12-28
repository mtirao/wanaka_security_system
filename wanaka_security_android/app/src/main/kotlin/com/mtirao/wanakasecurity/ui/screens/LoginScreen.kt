package com.mtirao.wanakasecurity.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Sensors
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.mtirao.wanakasecurity.state.AppViewModel
import com.mtirao.wanakasecurity.ui.components.BrandButton
import com.mtirao.wanakasecurity.ui.components.ErrorBanner
import com.mtirao.wanakasecurity.ui.components.SecondaryButton
import com.mtirao.wanakasecurity.ui.components.SectionCard
import com.mtirao.wanakasecurity.ui.components.StatusPill
import com.mtirao.wanakasecurity.ui.theme.BrandEmerald
import com.mtirao.wanakasecurity.ui.theme.BrandGradient
import com.mtirao.wanakasecurity.ui.theme.StatusRed
import kotlinx.coroutines.launch

@Composable
fun LoginScreen(
    vm: AppViewModel,
    initialServerUrl: String
) {
    val scope = rememberCoroutineScope()
    var serverUrl by remember(initialServerUrl) { mutableStateOf(initialServerUrl) }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var isTesting by remember { mutableStateOf(false) }
    var isSigningIn by remember { mutableStateOf(false) }
    var testResult by remember { mutableStateOf<Pair<Boolean, String>?>(null) }
    var errorMessage by remember { mutableStateOf<String?>(null) }

    fun submitLogin() {
        if (isSigningIn || username.isBlank() || password.isEmpty()) return
        scope.launch {
            isSigningIn = true
            errorMessage = null
            try {
                vm.signIn(serverUrl, username, password)
            } catch (e: Exception) {
                errorMessage = e.message ?: "Sign in failed"
            } finally {
                isSigningIn = false
            }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
            .imePadding(),
        contentAlignment = Alignment.TopCenter
    ) {
        Column(
            modifier = Modifier
                .widthIn(max = 480.dp)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(18.dp)
        ) {
            Box(
                modifier = Modifier
                    .size(72.dp)
                    .clip(RoundedCornerShape(20.dp))
                    .background(BrandGradient),
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    imageVector = Icons.Rounded.Shield,
                    contentDescription = null,
                    tint = Color.White,
                    modifier = Modifier.size(36.dp)
                )
            }

            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text(
                    text = "Wanaka Security",
                    style = MaterialTheme.typography.headlineMedium.copy(fontWeight = FontWeight.Bold),
                    color = MaterialTheme.colorScheme.onBackground
                )
                Spacer(Modifier.height(4.dp))
                Text(
                    text = "Connect to your Raspberry Pi hub on your home network or VPN.",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center
                )
            }

            errorMessage?.let { msg ->
                ErrorBanner(message = msg, onDismiss = { errorMessage = null })
            }

            // Server URL Card
            SectionCard {
                Text(
                    text = "Hub Server URL",
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                OutlinedTextField(
                    value = serverUrl,
                    onValueChange = { serverUrl = it },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    shape = RoundedCornerShape(12.dp),
                    placeholder = { Text("http://wanaka.local:8000") },
                    keyboardOptions = KeyboardOptions(
                        keyboardType = KeyboardType.Uri,
                        imeAction = ImeAction.Next
                    )
                )

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    SecondaryButton(
                        text = if (isTesting) "Checking…" else "Test Connection",
                        isLoading = isTesting,
                        enabled = serverUrl.isNotBlank(),
                        leadingIcon = Icons.Rounded.Sensors,
                        modifier = Modifier.weight(1f),
                        onClick = {
                            scope.launch {
                                isTesting = true
                                testResult = null
                                errorMessage = null
                                try {
                                    val health = vm.testConnection(serverUrl)
                                    val mqtt = if (health.mqttConnected) "MQTT Connected" else "MQTT Offline"
                                    testResult = true to "Connected to ${health.service} v${health.version} · $mqtt"
                                } catch (e: Exception) {
                                    testResult = false to (e.message ?: "Unable to reach server")
                                } finally {
                                    isTesting = false
                                }
                            }
                        }
                    )
                    testResult?.let { (ok, _) ->
                        StatusPill(
                            text = if (ok) "Reachable" else "Failed",
                            tint = if (ok) BrandEmerald else StatusRed,
                            icon = if (ok) Icons.Rounded.CheckCircle else Icons.Rounded.Warning
                        )
                    }
                }

                testResult?.let { (ok, msg) ->
                    Text(
                        text = msg,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (ok) BrandEmerald else StatusRed
                    )
                }
            }

            // Credentials Card
            SectionCard {
                OutlinedTextField(
                    value = username,
                    onValueChange = { username = it },
                    label = { Text("Username") },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    shape = RoundedCornerShape(12.dp),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next)
                )
                OutlinedTextField(
                    value = password,
                    onValueChange = { password = it },
                    label = { Text("Password") },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    shape = RoundedCornerShape(12.dp),
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(
                        keyboardType = KeyboardType.Password,
                        imeAction = ImeAction.Done
                    ),
                    keyboardActions = KeyboardActions(onDone = { submitLogin() })
                )
                BrandButton(
                    text = if (isSigningIn) "Signing In…" else "Sign In",
                    isLoading = isSigningIn,
                    enabled = username.isNotBlank() && password.isNotEmpty(),
                    onClick = { submitLogin() }
                )
            }
        }
    }
}
