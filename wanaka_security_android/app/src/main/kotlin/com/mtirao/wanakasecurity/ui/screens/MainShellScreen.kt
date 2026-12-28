package com.mtirao.wanakasecurity.ui.screens

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.MenuOpen
import androidx.compose.material.icons.rounded.AccountCircle
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.Menu
import androidx.compose.material.icons.rounded.Notifications
import androidx.compose.material.icons.rounded.People
import androidx.compose.material.icons.rounded.Sensors
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationRail
import androidx.compose.material3.NavigationRailItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import com.mtirao.wanakasecurity.state.AppUiState
import com.mtirao.wanakasecurity.state.AppViewModel

enum class AppDestination(val label: String, val icon: ImageVector) {
    DASHBOARD("Dashboard", Icons.Rounded.Shield),
    ZONES("Zones", Icons.Rounded.GridView),
    SENSORS("Sensors", Icons.Rounded.Sensors),
    ACTIVITY("Activity", Icons.Rounded.Notifications),
    USERS("Users", Icons.Rounded.People),
    ACCOUNT("Account", Icons.Rounded.AccountCircle)
}

@Composable
fun MainShellScreen(
    vm: AppViewModel,
    state: AppUiState
) {
    val isTablet = LocalConfiguration.current.screenWidthDp >= 600
    var current by rememberSaveable { mutableStateOf(AppDestination.DASHBOARD) }
    var showUsersSubScreen by rememberSaveable { mutableStateOf(false) }
    var isRailVisible by rememberSaveable { mutableStateOf(true) }

    val phoneTabs = listOf(
        AppDestination.DASHBOARD,
        AppDestination.ZONES,
        AppDestination.SENSORS,
        AppDestination.ACTIVITY,
        AppDestination.ACCOUNT
    )
    val railItems = buildList {
        add(AppDestination.DASHBOARD)
        add(AppDestination.ZONES)
        add(AppDestination.SENSORS)
        add(AppDestination.ACTIVITY)
        if (state.isAdmin) add(AppDestination.USERS)
        add(AppDestination.ACCOUNT)
    }

    val criticalBadge = state.dashboard?.counts?.criticalEvents ?: 0
    val activeEventsBadge = state.dashboard?.activeEvents?.size ?: 0

    if (isTablet) {
        val menuToggleButton: @Composable () -> Unit = {
            IconButton(onClick = { isRailVisible = !isRailVisible }) {
                Icon(
                    imageVector = if (isRailVisible) Icons.AutoMirrored.Rounded.MenuOpen else Icons.Rounded.Menu,
                    contentDescription = if (isRailVisible) "Hide menu" else "Show menu"
                )
            }
        }

        Row(modifier = Modifier.fillMaxSize()) {
            AnimatedVisibility(
                visible = isRailVisible,
                enter = expandHorizontally(),
                exit = shrinkHorizontally()
            ) {
                NavigationRail {
                    railItems.forEach { dest ->
                        val badgeCount = when (dest) {
                            AppDestination.DASHBOARD -> criticalBadge
                            AppDestination.ACTIVITY -> activeEventsBadge
                            else -> 0
                        }
                        NavigationRailItem(
                            selected = current == dest,
                            onClick = {
                                showUsersSubScreen = false
                                current = dest
                            },
                            icon = { NavIconWithBadge(dest.icon, dest.label, badgeCount) },
                            label = { Text(dest.label) }
                        )
                    }
                }
            }
            Box(modifier = Modifier.weight(1f)) {
                DestinationContent(
                    destination = current,
                    vm = vm,
                    state = state,
                    showAdminUsersLink = false,
                    onOpenUsers = { current = AppDestination.USERS },
                    menuButton = menuToggleButton
                )
            }
        }
    } else {
        Scaffold(
            bottomBar = {
                NavigationBar {
                    phoneTabs.forEach { dest ->
                        val badgeCount = when (dest) {
                            AppDestination.DASHBOARD -> criticalBadge
                            AppDestination.ACTIVITY -> activeEventsBadge
                            else -> 0
                        }
                        NavigationBarItem(
                            selected = current == dest && !showUsersSubScreen,
                            onClick = {
                                showUsersSubScreen = false
                                current = dest
                            },
                            icon = { NavIconWithBadge(dest.icon, dest.label, badgeCount) },
                            label = { Text(dest.label) }
                        )
                    }
                }
            }
        ) { innerPadding ->
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(innerPadding)
            ) {
                if (showUsersSubScreen && state.isAdmin) {
                    UsersScreen(
                        vm = vm,
                        state = state,
                        onBack = { showUsersSubScreen = false }
                    )
                } else {
                    DestinationContent(
                        destination = current,
                        vm = vm,
                        state = state,
                        showAdminUsersLink = state.isAdmin,
                        onOpenUsers = { showUsersSubScreen = true },
                        menuButton = null
                    )
                }
            }
        }
    }
}

@Composable
private fun NavIconWithBadge(icon: ImageVector, label: String, count: Int) {
    if (count > 0) {
        BadgedBox(badge = { Badge { Text(count.toString()) } }) {
            Icon(icon, contentDescription = label)
        }
    } else {
        Icon(icon, contentDescription = label)
    }
}

@Composable
private fun DestinationContent(
    destination: AppDestination,
    vm: AppViewModel,
    state: AppUiState,
    showAdminUsersLink: Boolean,
    onOpenUsers: () -> Unit,
    menuButton: (@Composable () -> Unit)?
) {
    when (destination) {
        AppDestination.DASHBOARD -> DashboardScreen(vm = vm, state = state, menuButton = menuButton)
        AppDestination.ZONES -> ZonesScreen(vm = vm, state = state, menuButton = menuButton)
        AppDestination.SENSORS -> SensorsScreen(vm = vm, state = state, menuButton = menuButton)
        AppDestination.ACTIVITY -> ActivityLogScreen(vm = vm, state = state, menuButton = menuButton)
        AppDestination.USERS -> UsersScreen(vm = vm, state = state, onBack = null, menuButton = menuButton)
        AppDestination.ACCOUNT -> AccountScreen(
            vm = vm,
            state = state,
            showAdminUsersLink = showAdminUsersLink,
            onOpenUsers = onOpenUsers,
            menuButton = menuButton
        )
    }
}
