package com.ihatetheworld.openlist

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

@Composable
fun SyncSettingsDialog(
    syncManager: CloudSyncManager,
    uiState: SyncUiState,
    onDismiss: () -> Unit,
    onSyncSuccess: () -> Unit
) {
    val scope = rememberCoroutineScope()
    var isRegisterMode by remember { mutableStateOf(false) }
    var serverUrl by remember { mutableStateOf(uiState.serverUrl) }
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var feedback by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(uiState.isSignedIn) {
        if (uiState.isSignedIn) {
            syncManager.refreshDevices()
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Cloudflare 端到端云同步", fontWeight = FontWeight.SemiBold) },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                if (!uiState.isSignedIn) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        FilterChip(
                            selected = !isRegisterMode,
                            onClick = { isRegisterMode = false },
                            label = { Text("登录已有账号") }
                        )
                        FilterChip(
                            selected = isRegisterMode,
                            onClick = { isRegisterMode = true },
                            label = { Text("注册新账号") }
                        )
                    }
                    OutlinedTextField(
                        value = serverUrl,
                        onValueChange = { serverUrl = it },
                        label = { Text("同步服务地址") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedTextField(
                        value = email,
                        onValueChange = { email = it },
                        label = { Text("用户名或邮箱（多端统一账号）") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedTextField(
                        value = password,
                        onValueChange = { password = it },
                        label = { Text("主密码（本地 AES-256-GCM 加密）") },
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        modifier = Modifier.fillMaxWidth()
                    )
                    Text(
                        "存储源 Cookie 与播放进度会在本地加密后上传至 Cloudflare D1，服务器无法解密。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                } else {
                    val timeFmt = remember { SimpleDateFormat("MM-dd HH:mm:ss", Locale.getDefault()) }
                    val lastTime = uiState.lastSyncTimeSec?.let { timeFmt.format(Date(it * 1000L)) } ?: "尚未同步"
                    Text("账号：${uiState.email}", style = MaterialTheme.typography.bodyMedium)
                    Text("节点：${uiState.serverUrl}", style = MaterialTheme.typography.bodySmall)
                    Text("版本：#${uiState.lastRevision}   上次同步：$lastTime", style = MaterialTheme.typography.bodySmall)
                    Text("状态：${uiState.statusMessage}", style = MaterialTheme.typography.bodySmall)

                    HorizontalDivider()

                    Button(
                        onClick = {
                            busy = true
                            feedback = null
                            scope.launch {
                                runCatching { syncManager.syncNow(SyncMode.MERGE) }
                                    .onSuccess {
                                        syncManager.refreshDevices()
                                        feedback = "智能合并同步完成"
                                        onSyncSuccess()
                                    }
                                    .onFailure { feedback = it.message ?: "同步失败" }
                                busy = false
                            }
                        },
                        enabled = !busy && !uiState.isSyncing,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text("立即同步（智能合并存储与进度）")
                    }

                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                        OutlinedButton(
                            onClick = {
                                busy = true
                                feedback = null
                                scope.launch {
                                    runCatching { syncManager.syncNow(SyncMode.PUSH_FORCE) }
                                        .onSuccess {
                                            feedback = "已强制上传本机配置"
                                            onSyncSuccess()
                                        }
                                        .onFailure { feedback = it.message }
                                    busy = false
                                }
                            },
                            enabled = !busy && !uiState.isSyncing,
                            modifier = Modifier.weight(1f)
                        ) {
                            Text("强制上传")
                        }
                        OutlinedButton(
                            onClick = {
                                busy = true
                                feedback = null
                                scope.launch {
                                    runCatching { syncManager.syncNow(SyncMode.PULL_FORCE) }
                                        .onSuccess {
                                            feedback = "已强制拉取云端配置"
                                            onSyncSuccess()
                                        }
                                        .onFailure { feedback = it.message }
                                    busy = false
                                }
                            },
                            enabled = !busy && !uiState.isSyncing,
                            modifier = Modifier.weight(1f)
                        ) {
                            Text("强制拉取")
                        }
                    }

                    if (uiState.devices.isNotEmpty()) {
                        HorizontalDivider()
                        Text("已登录设备 (${uiState.devices.size})", style = MaterialTheme.typography.labelLarge)
                        uiState.devices.forEach { dev ->
                            val seen = timeFmt.format(Date(dev.lastSeenAt * 1000L))
                            val tag = if (dev.isCurrent) " [本机]" else ""
                            Text(
                                "• ${dev.deviceName} (${dev.platform})$tag · $seen",
                                style = MaterialTheme.typography.bodySmall
                            )
                        }
                    }

                    TextButton(
                        onClick = {
                            scope.launch { syncManager.logout() }
                        },
                        colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)
                    ) {
                        Text("退出云同步账号")
                    }
                }

                val errOrMsg = feedback ?: uiState.errorMessage
                if (!errOrMsg.isNullOrBlank()) {
                    Text(
                        errOrMsg,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (errOrMsg.contains("完成") || errOrMsg.contains("已强制")) {
                            MaterialTheme.colorScheme.primary
                        } else {
                            MaterialTheme.colorScheme.error
                        }
                    )
                }

                if (busy || uiState.isSyncing) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        CircularProgressIndicator(modifier = Modifier.width(18.dp).height(18.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(8.dp))
                        Text("处理中…", style = MaterialTheme.typography.bodySmall)
                    }
                }
            }
        },
        confirmButton = {
            if (!uiState.isSignedIn) {
                Button(
                    onClick = {
                        busy = true
                        feedback = null
                        scope.launch {
                            runCatching {
                                if (isRegisterMode) {
                                    syncManager.register(serverUrl, email, password)
                                } else {
                                    syncManager.login(serverUrl, email, password)
                                }
                            }.onSuccess {
                                password = ""
                                feedback = "同步完成"
                                onSyncSuccess()
                            }.onFailure {
                                feedback = it.message ?: "登录失败"
                            }
                            busy = false
                        }
                    },
                    enabled = !busy && email.trim().length >= 3 && password.length >= 6
                ) {
                    Text(if (isRegisterMode) "注册并同步" else "登录并同步")
                }
            } else {
                TextButton(onClick = onDismiss) { Text("完成") }
            }
        },
        dismissButton = {
            if (!uiState.isSignedIn) {
                TextButton(onClick = onDismiss) { Text("取消") }
            }
        }
    )
}
