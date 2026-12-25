package com.ihatetheworld.openlist

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.AccountCircle
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.AddCircleOutline
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Bookmarks
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.CloudDone
import androidx.compose.material.icons.rounded.CloudOff
import androidx.compose.material.icons.rounded.CreateNewFolder
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Devices
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.FolderOpen
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material.icons.rounded.StarBorder
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material.icons.rounded.Sync
import androidx.compose.material.icons.rounded.VideoLibrary
import androidx.compose.ui.layout.ContentScale
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ElevatedCard
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.view.WindowCompat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.URLDecoder
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

enum class RootTab(val label: String, val icon: ImageVector) {
    LIBRARY("媒体库", Icons.Rounded.VideoLibrary),
    FILES("文件", Icons.Rounded.FolderOpen),
    SEARCH("搜索", Icons.Rounded.Search),
    ACCOUNT("我的", Icons.Rounded.AccountCircle)
}

data class LibraryFolderSection(
    val folderPath: String,
    val folderTitle: String,
    val items: List<MediaEntry>,
    val error: String? = null
)

class MainActivity : ComponentActivity() {
    private var pendingCustomUrl by mutableStateOf<Uri?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        pendingCustomUrl = intent?.data

        val server = OpenListServerManager.get(this)
        val syncManager = CloudSyncManager.get(this)
        val repository = MediaLibraryRepository.get(this)

        setContent {
            OpenListExpressiveTheme {
                OpenListNativeAppScreen(
                    server = server,
                    syncManager = syncManager,
                    repository = repository,
                    pendingCustomUrl = pendingCustomUrl,
                    onConsumedCustomUrl = { pendingCustomUrl = null },
                    onLaunchPlayer = { prepared ->
                        val resumePos = syncManager.savedProgress(prepared.videoPath)?.position ?: 0.0
                        val intent = Intent(this, MpvPlayerActivity::class.java).apply {
                            putExtra(MpvPlayerActivity.EXTRA_VIDEO_PATH, prepared.videoPath)
                            putExtra(MpvPlayerActivity.EXTRA_TITLE, prepared.title)
                            putExtra(MpvPlayerActivity.EXTRA_VIDEO_URL, prepared.videoUrl)
                            putExtra(MpvPlayerActivity.EXTRA_SUBTITLE_PATH, prepared.subtitlePath)
                            putExtra(MpvPlayerActivity.EXTRA_FILE_SIZE, prepared.fileSize)
                            putExtra(MpvPlayerActivity.EXTRA_INITIAL_POS, resumePos)
                        }
                        startActivity(intent)
                    }
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.data?.let { pendingCustomUrl = it }
    }

    override fun onResume() {
        super.onResume()
        if (OpenListServerManager.get(this).isReady.value) {
            CloudSyncManager.get(this).syncIfSignedInAsync()
        }
    }
}

@Composable
private fun OpenListExpressiveTheme(content: @Composable () -> Unit) {
    val context = LocalContext.current
    val darkTheme = isSystemInDarkTheme()
    val colorScheme = when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
            if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        }
        darkTheme -> darkColorScheme()
        else -> lightColorScheme()
    }
    val view = LocalView.current
    if (!view.isInEditMode) {
        SideEffect {
            val window = (view.context as? Activity)?.window ?: return@SideEffect
            val controller = WindowCompat.getInsetsController(window, view)
            controller.isAppearanceLightStatusBars = !darkTheme
            controller.isAppearanceLightNavigationBars = !darkTheme
        }
    }
    MaterialTheme(colorScheme = colorScheme, content = content)
}

@Composable
private fun OpenListNativeAppScreen(
    server: OpenListServerManager,
    syncManager: CloudSyncManager,
    repository: MediaLibraryRepository,
    pendingCustomUrl: Uri?,
    onConsumedCustomUrl: () -> Unit,
    onLaunchPlayer: (PreparedPlayback) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    val isReady by server.isReady.collectAsState()
    val statusMsg by server.statusMessage.collectAsState()
    val startupError by server.startupError.collectAsState()
    val syncState by syncManager.state.collectAsState()

    var activeTab by rememberSaveable { mutableStateOf(RootTab.LIBRARY) }
    var isPreparingPlayback by remember { mutableStateOf(false) }

    // Per-tab preserved navigation stacks
    val libraryStack = remember { mutableStateListOf<String>() }
    val filesStack = remember { mutableStateListOf("/") }

    var libraryItems by remember { mutableStateOf<List<MediaEntry>>(emptyList()) }
    var librarySections by remember { mutableStateOf<List<LibraryFolderSection>>(emptyList()) }
    var isUsingCustomLibraryFolders by remember { mutableStateOf(false) }
    var selectedLibraryFilter by rememberSaveable { mutableStateOf<String?>(null) }
    var libraryLoading by remember { mutableStateOf(false) }
    var libraryError by remember { mutableStateOf<String?>(null) }

    var filesItems by remember { mutableStateOf<List<MediaEntry>>(emptyList()) }
    var filesLoading by remember { mutableStateOf(false) }
    var filesError by remember { mutableStateOf<String?>(null) }

    var searchQuery by rememberSaveable { mutableStateOf("") }
    var searchResults by remember { mutableStateOf<List<MediaEntry>>(emptyList()) }
    var searchLoading by remember { mutableStateOf(false) }
    var searchExecuted by remember { mutableStateOf(false) }

    var storages by remember { mutableStateOf<List<MediaStorageItem>>(emptyList()) }
    var storagesLoading by remember { mutableStateOf(false) }

    val metadataManager = MediaMetadataManager.get(context)
    val metadataMap by metadataManager.metadataMap.collectAsState()
    val isScraping by metadataManager.isScraping.collectAsState()
    var detailEntryStack = remember { mutableStateListOf<MediaEntry>() }
    var rematchEntry by remember { mutableStateOf<MediaEntry?>(null) }

    var showSyncDialog by remember { mutableStateOf(false) }
    var showLibraryManager by remember { mutableStateOf(false) }
    var showAddStorageDialog by remember { mutableStateOf(false) }
    var editingQuarkStorage by remember { mutableStateOf<MediaStorageItem?>(null) }
    var showAdvancedConsole by remember { mutableStateOf(false) }

    val libraryGridState = rememberLazyGridState()
    val filesListState = rememberLazyListState()
    val searchListState = rememberLazyListState()
    val accountListState = rememberLazyListState()

    fun loadLibraryPath(path: String?, refresh: Boolean = false) {
        scope.launch {
            libraryLoading = true
            libraryError = null
            runCatching {
                if (path == null || libraryStack.isEmpty()) {
                    val custom = syncManager.state.value.libraryFolders
                    if (custom.isNotEmpty()) {
                        isUsingCustomLibraryFolders = true
                        val built = custom.map { folderPath ->
                            val norm = MediaLibraryRepository.normalizePath(folderPath)
                            val title = if (custom.size > 1) norm else norm.substringAfterLast('/').ifEmpty { norm }
                            runCatching { repository.listDirectory(norm, refresh = refresh) }
                                .fold(
                                    onSuccess = { LibraryFolderSection(norm, title, it, null) },
                                    onFailure = { LibraryFolderSection(norm, title, emptyList(), it.message ?: "读取失败") }
                                )
                        }
                        librarySections = built
                        built.flatMap { it.items }
                    } else {
                        isUsingCustomLibraryFolders = false
                        val (resolved, items) = repository.resolveLibraryStartPath(refresh = refresh)
                        val title = if (resolved == "/") "默认片源根目录" else resolved.substringAfterLast('/').ifEmpty { resolved }
                        librarySections = listOf(LibraryFolderSection(resolved, title, items, null))
                        items
                    }
                } else {
                    repository.listDirectory(path, refresh = refresh)
                }
            }.onSuccess {
                libraryItems = it
            }.onFailure {
                libraryError = it.message ?: "无法加载媒体库"
            }
            libraryLoading = false
        }
    }

    fun loadFilesPath(path: String, refresh: Boolean = false) {
        scope.launch {
            filesLoading = true
            filesError = null
            runCatching { repository.listDirectory(path, refresh = refresh) }
                .onSuccess { filesItems = it }
                .onFailure { filesError = it.message ?: "无法读取目录" }
            filesLoading = false
        }
    }

    fun loadStorages() {
        scope.launch {
            storagesLoading = true
            runCatching { repository.listStorages() }
                .onSuccess { storages = it }
            storagesLoading = false
        }
    }

    fun refreshAllContent(forceNetwork: Boolean = false) {
        if (forceNetwork) repository.invalidateCache()
        loadLibraryPath(libraryStack.lastOrNull(), refresh = forceNetwork)
        loadFilesPath(filesStack.lastOrNull() ?: "/", refresh = forceNetwork)
        loadStorages()
    }

    fun playVideoPath(videoPath: String) {
        if (isPreparingPlayback) return
        isPreparingPlayback = true
        scope.launch {
            runCatching {
                repository.preparePlayback(videoPath)
            }.onSuccess { prepared ->
                onLaunchPlayer(prepared)
            }.onFailure { err ->
                Toast.makeText(context, err.message ?: "无法加载视频直链", Toast.LENGTH_LONG).show()
            }
            isPreparingPlayback = false
        }
    }

    fun handleEntryTap(entry: MediaEntry, fromTab: RootTab) {
        if (entry.isDir) {
            when (fromTab) {
                RootTab.LIBRARY -> {
                    libraryStack.add(entry.path)
                    loadLibraryPath(entry.path)
                }
                RootTab.FILES -> {
                    filesStack.add(entry.path)
                    loadFilesPath(entry.path)
                }
                RootTab.SEARCH -> {
                    filesStack.clear()
                    filesStack.add("/")
                    filesStack.add(entry.path)
                    activeTab = RootTab.FILES
                    loadFilesPath(entry.path)
                }
                RootTab.ACCOUNT -> Unit
            }
        } else if (entry.isVideo) {
            playVideoPath(entry.path)
        } else {
            Toast.makeText(context, "不支持在内置播放器直接打开该文件类型", Toast.LENGTH_SHORT).show()
        }
    }

    // Boot hidden OpenList backend, then sync cloud session & load media library
    LaunchedEffect(Unit) {
        runCatching { server.ensureRunning() }
            .onSuccess {
                if (syncManager.state.value.isSignedIn) {
                    runCatching {
                        syncManager.syncNow(SyncMode.MERGE)
                        syncManager.refreshDevices()
                    }
                }
                loadLibraryPath(null, refresh = false)
                loadFilesPath("/", refresh = false)
                loadStorages()
            }
    }

    // Automatically refresh Library overview when custom library folders change locally or via cloud sync
    LaunchedEffect(isReady, syncState.storageSyncRevision) {
        if (isReady && syncState.storageSyncRevision > 0) {
            loadLibraryPath(if (libraryStack.isEmpty()) null else libraryStack.last(), refresh = true)
            loadFilesPath(filesStack.lastOrNull() ?: "/", refresh = true)
            loadStorages()
        }
    }

    LaunchedEffect(isReady, syncState.libraryFolders) {
        if (selectedLibraryFilter != null && !syncState.libraryFolders.contains(selectedLibraryFilter)) {
            selectedLibraryFilter = null
        }
        if (isReady && libraryStack.isEmpty()) {
            loadLibraryPath(null, refresh = false)
        }
    }

    // Custom openlist-local:// playback intent handling
    LaunchedEffect(pendingCustomUrl, isReady) {
        val uri = pendingCustomUrl ?: return@LaunchedEffect
        if (!isReady || uri.scheme != OpenListConstants.PLAYBACK_SCHEME) return@LaunchedEffect
        onConsumedCustomUrl()
        val videoUrl = uri.getQueryParameter("url") ?: return@LaunchedEffect
        val parsed = runCatching { Uri.parse(videoUrl) }.getOrNull() ?: return@LaunchedEffect
        val path = runCatching { URLDecoder.decode(parsed.path ?: "", "UTF-8") }.getOrDefault(parsed.path ?: "")
            .let { if (it.startsWith("/d/") || it.startsWith("/p/")) it.drop(2) else it }
        if (path.isNotBlank()) playVideoPath(path)
    }

    // Automatically trigger background poster scraping whenever library items or cloud overrides update
    LaunchedEffect(libraryItems, syncState.isSignedIn, syncState.mediaOverrides) {
        if (libraryItems.isNotEmpty() && syncState.isSignedIn) {
            metadataManager.scrapeEntriesAsync(libraryItems, repository, force = false)
        }
    }

    // System back button respects detail overlay & per-tab stack before exiting
    val canPopCurrentStack = detailEntryStack.isNotEmpty() || when (activeTab) {
        RootTab.LIBRARY -> libraryStack.isNotEmpty()
        RootTab.FILES -> filesStack.size > 1
        else -> false
    }
    BackHandler(enabled = canPopCurrentStack) {
        if (detailEntryStack.isNotEmpty()) {
            detailEntryStack.removeAt(detailEntryStack.lastIndex)
            return@BackHandler
        }
        when (activeTab) {
            RootTab.LIBRARY -> if (libraryStack.isNotEmpty()) {
                libraryStack.removeAt(libraryStack.lastIndex)
                loadLibraryPath(libraryStack.lastOrNull())
            }
            RootTab.FILES -> if (filesStack.size > 1) {
                filesStack.removeAt(filesStack.lastIndex)
                loadFilesPath(filesStack.last())
            }
            else -> Unit
        }
    }

    val density = LocalDensity.current
    val imeVisible = WindowInsets.ime.getBottom(density) > 0

    Surface(
        modifier = Modifier.fillMaxSize(),
        color = MaterialTheme.colorScheme.background
    ) {
        Box(modifier = Modifier.fillMaxSize()) {
            when {
                startupError != null -> {
                    BackendStartupView(
                        message = startupError ?: "启动失败",
                        isError = true,
                        onRetry = {
                            scope.launch {
                                runCatching { server.ensureRunning() }
                                    .onSuccess { refreshAllContent(false) }
                            }
                        }
                    )
                }
                !isReady -> {
                    BackendStartupView(
                        message = statusMsg,
                        isError = false,
                        onRetry = {}
                    )
                }
                else -> {
                    when (activeTab) {
                        RootTab.LIBRARY -> LibraryTabView(
                            currentPath = libraryStack.lastOrNull(),
                            canGoBack = libraryStack.isNotEmpty(),
                            onBack = {
                                if (libraryStack.isNotEmpty()) {
                                    libraryStack.removeAt(libraryStack.lastIndex)
                                    loadLibraryPath(libraryStack.lastOrNull())
                                }
                            },
                            onRefresh = { loadLibraryPath(libraryStack.lastOrNull(), refresh = true) },
                            onForceScrape = {
                                if (libraryItems.isNotEmpty()) {
                                    metadataManager.scrapeEntriesAsync(libraryItems, repository, force = true)
                                }
                            },
                            isScraping = isScraping,
                            sections = librarySections,
                            isUsingCustomFolders = isUsingCustomLibraryFolders,
                            selectedFilter = selectedLibraryFilter,
                            onSelectFilter = { selectedLibraryFilter = it },
                            drillItems = libraryItems,
                            isLoading = libraryLoading,
                            errorMessage = libraryError,
                            playbackProgress = syncState.playbackProgress,
                            metadataMap = metadataMap,
                            serverUrl = syncState.serverUrl,
                            favoritedFolders = syncState.libraryFolders,
                            gridState = libraryGridState,
                            onItemClick = { entry ->
                                detailEntryStack.add(entry)
                            },
                            onResumeVideo = { playVideoPath(it) },
                            onGoToAccount = { activeTab = RootTab.ACCOUNT },
                            onOpenLibraryManager = { showLibraryManager = true },
                            onToggleFavorite = { folderPath -> syncManager.toggleLibraryFolder(folderPath) }
                        )

                        RootTab.FILES -> FilesTabView(
                            currentPath = filesStack.lastOrNull() ?: "/",
                            canGoBack = filesStack.size > 1,
                            onBack = {
                                if (filesStack.size > 1) {
                                    filesStack.removeAt(filesStack.lastIndex)
                                    loadFilesPath(filesStack.last())
                                }
                            },
                            onRefresh = { loadFilesPath(filesStack.lastOrNull() ?: "/", refresh = true) },
                            items = filesItems,
                            isLoading = filesLoading,
                            errorMessage = filesError,
                            favoritedFolders = syncState.libraryFolders,
                            onToggleFavorite = { folderPath -> syncManager.toggleLibraryFolder(folderPath) },
                            listState = filesListState,
                            onItemClick = { handleEntryTap(it, RootTab.FILES) }
                        )

                        RootTab.SEARCH -> SearchTabView(
                            query = searchQuery,
                            onQueryChange = { searchQuery = it },
                            onSearch = {
                                if (searchQuery.isNotBlank()) {
                                    scope.launch {
                                        searchLoading = true
                                        searchExecuted = true
                                        searchResults = repository.search(searchQuery, syncState.libraryFolders)
                                        searchLoading = false
                                    }
                                }
                            },
                            results = searchResults,
                            isLoading = searchLoading,
                            hasExecuted = searchExecuted,
                            favoritedFolders = syncState.libraryFolders,
                            onToggleFavorite = { folderPath -> syncManager.toggleLibraryFolder(folderPath) },
                            listState = searchListState,
                            onItemClick = { handleEntryTap(it, RootTab.SEARCH) }
                        )

                        RootTab.ACCOUNT -> AccountTabView(
                            syncState = syncState,
                            storages = storages,
                            storagesLoading = storagesLoading,
                            listState = accountListState,
                            onSyncNow = {
                                scope.launch {
                                    runCatching {
                                        syncManager.syncNow(SyncMode.MERGE)
                                        syncManager.refreshDevices()
                                    }.onSuccess {
                                        refreshAllContent(true)
                                        Toast.makeText(context, "云同步完成", Toast.LENGTH_SHORT).show()
                                    }.onFailure { err ->
                                        Toast.makeText(context, err.message ?: "同步失败", Toast.LENGTH_LONG).show()
                                    }
                                }
                            },
                            onOpenSyncDialog = { showSyncDialog = true },
                            onOpenLibraryManager = { showLibraryManager = true },
                            onRemoveLibraryFolder = { folderPath -> syncManager.removeLibraryFolder(folderPath) },
                            onOpenAddStorage = { showAddStorageDialog = true },
                            onReauthQuark = { item -> editingQuarkStorage = item },
                            onToggleStorage = { item ->
                                scope.launch {
                                    runCatching { repository.toggleStorage(item) }
                                        .onSuccess { refreshAllContent(true) }
                                        .onFailure { Toast.makeText(context, it.message ?: "操作失败", Toast.LENGTH_LONG).show() }
                                }
                            },
                            onDeleteStorage = { item ->
                                scope.launch {
                                    runCatching { repository.deleteStorage(item.id, item.mountPath) }
                                        .onSuccess { refreshAllContent(true) }
                                        .onFailure { Toast.makeText(context, it.message ?: "删除失败", Toast.LENGTH_LONG).show() }
                                }
                            },
                            onOpenAdvancedConsole = { showAdvancedConsole = true }
                        )
                    }
                }
            }

            // Floating translucent Material 3 Expressive capsule navigation bar
            AnimatedVisibility(
                visible = isReady && !imeVisible && detailEntryStack.isEmpty(),
                enter = slideInVertically { it } + fadeIn(),
                exit = slideOutVertically { it } + fadeOut(),
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .navigationBarsPadding()
                    .padding(horizontal = 20.dp, vertical = 14.dp)
            ) {
                FloatingCapsuleNavBar(
                    activeTab = activeTab,
                    onSelectTab = { activeTab = it }
                )
            }

            detailEntryStack.lastOrNull()?.let { detailEntry ->
                MediaDetailOverlayScreen(
                    entry = detailEntry,
                    repository = repository,
                    metadataManager = metadataManager,
                    syncState = syncState,
                    isFavorited = syncState.libraryFolders.contains(MediaLibraryRepository.normalizePath(detailEntry.path)),
                    onBack = {
                        if (detailEntryStack.isNotEmpty()) detailEntryStack.removeAt(detailEntryStack.lastIndex)
                    },
                    onPlayVideo = { videoPath -> playVideoPath(videoPath) },
                    onOpenChildDir = { child -> detailEntryStack.add(child) },
                    onOpenRematch = { rematchEntry = detailEntry },
                    onToggleFavorite = { syncManager.toggleLibraryFolder(detailEntry.path) }
                )
            }

            if (isPreparingPlayback) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(Color.Black.copy(alpha = 0.45f)),
                    contentAlignment = Alignment.Center
                ) {
                    Surface(
                        shape = RoundedCornerShape(24.dp),
                        tonalElevation = 8.dp
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 24.dp, vertical = 18.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            CircularProgressIndicator(modifier = Modifier.size(24.dp), strokeWidth = 2.5.dp)
                            Spacer(Modifier.width(14.dp))
                            Text("正在解析原盘直链与字幕…", style = MaterialTheme.typography.bodyMedium)
                        }
                    }
                }
            }
        }
    }

    if (showSyncDialog) {
        SyncSettingsDialog(
            syncManager = syncManager,
            uiState = syncState,
            onDismiss = { showSyncDialog = false },
            onSyncSuccess = { refreshAllContent(true) }
        )
    }

    if (showAddStorageDialog) {
        AddStorageDialog(
            existingMounts = storages.map { it.mountPath },
            onDismiss = { showAddStorageDialog = false },
            onAddQuark = { mount, cookie, rootId, remark ->
                try {
                    repository.addQuarkStorage(mount, cookie, rootId, remark)
                    showAddStorageDialog = false
                    refreshAllContent(true)
                    Toast.makeText(context, "已扫码添加夸克片源并同步", Toast.LENGTH_SHORT).show()
                } catch (err: Throwable) {
                    Toast.makeText(context, err.message ?: "添加失败", Toast.LENGTH_LONG).show()
                    throw err
                }
            },
            onAdd115 = { mount, cookie, source, rootId, remark ->
                try {
                    repository.add115Storage(mount, cookie, source, rootId, remark)
                    showAddStorageDialog = false
                    refreshAllContent(true)
                    Toast.makeText(context, "已扫码添加 115 片源并同步", Toast.LENGTH_SHORT).show()
                } catch (err: Throwable) {
                    Toast.makeText(context, err.message ?: "添加失败", Toast.LENGTH_LONG).show()
                    throw err
                }
            },
            onAddWebDav = { mount, address, user, pass, remark ->
                scope.launch {
                    runCatching {
                        repository.addWebDavStorage(mount, address, user, pass, remark)
                    }.onSuccess {
                        showAddStorageDialog = false
                        refreshAllContent(true)
                        Toast.makeText(context, "已添加 WebDAV 片源并触发云同步", Toast.LENGTH_SHORT).show()
                    }.onFailure { err ->
                        Toast.makeText(context, err.message ?: "添加失败", Toast.LENGTH_LONG).show()
                    }
                }
            }
        )
    }

    editingQuarkStorage?.let { targetStorage ->
        val is115 = targetStorage.driver == "115 Cloud"
        ReauthQuarkDialog(
            storage = targetStorage,
            onDismiss = { editingQuarkStorage = null },
            onUpdateCookie = { newCookie, source115 ->
                try {
                    if (is115) {
                        repository.update115Cookie(targetStorage, newCookie, source115)
                        Toast.makeText(context, "115 授权已更新并云同步", Toast.LENGTH_SHORT).show()
                    } else {
                        repository.updateQuarkCookie(targetStorage, newCookie)
                        Toast.makeText(context, "夸克授权已更新并云同步", Toast.LENGTH_SHORT).show()
                    }
                    editingQuarkStorage = null
                    refreshAllContent(true)
                } catch (err: Throwable) {
                    Toast.makeText(context, err.message ?: "更新失败", Toast.LENGTH_LONG).show()
                    throw err
                }
            }
        )
    }

    if (showAdvancedConsole) {
        AdvancedConsoleDialog(onDismiss = { showAdvancedConsole = false })
    }

    if (showLibraryManager) {
        LibraryManagementDialog(
            repository = repository,
            selectedFolders = syncState.libraryFolders,
            onToggleFolder = { path -> syncManager.toggleLibraryFolder(path) },
            onRemoveFolder = { path -> syncManager.removeLibraryFolder(path) },
            onDismiss = {
                showLibraryManager = false
                if (libraryStack.isEmpty()) loadLibraryPath(null, refresh = false)
            }
        )
    }

    rematchEntry?.let { target ->
        RematchMediaDialog(
            entry = target,
            metadataManager = metadataManager,
            serverUrl = syncState.serverUrl,
            onDismiss = { rematchEntry = null }
        )
    }
}

@Composable
private fun FloatingCapsuleNavBar(
    activeTab: RootTab,
    onSelectTab: (RootTab) -> Unit
) {
    Surface(
        shape = CircleShape,
        color = MaterialTheme.colorScheme.surfaceContainerHigh.copy(alpha = 0.90f),
        tonalElevation = 8.dp,
        shadowElevation = 14.dp,
        border = BorderStroke(0.5.dp, MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            RootTab.entries.forEach { tab ->
                val selected = tab == activeTab
                val bgColor by animateColorAsState(
                    targetValue = if (selected) MaterialTheme.colorScheme.secondaryContainer else Color.Transparent,
                    label = "pillBg"
                )
                val fgColor by animateColorAsState(
                    targetValue = if (selected) MaterialTheme.colorScheme.onSecondaryContainer else MaterialTheme.colorScheme.onSurfaceVariant,
                    label = "pillFg"
                )
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(bgColor)
                        .clickable { onSelectTab(tab) }
                        .padding(horizontal = 14.dp, vertical = 9.dp),
                    contentAlignment = Alignment.Center
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Icon(
                            imageVector = tab.icon,
                            contentDescription = tab.label,
                            tint = fgColor,
                            modifier = Modifier.size(20.dp)
                        )
                        if (selected) {
                            Text(
                                text = tab.label,
                                color = fgColor,
                                style = MaterialTheme.typography.labelLarge,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun BackendStartupView(
    message: String,
    isError: Boolean,
    onRetry: () -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
            .navigationBarsPadding()
            .padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        if (!isError) {
            CircularProgressIndicator(modifier = Modifier.size(36.dp))
            Spacer(Modifier.height(16.dp))
        }
        Text(
            text = if (isError) "本地媒体引擎异常" else "正在准备原生媒体库",
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold
        )
        Spacer(Modifier.height(8.dp))
        Text(
            text = message,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        if (isError) {
            Spacer(Modifier.height(18.dp))
            Button(onClick = onRetry) { Text("重试启动") }
        }
    }
}

@Composable
private fun LibraryTabView(
    currentPath: String?,
    canGoBack: Boolean,
    onBack: () -> Unit,
    onRefresh: () -> Unit,
    onForceScrape: () -> Unit,
    isScraping: Boolean,
    sections: List<LibraryFolderSection>,
    isUsingCustomFolders: Boolean,
    selectedFilter: String?,
    onSelectFilter: (String?) -> Unit,
    drillItems: List<MediaEntry>,
    isLoading: Boolean,
    errorMessage: String?,
    playbackProgress: Map<String, PlaybackProgressEntry>,
    metadataMap: Map<String, MediaMetadata>,
    serverUrl: String,
    favoritedFolders: List<String>,
    gridState: LazyGridState,
    onItemClick: (MediaEntry) -> Unit,
    onResumeVideo: (String) -> Unit,
    onGoToAccount: () -> Unit,
    onOpenLibraryManager: () -> Unit,
    onToggleFavorite: (String) -> Unit
) {
    val resumeEntries = remember(playbackProgress) {
        playbackProgress.entries
            .filter { it.value.duration > 30.0 && it.value.position >= 3.0 }
            .sortedByDescending { it.value.updatedAt }
            .take(10)
    }
    val visibleSections = remember(sections, selectedFilter) {
        if (selectedFilter == null) sections
        else sections.filter { it.folderPath == selectedFilter }.ifEmpty { sections }
    }

    LazyVerticalGrid(
        columns = GridCells.Adaptive(minSize = 112.dp),
        state = gridState,
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 112.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
    ) {
        item(span = { GridItemSpan(maxLineSpan) }) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                if (canGoBack) {
                    FilledTonalIconButton(onClick = onBack, modifier = Modifier.size(38.dp)) {
                        Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = "返回")
                    }
                    Spacer(Modifier.width(10.dp))
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = if (canGoBack && currentPath != null) currentPath.substringAfterLast('/').ifEmpty { "媒体库" } else "媒体库",
                        style = MaterialTheme.typography.headlineMedium,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = currentPath ?: if (isUsingCustomFolders) "已收藏 ${sections.size} 个文件夹" else "自动片源视图",
                        style = MaterialTheme.typography.labelMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                if (canGoBack && currentPath != null && currentPath != "/") {
                    val isFav = favoritedFolders.contains(currentPath)
                    FilledTonalIconButton(
                        onClick = { onToggleFavorite(currentPath) },
                        modifier = Modifier.size(38.dp)
                    ) {
                        Icon(
                            imageVector = if (isFav) Icons.Rounded.Star else Icons.Rounded.StarBorder,
                            contentDescription = if (isFav) "移出媒体库" else "加入媒体库",
                            tint = if (isFav) Color(0xFFFFC107) else MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    Spacer(Modifier.width(8.dp))
                } else {
                    FilledTonalIconButton(
                        onClick = onForceScrape,
                        enabled = !isScraping,
                        modifier = Modifier.size(38.dp)
                    ) {
                        if (isScraping) {
                            CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                        } else {
                            Icon(Icons.Rounded.AutoAwesome, contentDescription = "重新刮削海报")
                        }
                    }
                    Spacer(Modifier.width(8.dp))
                    FilledTonalIconButton(onClick = onOpenLibraryManager, modifier = Modifier.size(38.dp)) {
                        Icon(Icons.Rounded.Bookmarks, contentDescription = "媒体库管理")
                    }
                    Spacer(Modifier.width(8.dp))
                }
                FilledTonalIconButton(onClick = onRefresh, modifier = Modifier.size(38.dp)) {
                    Icon(Icons.Rounded.Refresh, contentDescription = "刷新")
                }
            }
        }

        if (!canGoBack && resumeEntries.isNotEmpty()) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        text = "继续观看（云端同步）",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold
                    )
                    LazyRow(
                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        items(resumeEntries, key = { it.key }) { (path, entry) ->
                            val normPath = MediaLibraryRepository.normalizePath(path)
                            val parentNorm = MediaLibraryRepository.normalizePath(normPath.substringBeforeLast('/', ""))
                            val meta = metadataMap[normPath] ?: metadataMap[parentNorm]
                            val title = remember(path, meta) {
                                meta?.title?.takeIf { meta.matched && it.isNotBlank() }
                                    ?: MediaLibraryRepository.extractCleanTitle(path.substringAfterLast('/'))
                            }
                            val pct = (entry.position / entry.duration.coerceAtLeast(1.0)).toFloat().coerceIn(0f, 1f)
                            ElevatedCard(
                                onClick = { onResumeVideo(path) },
                                shape = RoundedCornerShape(18.dp),
                                modifier = Modifier
                                    .width(232.dp)
                                    .height(132.dp)
                            ) {
                                Box(modifier = Modifier.fillMaxSize()) {
                                    RemotePosterImage(
                                        relativePath = meta?.backdropPath ?: meta?.posterPath,
                                        serverUrl = serverUrl,
                                        modifier = Modifier.fillMaxSize(),
                                        fallback = {
                                            Box(
                                                modifier = Modifier
                                                    .fillMaxSize()
                                                    .background(
                                                        Brush.linearGradient(
                                                            listOf(Color(0xFF1E2D45), Color(0xFF0E1522))
                                                        )
                                                    )
                                            )
                                        }
                                    )
                                    Box(
                                        modifier = Modifier
                                            .fillMaxSize()
                                            .background(
                                                Brush.verticalGradient(
                                                    listOf(Color.Black.copy(alpha = 0.2f), Color.Black.copy(alpha = 0.86f))
                                                )
                                            )
                                    )
                                    Column(
                                        modifier = Modifier
                                            .fillMaxSize()
                                            .padding(12.dp)
                                    ) {
                                        Row(verticalAlignment = Alignment.CenterVertically) {
                                            Icon(
                                                Icons.Rounded.PlayArrow,
                                                contentDescription = null,
                                                tint = Color.White
                                            )
                                            Spacer(Modifier.weight(1f))
                                            Surface(
                                                shape = CircleShape,
                                                color = Color.Black.copy(alpha = 0.5f)
                                            ) {
                                                Text(
                                                    text = entry.device,
                                                    color = Color.White.copy(alpha = 0.9f),
                                                    style = MaterialTheme.typography.labelSmall,
                                                    maxLines = 1,
                                                    modifier = Modifier.padding(horizontal = 7.dp, vertical = 2.dp)
                                                )
                                            }
                                        }
                                        Spacer(Modifier.weight(1f))
                                        Text(
                                            text = title,
                                            color = Color.White,
                                            style = MaterialTheme.typography.titleSmall,
                                            fontWeight = FontWeight.SemiBold,
                                            maxLines = 2,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                        Spacer(Modifier.height(6.dp))
                                        LinearProgressIndicator(
                                            progress = { pct },
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .height(4.dp)
                                                .clip(CircleShape)
                                        )
                                        Spacer(Modifier.height(4.dp))
                                        Text(
                                            text = "${(pct * 100).toInt()}%",
                                            style = MaterialTheme.typography.labelSmall,
                                            color = Color.White.copy(alpha = 0.85f)
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        if (!canGoBack && sections.size > 1) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    item {
                        FilterChip(
                            selected = selectedFilter == null,
                            onClick = { onSelectFilter(null) },
                            label = { Text("全部 (${sections.size})") }
                        )
                    }
                    items(sections, key = { it.folderPath }) { sec ->
                        FilterChip(
                            selected = selectedFilter == sec.folderPath,
                            onClick = { onSelectFilter(sec.folderPath) },
                            label = { Text(sec.folderTitle) }
                        )
                    }
                }
            }
        }

        if (canGoBack) {
            if (isLoading && drillItems.isEmpty()) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Box(modifier = Modifier.fillMaxWidth().padding(vertical = 48.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator()
                    }
                }
            } else if (errorMessage != null && drillItems.isEmpty()) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    EmptyStateCard("加载失败", errorMessage, "重试", onRefresh)
                }
            } else if (drillItems.isEmpty()) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    EmptyStateCard("当前目录暂无片源", "返回上一级或刷新试试", "返回", onBack)
                }
            } else {
                items(drillItems, key = { it.path }) { entry ->
                    val meta = metadataMap[MediaLibraryRepository.normalizePath(entry.path)]
                    MediaPosterCard(entry = entry, metadata = meta, serverUrl = serverUrl, onClick = { onItemClick(entry) })
                }
            }
        } else {
            if (isLoading && sections.isEmpty()) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 48.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        CircularProgressIndicator()
                    }
                }
            } else if (errorMessage != null && sections.isEmpty()) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    EmptyStateCard(
                        title = "加载失败",
                        subtitle = errorMessage,
                        actionLabel = "重试",
                        onAction = onRefresh
                    )
                }
            } else if (sections.isEmpty()) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    EmptyStateCard(
                        title = "媒体库暂无片源",
                        subtitle = "请点击右上角「媒体库管理」挑选要收藏展示的文件夹，或在「我的」中添加云盘片源",
                        actionLabel = "前往配置",
                        onAction = onGoToAccount
                    )
                }
            } else {
                visibleSections.forEach { section ->
                    item(key = "header:${section.folderPath}", span = { GridItemSpan(maxLineSpan) }) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(top = 6.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = "${section.folderTitle} (${section.items.size})",
                                    style = MaterialTheme.typography.titleMedium,
                                    fontWeight = FontWeight.SemiBold
                                )
                                Text(
                                    text = section.folderPath,
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                            if (!isUsingCustomFolders) {
                                FilledTonalButton(
                                    onClick = onOpenLibraryManager,
                                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp)
                                ) {
                                    Text("选择文件夹", style = MaterialTheme.typography.labelMedium)
                                }
                            }
                        }
                    }

                    if (section.error != null) {
                        item(key = "err:${section.folderPath}", span = { GridItemSpan(maxLineSpan) }) {
                            Text(
                                text = "读取失败：${section.error}",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.error
                            )
                        }
                    } else if (section.items.isEmpty()) {
                        item(key = "empty:${section.folderPath}", span = { GridItemSpan(maxLineSpan) }) {
                            Text(
                                text = "该收藏文件夹暂无内容",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    } else {
                        items(section.items, key = { "${section.folderPath}::${it.path}" }) { entry ->
                            val meta = metadataMap[MediaLibraryRepository.normalizePath(entry.path)]
                            MediaPosterCard(entry = entry, metadata = meta, serverUrl = serverUrl, onClick = { onItemClick(entry) })
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun MediaPosterCard(
    entry: MediaEntry,
    metadata: MediaMetadata?,
    serverUrl: String,
    onClick: () -> Unit
) {
    val paletteColors = remember(entry.name) {
        val palettes = listOf(
            Color(0xFF1D353A) to Color(0xFF102024),
            Color(0xFF332645) to Color(0xFF1A1426),
            Color(0xFF20324D) to Color(0xFF121C2C),
            Color(0xFF3B2B23) to Color(0xFF1E1612)
        )
        palettes[kotlin.math.abs(entry.name.hashCode()) % palettes.size]
    }
    val shownTitle = metadata?.title?.takeIf { metadata.matched && it.isNotBlank() } ?: entry.cleanTitle

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Surface(
            shape = RoundedCornerShape(14.dp),
            tonalElevation = 2.dp,
            shadowElevation = 3.dp,
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(2f / 3f)
        ) {
            Box(modifier = Modifier.fillMaxSize()) {
                RemotePosterImage(
                    relativePath = metadata?.posterPath,
                    serverUrl = serverUrl,
                    modifier = Modifier.fillMaxSize(),
                    fallback = {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .background(Brush.linearGradient(listOf(paletteColors.first, paletteColors.second)))
                                .padding(12.dp)
                        ) {
                            Icon(
                                imageVector = when {
                                    entry.isDir -> Icons.Rounded.Folder
                                    entry.isVideo -> Icons.Rounded.Movie
                                    else -> Icons.Rounded.FolderOpen
                                },
                                contentDescription = null,
                                tint = Color.White.copy(alpha = 0.85f),
                                modifier = Modifier
                                    .align(Alignment.BottomStart)
                                    .size(26.dp)
                            )
                        }
                    }
                )

                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(6.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    val isColl = metadata?.isCollection == true || metadata?.mediaType == "collection"
                    val rating = metadata?.displayRating()
                    if (isColl) {
                        Surface(
                            shape = CircleShape,
                            color = MaterialTheme.colorScheme.primary.copy(alpha = 0.90f)
                        ) {
                            Text(
                                text = "合集",
                                color = MaterialTheme.colorScheme.onPrimary,
                                style = MaterialTheme.typography.labelSmall,
                                fontWeight = FontWeight.Bold,
                                modifier = Modifier.padding(horizontal = 7.dp, vertical = 2.dp)
                            )
                        }
                    } else if (rating != null) {
                        Surface(
                            shape = CircleShape,
                            color = Color.Black.copy(alpha = 0.65f)
                        ) {
                            Row(
                                modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(3.dp)
                            ) {
                                Icon(
                                    Icons.Rounded.Star,
                                    contentDescription = null,
                                    tint = Color(0xFFFFC107),
                                    modifier = Modifier.size(11.dp)
                                )
                                Text(
                                    text = rating,
                                    color = Color.White,
                                    style = MaterialTheme.typography.labelSmall,
                                    fontWeight = FontWeight.Bold
                                )
                            }
                        }
                    } else {
                        Spacer(Modifier.width(1.dp))
                    }

                    entry.badges.firstOrNull { it == "4K" || it == "HDR" || it == "DV" }?.let { topTag ->
                        Surface(
                            shape = CircleShape,
                            color = Color.Black.copy(alpha = 0.65f)
                        ) {
                            Text(
                                text = topTag,
                                color = Color.White,
                                style = MaterialTheme.typography.labelSmall,
                                fontWeight = FontWeight.Bold,
                                modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp)
                            )
                        }
                    }
                }
            }
        }

        Text(
            text = shownTitle,
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )

        val subtitleText = remember(metadata, entry) {
            if (metadata?.matched == true) {
                listOfNotNull(metadata.year, metadata.genres.firstOrNull()).joinToString(" · ")
            } else {
                entry.badges.firstOrNull() ?: if (entry.isDir) "文件夹" else MediaLibraryRepository.formatSize(entry.size)
            }
        }
        if (subtitleText.isNotEmpty()) {
            Text(
                text = subtitleText,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

private data class CollectionGroupTab(
    val id: String,
    val label: String,
    val items: List<MediaEntry>
)

@Composable
private fun MediaDetailOverlayScreen(
    entry: MediaEntry,
    repository: MediaLibraryRepository,
    metadataManager: MediaMetadataManager,
    syncState: SyncUiState,
    isFavorited: Boolean,
    onBack: () -> Unit,
    onPlayVideo: (String) -> Unit,
    onOpenChildDir: (MediaEntry) -> Unit,
    onOpenRematch: () -> Unit,
    onToggleFavorite: () -> Unit
) {
    val metadataMap by metadataManager.metadataMap.collectAsState()
    val meta = metadataMap[metadataManager.normalizePath(entry.path)]
    val scope = rememberCoroutineScope()

    var childItems by remember(entry.path) { mutableStateOf<List<MediaEntry>>(emptyList()) }
    var collectionGroups by remember(entry.path) { mutableStateOf<List<CollectionGroupTab>>(emptyList()) }
    var selectedGroupId by remember(entry.path) { mutableStateOf("__all__") }
    var versionDirs by remember(entry.path) { mutableStateOf<List<MediaEntry>>(emptyList()) }
    var selectedVersionPath by remember(entry.path) { mutableStateOf<String?>(null) }
    var versionItemsByPath by remember(entry.path) { mutableStateOf<Map<String, List<MediaEntry>>>(emptyMap()) }
    var isLoadingVersionItems by remember(entry.path) { mutableStateOf(false) }
    var isLoadingChildren by remember(entry.path) { mutableStateOf(false) }

    fun loadVersionDirIfNeeded(dir: MediaEntry) {
        if (versionItemsByPath.containsKey(dir.path)) return
        scope.launch {
            isLoadingVersionItems = true
            val allowAudio = dir.name.contains("有声剧")
            runCatching { repository.listDirectory(dir.path, refresh = false) }
                .onSuccess { raw ->
                    val sorted = MediaClassifier.sortEpisodes(
                        raw.filter { MediaClassifier.isDisplayableMedia(it, allowAudio = allowAudio) }
                    )
                    versionItemsByPath = versionItemsByPath + (dir.path to sorted)
                }
            isLoadingVersionItems = false
        }
    }

    LaunchedEffect(entry.path) {
        metadataManager.scrapeEntries(listOf(entry), repository, force = false)
        if (!entry.isDir) return@LaunchedEffect
        isLoadingChildren = true
        val rawList = runCatching { repository.listDirectory(entry.path, refresh = false) }.getOrNull()
        if (rawList != null) {
            val filtered = rawList.filter { MediaClassifier.isDisplayableMedia(it, allowAudio = false) }
            val currentMeta = metadataManager.getMetadata(entry.path)
            val isColl = currentMeta?.isCollection == true || currentMeta?.mediaType == "collection"
            val parentCtx = ScrapeParentContext(
                name = entry.name,
                collectionId = currentMeta?.tmdbId?.takeIf { currentMeta.isTmdbCollection },
                mediaType = currentMeta?.mediaType ?: if (isColl) "collection" else ""
            )

            if (isColl) {
                versionDirs = emptyList()
                selectedVersionPath = null
                versionItemsByPath = emptyMap()
                childItems = filtered

                val builtGroups = mutableListOf<CollectionGroupTab>()
                val groupedPaths = HashSet<String>()
                val flattened = mutableListOf<MediaEntry>()
                for (sub in filtered) {
                    if (sub.isDir && MediaClassifier.isCollectionGroupFolderName(sub.name)) {
                        val subRaw = runCatching { repository.listDirectory(sub.path, refresh = false) }.getOrNull() ?: continue
                        val subMedia = subRaw.filter { MediaClassifier.isDisplayableMedia(it, allowAudio = false) }
                        if (subMedia.size >= 2) {
                            builtGroups.add(CollectionGroupTab(sub.path, MediaClassifier.collectionGroupLabel(sub.name), subMedia))
                            groupedPaths.add(sub.path)
                            flattened.addAll(subMedia)
                        }
                    }
                }
                if (builtGroups.isNotEmpty()) {
                    val remaining = filtered.filter { it.path !in groupedPaths }
                    if (remaining.isNotEmpty()) {
                        builtGroups.add(CollectionGroupTab("__direct__", "正片/其他", remaining))
                        flattened.addAll(remaining)
                    }
                    collectionGroups = builtGroups
                    selectedGroupId = "__all__"
                    metadataManager.scrapeEntriesAsync(flattened, repository, force = false, parentContext = parentCtx)
                } else {
                    collectionGroups = emptyList()
                    metadataManager.scrapeEntriesAsync(filtered, repository, force = false, parentContext = parentCtx)
                }
            } else {
                collectionGroups = emptyList()
                val qDirs = filtered
                    .filter { it.isDir && MediaClassifier.isQualityVersionFolderName(it.name) }
                    .sortedWith(compareBy<MediaEntry> { MediaClassifier.qualityVersionPriority(it.name) }.thenBy { it.name.lowercase() })

                if (qDirs.isNotEmpty()) {
                    versionDirs = qDirs
                    val qPaths = qDirs.mapTo(HashSet()) { it.path }
                    val nonVersion = MediaClassifier.sortEpisodes(filtered.filter { it.path !in qPaths })
                    childItems = nonVersion

                    val firstDir = qDirs.first()
                    selectedVersionPath = firstDir.path
                    val allowAudio = firstDir.name.contains("有声剧")
                    runCatching { repository.listDirectory(firstDir.path, refresh = false) }
                        .onSuccess { firstRaw ->
                            val sortedFirst = MediaClassifier.sortEpisodes(
                                firstRaw.filter { MediaClassifier.isDisplayableMedia(it, allowAudio = allowAudio) }
                            )
                            versionItemsByPath = mapOf(firstDir.path to sortedFirst)
                        }

                    val nonVersionDirs = nonVersion.filter { it.isDir }
                    if (nonVersionDirs.isNotEmpty()) {
                        metadataManager.scrapeEntriesAsync(nonVersionDirs, repository, force = false, parentContext = parentCtx)
                    }
                } else {
                    versionDirs = emptyList()
                    selectedVersionPath = null
                    versionItemsByPath = emptyMap()
                    val sortedEp = MediaClassifier.sortEpisodes(filtered)
                    childItems = sortedEp
                    val subDirs = sortedEp.filter { it.isDir }
                    if (subDirs.isNotEmpty()) {
                        metadataManager.scrapeEntriesAsync(subDirs, repository, force = false, parentContext = parentCtx)
                    }
                }
            }
        }
        isLoadingChildren = false
    }

    val isCollectionItem = meta?.isCollection == true || meta?.mediaType == "collection"
    val displayedCollectionItems = remember(childItems, collectionGroups, selectedGroupId) {
        if (collectionGroups.isEmpty()) childItems
        else if (selectedGroupId == "__all__") collectionGroups.flatMap { it.items }
        else collectionGroups.firstOrNull { it.id == selectedGroupId }?.items ?: childItems
    }
    val activeVersionItems = remember(selectedVersionPath, versionItemsByPath) {
        selectedVersionPath?.let { versionItemsByPath[it] } ?: emptyList()
    }
    val playableVideos = remember(entry, childItems, versionDirs, activeVersionItems, versionItemsByPath) {
        if (entry.isVideo) listOf(entry)
        else if (versionDirs.isNotEmpty()) {
            val selectedVids = activeVersionItems.filter { it.isVideo }
            if (selectedVids.isNotEmpty()) selectedVids
            else versionDirs.flatMap { versionItemsByPath[it.path].orEmpty() }.filter { it.isVideo }
        } else childItems.filter { it.isVideo }
    }
    val primaryPlayable = remember(entry, playableVideos, meta, versionDirs, syncState.playbackProgress) {
        if (entry.isVideo) entry
        else if (playableVideos.isEmpty()) null
        else if (meta?.mediaType == "tv" || playableVideos.size >= 3 || versionDirs.isNotEmpty()) {
            val inProgress = playableVideos.mapNotNull { v ->
                val p = syncState.playbackProgress[v.path] ?: return@mapNotNull null
                if (p.position >= 3.0 && (p.duration <= 0.0 || p.position < p.duration - 30.0)) v to p.updatedAt else null
            }.maxByOrNull { it.second }?.first
            inProgress ?: MediaClassifier.sortEpisodes(playableVideos).firstOrNull()
        } else {
            playableVideos.maxByOrNull { it.size }
        }
    }
    val savedProgress = remember(primaryPlayable, syncState.playbackProgress) {
        primaryPlayable?.let { syncState.playbackProgress[it.path] }?.takeIf {
            it.position >= 3.0 && (it.duration <= 0.0 || it.position < it.duration - 30.0)
        }
    }

    Surface(
        modifier = Modifier.fillMaxSize(),
        color = MaterialTheme.colorScheme.background
    ) {
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(bottom = 42.dp)
        ) {
            item {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(290.dp)
                ) {
                    RemotePosterImage(
                        relativePath = meta?.backdropPath ?: meta?.posterPath,
                        serverUrl = syncState.serverUrl,
                        modifier = Modifier.fillMaxSize(),
                        fallback = {
                            Box(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .background(
                                        Brush.linearGradient(
                                            listOf(Color(0xFF1F2D45), Color(0xFF0E1420))
                                        )
                                    )
                            )
                        }
                    )
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(
                                Brush.verticalGradient(
                                    listOf(
                                        Color.Black.copy(alpha = 0.25f),
                                        Color.Black.copy(alpha = 0.45f),
                                        MaterialTheme.colorScheme.background
                                    )
                                )
                            )
                    )

                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .statusBarsPadding()
                            .padding(horizontal = 12.dp, vertical = 8.dp),
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        FilledTonalIconButton(onClick = onBack) {
                            Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = "返回")
                        }
                        if (entry.isDir) {
                            FilledTonalIconButton(onClick = onToggleFavorite) {
                                Icon(
                                    if (isFavorited) Icons.Rounded.Star else Icons.Rounded.StarBorder,
                                    contentDescription = "收藏",
                                    tint = if (isFavorited) Color(0xFFFFC107) else MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                    }

                    Row(
                        modifier = Modifier
                            .align(Alignment.BottomStart)
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.Bottom,
                        horizontalArrangement = Arrangement.spacedBy(14.dp)
                    ) {
                        Surface(
                            shape = RoundedCornerShape(12.dp),
                            shadowElevation = 8.dp,
                            modifier = Modifier
                                .width(100.dp)
                                .height(150.dp)
                        ) {
                            RemotePosterImage(
                                relativePath = meta?.posterPath,
                                serverUrl = syncState.serverUrl,
                                modifier = Modifier.fillMaxSize(),
                                fallback = {
                                    Box(
                                        modifier = Modifier
                                            .fillMaxSize()
                                            .background(MaterialTheme.colorScheme.surfaceContainerHigh),
                                        contentAlignment = Alignment.Center
                                    ) {
                                        Icon(Icons.Rounded.Movie, contentDescription = null, modifier = Modifier.size(32.dp))
                                    }
                                }
                            )
                        }

                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(
                                text = meta?.title?.takeIf { meta.matched && it.isNotBlank() } ?: entry.cleanTitle,
                                style = MaterialTheme.typography.titleLarge,
                                fontWeight = FontWeight.Bold,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis
                            )
                            meta?.originalTitle?.takeIf { it.isNotBlank() && it != meta.title }?.let { orig ->
                                Text(
                                    text = orig,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                            Row(
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                meta?.displayRating()?.let { rating ->
                                    Text(
                                        text = "★ $rating",
                                        style = MaterialTheme.typography.labelLarge,
                                        color = Color(0xFFFFA000),
                                        fontWeight = FontWeight.Bold
                                    )
                                }
                                meta?.year?.takeIf { it.isNotBlank() }?.let {
                                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                meta?.displayRuntime()?.let {
                                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                            meta?.director?.takeIf { it.isNotBlank() }?.let { dir ->
                                Text(
                                    text = "导演：$dir",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                    }
                }
            }

            if (meta != null && meta.genres.isNotEmpty()) {
                item {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 6.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        items(meta.genres.take(5)) { g ->
                            Surface(
                                shape = CircleShape,
                                color = MaterialTheme.colorScheme.secondaryContainer
                            ) {
                                Text(
                                    text = g,
                                    style = MaterialTheme.typography.labelMedium,
                                    color = MaterialTheme.colorScheme.onSecondaryContainer,
                                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 5.dp)
                                )
                            }
                        }
                    }
                }
            }

            item {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    if (!isCollectionItem) {
                        Button(
                            onClick = {
                                primaryPlayable?.let { onPlayVideo(it.path) }
                            },
                            enabled = primaryPlayable != null,
                            modifier = Modifier.weight(1f)
                        ) {
                            Icon(Icons.Rounded.PlayArrow, contentDescription = null)
                            Spacer(Modifier.width(6.dp))
                            Text(
                                text = if (savedProgress != null) "继续观看" else "立即播放",
                                fontWeight = FontWeight.SemiBold
                            )
                        }
                    }
                    OutlinedButton(
                        onClick = onOpenRematch,
                        modifier = if (isCollectionItem) Modifier.fillMaxWidth() else Modifier
                    ) {
                        Icon(Icons.Rounded.AutoAwesome, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("修正匹配")
                    }
                }
            }

            meta?.overview?.takeIf { it.isNotBlank() }?.let { overview ->
                item {
                    Column(
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Text("剧情简介", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                        Text(
                            text = overview,
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
            }

            if (meta != null && meta.cast.isNotEmpty()) {
                item {
                    Column(
                        modifier = Modifier.padding(top = 10.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        Text(
                            text = "演职员表",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold,
                            modifier = Modifier.padding(horizontal = 16.dp)
                        )
                        LazyRow(
                            contentPadding = PaddingValues(horizontal = 16.dp),
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            items(meta.cast, key = { "${it.id}-${it.name}" }) { person ->
                                Column(
                                    modifier = Modifier.width(74.dp),
                                    verticalArrangement = Arrangement.spacedBy(4.dp)
                                ) {
                                    Surface(
                                        shape = RoundedCornerShape(10.dp),
                                        modifier = Modifier
                                            .width(74.dp)
                                            .height(94.dp)
                                    ) {
                                        RemotePosterImage(
                                            relativePath = person.profilePath,
                                            serverUrl = syncState.serverUrl,
                                            modifier = Modifier.fillMaxSize(),
                                            fallback = {
                                                Box(
                                                    modifier = Modifier
                                                        .fillMaxSize()
                                                        .background(MaterialTheme.colorScheme.surfaceContainerHigh),
                                                    contentAlignment = Alignment.Center
                                                ) {
                                                    Icon(
                                                        Icons.Rounded.Person,
                                                        contentDescription = null,
                                                        tint = MaterialTheme.colorScheme.onSurfaceVariant
                                                    )
                                                }
                                            }
                                        )
                                    }
                                    Text(
                                        text = person.name,
                                        style = MaterialTheme.typography.labelMedium,
                                        fontWeight = FontWeight.SemiBold,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis
                                    )
                                    if (person.character.isNotBlank()) {
                                        Text(
                                            text = person.character,
                                            style = MaterialTheme.typography.labelSmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            if (entry.isDir) {
                item {
                    val heading = when {
                        isCollectionItem -> "合集影片 (${displayedCollectionItems.size})"
                        versionDirs.isNotEmpty() -> "版本与剧集 (${activeVersionItems.size})"
                        meta?.mediaType == "tv" -> "选集列表 (${childItems.size})"
                        else -> "片源内容 (${childItems.size})"
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 6.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = heading,
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold
                        )
                        if (isLoadingChildren || isLoadingVersionItems) {
                            Spacer(Modifier.width(10.dp))
                            CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                        }
                    }
                }
                if (isCollectionItem) {
                    if (collectionGroups.isNotEmpty()) {
                        item {
                            val totalCount = collectionGroups.sumOf { it.items.size }
                            LazyRow(
                                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 4.dp),
                                horizontalArrangement = Arrangement.spacedBy(8.dp)
                            ) {
                                item {
                                    FilterChip(
                                        selected = selectedGroupId == "__all__",
                                        onClick = { selectedGroupId = "__all__" },
                                        label = { Text("全部 ($totalCount)") }
                                    )
                                }
                                items(collectionGroups, key = { it.id }) { grp ->
                                    FilterChip(
                                        selected = selectedGroupId == grp.id,
                                        onClick = { selectedGroupId = grp.id },
                                        label = { Text("${grp.label} (${grp.items.size})") }
                                    )
                                }
                            }
                        }
                    }
                    val rows = displayedCollectionItems.chunked(3)
                    items(rows) { rowItems ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 8.dp),
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            rowItems.forEach { child ->
                                val childMeta = metadataMap[metadataManager.normalizePath(child.path)]
                                Box(modifier = Modifier.weight(1f)) {
                                    MediaPosterCard(
                                        entry = child,
                                        metadata = childMeta,
                                        serverUrl = syncState.serverUrl,
                                        onClick = { onOpenChildDir(child) }
                                    )
                                }
                            }
                            repeat(3 - rowItems.size) {
                                Spacer(modifier = Modifier.weight(1f))
                            }
                        }
                    }
                } else if (versionDirs.isNotEmpty()) {
                    item {
                        LazyRow(
                            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 4.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            items(versionDirs, key = { it.path }) { dir ->
                                FilterChip(
                                    selected = selectedVersionPath == dir.path,
                                    onClick = {
                                        selectedVersionPath = dir.path
                                        loadVersionDirIfNeeded(dir)
                                    },
                                    label = { Text(MediaClassifier.qualityVersionLabel(dir.name)) }
                                )
                            }
                        }
                    }
                    items(activeVersionItems, key = { it.path }) { child ->
                        DetailChildCardRow(
                            child = child,
                            childMeta = metadataMap[metadataManager.normalizePath(child.path)],
                            serverUrl = syncState.serverUrl,
                            onClick = {
                                if (child.isDir) onOpenChildDir(child)
                                else if (child.isVideo || MediaClassifier.isAudioFile(child.name)) onPlayVideo(child.path)
                            }
                        )
                    }
                    if (childItems.isNotEmpty()) {
                        item {
                            Text(
                                text = "其他片源 (${childItems.size})",
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold,
                                modifier = Modifier.padding(start = 16.dp, top = 10.dp, bottom = 4.dp)
                            )
                        }
                        items(childItems, key = { "extra_${it.path}" }) { child ->
                            DetailChildCardRow(
                                child = child,
                                childMeta = metadataMap[metadataManager.normalizePath(child.path)],
                                serverUrl = syncState.serverUrl,
                                onClick = {
                                    if (child.isDir) onOpenChildDir(child)
                                    else if (child.isVideo || MediaClassifier.isAudioFile(child.name)) onPlayVideo(child.path)
                                }
                            )
                        }
                    }
                } else {
                    items(childItems, key = { it.path }) { child ->
                        DetailChildCardRow(
                            child = child,
                            childMeta = metadataMap[metadataManager.normalizePath(child.path)],
                            serverUrl = syncState.serverUrl,
                            onClick = {
                                if (child.isDir) onOpenChildDir(child)
                                else if (child.isVideo || MediaClassifier.isAudioFile(child.name)) onPlayVideo(child.path)
                            }
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun DetailChildCardRow(
    child: MediaEntry,
    childMeta: MediaMetadata?,
    serverUrl: String,
    onClick: () -> Unit
) {
    ElevatedCard(
        onClick = onClick,
        shape = RoundedCornerShape(14.dp),
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
    ) {
        Row(
            modifier = Modifier.padding(12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            if (childMeta?.posterPath != null && childMeta.matched) {
                Surface(
                    shape = RoundedCornerShape(6.dp),
                    modifier = Modifier
                        .width(38.dp)
                        .height(54.dp)
                ) {
                    RemotePosterImage(
                        relativePath = childMeta.posterPath,
                        serverUrl = serverUrl,
                        modifier = Modifier.fillMaxSize(),
                        fallback = {}
                    )
                }
            } else {
                Icon(
                    imageVector = if (child.isDir) Icons.Rounded.Folder else if (child.isVideo) Icons.Rounded.PlayArrow else Icons.Rounded.FolderOpen,
                    contentDescription = null,
                    tint = if (child.isVideo) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = childMeta?.title?.takeIf { childMeta.matched && it.isNotBlank() } ?: child.cleanTitle,
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Text(
                    text = child.name,
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            if (!child.isDir && child.size > 0L) {
                Text(
                    text = MediaLibraryRepository.formatSize(child.size),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

@Composable
private fun RematchMediaDialog(
    entry: MediaEntry,
    metadataManager: MediaMetadataManager,
    serverUrl: String,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var query by remember { mutableStateOf(entry.cleanTitle) }
    var results by remember { mutableStateOf<List<MediaSearchCandidate>>(emptyList()) }
    var isSearching by remember { mutableStateOf(false) }
    var isApplying by remember { mutableStateOf(false) }

    fun doSearch() {
        val q = query.trim()
        if (q.isEmpty()) return
        scope.launch {
            isSearching = true
            results = runCatching { metadataManager.searchCandidates(q) }.getOrDefault(emptyList())
            isSearching = false
        }
    }

    LaunchedEffect(Unit) {
        doSearch()
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth(0.92f)
                .height(540.dp),
            shape = RoundedCornerShape(24.dp),
            tonalElevation = 6.dp
        ) {
            Column(modifier = Modifier.padding(18.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        text = "修正影片匹配",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Rounded.Close, contentDescription = "关闭")
                    }
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    OutlinedTextField(
                        value = query,
                        onValueChange = { query = it },
                        placeholder = { Text("输入片名搜索 TMDB") },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                        keyboardActions = KeyboardActions(onSearch = { doSearch() }),
                        modifier = Modifier.weight(1f)
                    )
                    Button(onClick = { doSearch() }, enabled = !isSearching && query.isNotBlank()) {
                        Text("搜索")
                    }
                }

                Spacer(Modifier.height(12.dp))

                if (isSearching || isApplying) {
                    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator()
                    }
                } else {
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(results, key = { "${it.mediaType}-${it.tmdbId}" }) { cand ->
                            OutlinedCard(
                                onClick = {
                                    scope.launch {
                                        isApplying = true
                                        runCatching {
                                            metadataManager.rematch(entry.path, cand.mediaType, cand.tmdbId)
                                        }.onSuccess {
                                            onDismiss()
                                        }.onFailure { err ->
                                            Toast.makeText(context, err.message ?: "匹配失败", Toast.LENGTH_SHORT).show()
                                            isApplying = false
                                        }
                                    }
                                },
                                shape = RoundedCornerShape(14.dp)
                            ) {
                                Row(
                                    modifier = Modifier.padding(10.dp),
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Surface(
                                        shape = RoundedCornerShape(6.dp),
                                        modifier = Modifier
                                            .width(46.dp)
                                            .height(68.dp)
                                    ) {
                                        RemotePosterImage(
                                            relativePath = cand.posterPath,
                                            serverUrl = serverUrl,
                                            modifier = Modifier.fillMaxSize(),
                                            fallback = {}
                                        )
                                    }
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                        Text(
                                            text = "${cand.title}${if (cand.year.isNotBlank()) " (${cand.year})" else ""}",
                                            style = MaterialTheme.typography.titleSmall,
                                            fontWeight = FontWeight.SemiBold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                        Text(
                                            text = if (cand.mediaType == "tv") "剧集" else "电影",
                                            style = MaterialTheme.typography.labelSmall,
                                            color = MaterialTheme.colorScheme.primary
                                        )
                                        if (cand.overview.isNotBlank()) {
                                            Text(
                                                text = cand.overview,
                                                style = MaterialTheme.typography.bodySmall,
                                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                                maxLines = 2,
                                                overflow = TextOverflow.Ellipsis
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun FilesTabView(
    currentPath: String,
    canGoBack: Boolean,
    onBack: () -> Unit,
    onRefresh: () -> Unit,
    items: List<MediaEntry>,
    isLoading: Boolean,
    errorMessage: String?,
    favoritedFolders: List<String>,
    onToggleFavorite: (String) -> Unit,
    listState: LazyListState,
    onItemClick: (MediaEntry) -> Unit
) {
    LazyColumn(
        state = listState,
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 112.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
    ) {
        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                if (canGoBack) {
                    FilledTonalIconButton(onClick = onBack, modifier = Modifier.size(38.dp)) {
                        Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = "返回")
                    }
                    Spacer(Modifier.width(10.dp))
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = "文件浏览",
                        style = MaterialTheme.typography.headlineMedium,
                        fontWeight = FontWeight.Bold
                    )
                    Text(
                        text = currentPath,
                        style = MaterialTheme.typography.labelMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                if (currentPath != "/") {
                    val isFav = favoritedFolders.contains(currentPath)
                    FilledTonalIconButton(
                        onClick = { onToggleFavorite(currentPath) },
                        modifier = Modifier.size(38.dp)
                    ) {
                        Icon(
                            imageVector = if (isFav) Icons.Rounded.Star else Icons.Rounded.StarBorder,
                            contentDescription = if (isFav) "移出媒体库" else "加入媒体库",
                            tint = if (isFav) Color(0xFFFFC107) else MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    Spacer(Modifier.width(8.dp))
                }
                FilledTonalIconButton(onClick = onRefresh, modifier = Modifier.size(38.dp)) {
                    Icon(Icons.Rounded.Refresh, contentDescription = "刷新")
                }
            }
        }

        if (isLoading && items.isEmpty()) {
            item {
                Box(modifier = Modifier.fillMaxWidth().padding(40.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
            }
        } else if (errorMessage != null && items.isEmpty()) {
            item {
                EmptyStateCard("目录读取失败", errorMessage, "重试", onRefresh)
            }
        } else {
            items(items, key = { it.path }) { entry ->
                FileRowCard(
                    entry = entry,
                    isFavorited = entry.isDir && favoritedFolders.contains(entry.path),
                    onToggleFavorite = if (entry.isDir) ({ onToggleFavorite(entry.path) }) else null,
                    onClick = { onItemClick(entry) }
                )
            }
        }
    }
}

@Composable
private fun FileRowCard(
    entry: MediaEntry,
    isFavorited: Boolean = false,
    onToggleFavorite: (() -> Unit)? = null,
    onClick: () -> Unit
) {
    ElevatedCard(
        onClick = onClick,
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.elevatedCardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow),
        modifier = Modifier.fillMaxWidth()
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Surface(
                shape = RoundedCornerShape(12.dp),
                color = MaterialTheme.colorScheme.secondaryContainer,
                modifier = Modifier.size(42.dp)
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(
                        imageVector = if (entry.isDir) Icons.Rounded.Folder else Icons.Rounded.Movie,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSecondaryContainer
                    )
                }
            }
            Spacer(Modifier.width(12.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = entry.name,
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.Medium,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis
                )
                val meta = buildList {
                    if (entry.isDir && isFavorited) add("已在媒体库")
                    if (entry.badges.isNotEmpty()) add(entry.badges.joinToString(" · "))
                    if (!entry.isDir && entry.size > 0) add(MediaLibraryRepository.formatSize(entry.size))
                }.joinToString(" · ")
                if (meta.isNotEmpty()) {
                    Text(
                        text = meta,
                        style = MaterialTheme.typography.labelSmall,
                        color = if (isFavorited) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
            if (entry.isDir && onToggleFavorite != null) {
                IconButton(onClick = onToggleFavorite) {
                    Icon(
                        imageVector = if (isFavorited) Icons.Rounded.Star else Icons.Rounded.StarBorder,
                        contentDescription = if (isFavorited) "移出媒体库" else "加入媒体库",
                        tint = if (isFavorited) Color(0xFFFFC107) else MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
            } else if (entry.isDir) {
                Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
            } else if (entry.isVideo) {
                Icon(Icons.Rounded.PlayArrow, contentDescription = "播放", tint = MaterialTheme.colorScheme.primary)
            }
        }
    }
}

@Composable
private fun SearchTabView(
    query: String,
    onQueryChange: (String) -> Unit,
    onSearch: () -> Unit,
    results: List<MediaEntry>,
    isLoading: Boolean,
    hasExecuted: Boolean,
    favoritedFolders: List<String>,
    onToggleFavorite: (String) -> Unit,
    listState: LazyListState,
    onItemClick: (MediaEntry) -> Unit
) {
    val focusManager = LocalFocusManager.current
    LazyColumn(
        state = listState,
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 112.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
    ) {
        item {
            Text(
                text = "搜索影视",
                style = MaterialTheme.typography.headlineMedium,
                fontWeight = FontWeight.Bold,
                modifier = Modifier.padding(vertical = 8.dp)
            )
            OutlinedTextField(
                value = query,
                onValueChange = onQueryChange,
                placeholder = { Text("输入片名、系列或 4K/原盘关键字…") },
                leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null) },
                trailingIcon = {
                    if (query.isNotEmpty()) {
                        IconButton(onClick = { onQueryChange("") }) {
                            Icon(Icons.Rounded.Close, contentDescription = "清空")
                        }
                    }
                },
                singleLine = true,
                shape = CircleShape,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = {
                    focusManager.clearFocus()
                    onSearch()
                }),
                modifier = Modifier.fillMaxWidth()
            )
            Spacer(Modifier.height(8.dp))
            Button(
                onClick = {
                    focusManager.clearFocus()
                    onSearch()
                },
                enabled = query.isNotBlank() && !isLoading,
                shape = CircleShape,
                modifier = Modifier.fillMaxWidth()
            ) {
                Text(if (isLoading) "正在全库检索…" else "搜索")
            }
        }

        if (isLoading) {
            item {
                Box(modifier = Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
            }
        } else if (hasExecuted && results.isEmpty()) {
            item {
                EmptyStateCard("未找到匹配资源", "换个关键词试试，或先在媒体库刷新目录", "重新搜索", onSearch)
            }
        } else {
            items(results, key = { it.path }) { entry ->
                FileRowCard(
                    entry = entry,
                    isFavorited = entry.isDir && favoritedFolders.contains(entry.path),
                    onToggleFavorite = if (entry.isDir) ({ onToggleFavorite(entry.path) }) else null,
                    onClick = { onItemClick(entry) }
                )
            }
        }
    }
}

@Composable
private fun AccountTabView(
    syncState: SyncUiState,
    storages: List<MediaStorageItem>,
    storagesLoading: Boolean,
    listState: LazyListState,
    onSyncNow: () -> Unit,
    onOpenSyncDialog: () -> Unit,
    onOpenLibraryManager: () -> Unit,
    onRemoveLibraryFolder: (String) -> Unit,
    onOpenAddStorage: () -> Unit,
    onReauthQuark: (MediaStorageItem) -> Unit,
    onToggleStorage: (MediaStorageItem) -> Unit,
    onDeleteStorage: (MediaStorageItem) -> Unit,
    onOpenAdvancedConsole: () -> Unit
) {
    val timeFmt = remember { SimpleDateFormat("MM-dd HH:mm", Locale.getDefault()) }

    LazyColumn(
        state = listState,
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 112.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
    ) {
        item {
            Text(
                text = "账号与片源",
                style = MaterialTheme.typography.headlineMedium,
                fontWeight = FontWeight.Bold,
                modifier = Modifier.padding(vertical = 8.dp)
            )
        }

        // Cloud Sync Account Card
        item {
            ElevatedCard(shape = RoundedCornerShape(22.dp), modifier = Modifier.fillMaxWidth()) {
                Column(
                    modifier = Modifier.padding(18.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Surface(
                            shape = CircleShape,
                            color = MaterialTheme.colorScheme.primaryContainer,
                            modifier = Modifier.size(44.dp)
                        ) {
                            Box(contentAlignment = Alignment.Center) {
                                Icon(
                                    imageVector = if (syncState.isSignedIn) Icons.Rounded.CloudDone else Icons.Rounded.CloudOff,
                                    contentDescription = null,
                                    tint = MaterialTheme.colorScheme.onPrimaryContainer
                                )
                            }
                        }
                        Spacer(Modifier.width(12.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = if (syncState.isSignedIn) syncState.email else "未登录云同步账号",
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.SemiBold
                            )
                            Text(
                                text = syncState.statusMessage,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }

                    if (syncState.isSignedIn) {
                        val lastTime = syncState.lastSyncTimeSec?.let { timeFmt.format(Date(it * 1000L)) } ?: "尚未同步"
                        Text(
                            text = "${syncState.serverUrl} · 快照 #${syncState.lastRevision} · 上次同步 $lastTime",
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }

                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                        if (syncState.isSignedIn) {
                            Button(
                                onClick = onSyncNow,
                                enabled = !syncState.isSyncing,
                                modifier = Modifier.weight(1f)
                            ) {
                                Icon(Icons.Rounded.Sync, contentDescription = null, modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(6.dp))
                                Text("立即同步")
                            }
                        }
                        FilledTonalButton(
                            onClick = onOpenSyncDialog,
                            modifier = Modifier.weight(1f)
                        ) {
                            Text(if (syncState.isSignedIn) "管理账号" else "登录 / 注册")
                        }
                    }
                }
            }
        }

        // Logged-in Devices
        if (syncState.isSignedIn && syncState.devices.isNotEmpty()) {
            item {
                OutlinedCard(shape = RoundedCornerShape(20.dp), modifier = Modifier.fillMaxWidth()) {
                    Column(
                        modifier = Modifier.padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Rounded.Devices, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                            Spacer(Modifier.width(8.dp))
                            Text(
                                text = "已登录设备 (${syncState.devices.size})",
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold
                            )
                        }
                        syncState.devices.forEach { dev ->
                            val tag = if (dev.isCurrent) " · 本机" else ""
                            Text(
                                text = "${dev.deviceName} (${dev.platform})$tag · ${timeFmt.format(Date(dev.lastSeenAt * 1000L))}",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                }
            }
        }

        // Media Library Management Section
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Icon(Icons.Rounded.Bookmarks, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                Spacer(Modifier.width(8.dp))
                Text(
                    text = "媒体库管理 (${syncState.libraryFolders.size})",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.weight(1f)
                )
                FilledTonalButton(onClick = onOpenLibraryManager) {
                    Icon(Icons.Rounded.CreateNewFolder, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("管理文件夹")
                }
            }
        }

        if (syncState.libraryFolders.isEmpty()) {
            item {
                EmptyStateCard(
                    title = "当前使用默认媒体库视图",
                    subtitle = "点击右上角「管理文件夹」勾选任意云盘目录加入媒体库，支持自动云同步至 Mac 与 iPad",
                    actionLabel = "选择文件夹",
                    onAction = onOpenLibraryManager
                )
            }
        } else {
            items(syncState.libraryFolders, key = { "lib::$it" }) { folderPath ->
                ElevatedCard(shape = RoundedCornerShape(18.dp), modifier = Modifier.fillMaxWidth()) {
                    Row(
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(Icons.Rounded.Star, contentDescription = null, tint = Color(0xFFFFC107))
                        Spacer(Modifier.width(10.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = folderPath.substringAfterLast('/').ifEmpty { folderPath },
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold
                            )
                            Text(
                                text = folderPath,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                        IconButton(onClick = { onRemoveLibraryFolder(folderPath) }) {
                            Icon(
                                Icons.Rounded.DeleteOutline,
                                contentDescription = "移出媒体库",
                                tint = MaterialTheme.colorScheme.error
                            )
                        }
                    }
                }
            }
        }

        // Storage Sources Header
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Icon(Icons.Rounded.Storage, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                Spacer(Modifier.width(8.dp))
                Text(
                    text = "存储片源 (${storages.size})",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.weight(1f)
                )
                FilledTonalButton(onClick = onOpenAddStorage) {
                    Icon(Icons.Rounded.Add, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("添加片源")
                }
            }
        }

        if (storagesLoading && storages.isEmpty()) {
            item {
                Box(modifier = Modifier.fillMaxWidth().padding(20.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(modifier = Modifier.size(24.dp))
                }
            }
        } else if (storages.isEmpty()) {
            item {
                EmptyStateCard(
                    title = "暂无已挂载存储",
                    subtitle = "登录云同步后将自动恢复已保存片源，或点击右上角添加",
                    actionLabel = "添加片源",
                    onAction = onOpenAddStorage
                )
            }
        } else {
            items(storages, key = { it.id }) { storage ->
                ElevatedCard(shape = RoundedCornerShape(18.dp), modifier = Modifier.fillMaxWidth()) {
                    Row(
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = storage.mountPath,
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold
                            )
                            val detail = buildString {
                                append(storage.driver)
                                if (storage.remark.isNotBlank()) append(" · ${storage.remark}")
                                if (storage.status.isNotBlank()) append(" · ${storage.status}")
                            }
                            Text(
                                text = detail,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                        if (storage.driver == "Quark" || storage.driver == "115 Cloud") {
                            IconButton(onClick = { onReauthQuark(storage) }) {
                                Icon(
                                    Icons.Rounded.QrCodeScanner,
                                    contentDescription = if (storage.driver == "115 Cloud") "扫码更新 115 授权" else "扫码更新夸克授权",
                                    tint = MaterialTheme.colorScheme.primary
                                )
                            }
                        }
                        Switch(
                            checked = !storage.disabled,
                            onCheckedChange = { onToggleStorage(storage) }
                        )
                        IconButton(onClick = { onDeleteStorage(storage) }) {
                            Icon(
                                Icons.Rounded.DeleteOutline,
                                contentDescription = "删除片源",
                                tint = MaterialTheme.colorScheme.error
                            )
                        }
                    }
                }
            }
        }

        // Hidden Advanced Console
        item {
            OutlinedButton(
                onClick = onOpenAdvancedConsole,
                shape = RoundedCornerShape(14.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 6.dp)
            ) {
                Icon(Icons.Rounded.Settings, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text("高级：打开内置 OpenList 后台控制台")
            }
        }
    }
}

@Composable
private fun EmptyStateCard(
    title: String,
    subtitle: String,
    actionLabel: String,
    onAction: () -> Unit
) {
    OutlinedCard(shape = RoundedCornerShape(20.dp), modifier = Modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Text(text = title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Text(
                text = subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Spacer(Modifier.height(4.dp))
            FilledTonalButton(onClick = onAction) { Text(actionLabel) }
        }
    }
}

@Composable
private fun AddStorageDialog(
    existingMounts: List<String>,
    onDismiss: () -> Unit,
    onAddQuark: suspend (mountPath: String, cookie: String, rootId: String, remark: String) -> Unit,
    onAdd115: suspend (mountPath: String, cookie: String, source: String, rootId: String, remark: String) -> Unit,
    onAddWebDav: (mountPath: String, address: String, username: String, password: String, remark: String) -> Unit
) {
    val scope = rememberCoroutineScope()
    var driver by remember { mutableStateOf("Quark") }
    var source115 by remember { mutableStateOf(OneOneFiveLoginSource.TV) }
    var mountPath by remember {
        mutableStateOf(if (existingMounts.contains("/Quark-Web")) "/Quark-2" else "/Quark-Web")
    }
    var remark by remember { mutableStateOf("") }
    var showManualCookie by remember { mutableStateOf(false) }
    var cookie by remember { mutableStateOf("") }
    var rootId by remember { mutableStateOf("0") }
    var address by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("添加存储片源") },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(
                        selected = driver == "Quark",
                        onClick = {
                            driver = "Quark"
                            cookie = ""
                            if (mountPath == "/WebDAV" || mountPath.startsWith("/115")) {
                                mountPath = if (existingMounts.contains("/Quark-Web")) "/Quark-2" else "/Quark-Web"
                            }
                        },
                        label = { Text("夸克网盘") }
                    )
                    FilterChip(
                        selected = driver == "115 Cloud",
                        onClick = {
                            driver = "115 Cloud"
                            cookie = ""
                            if (mountPath == "/WebDAV" || mountPath.startsWith("/Quark")) {
                                mountPath = if (existingMounts.contains("/115-Cloud")) "/115-Cloud-2" else "/115-Cloud"
                            }
                        },
                        label = { Text("115 网盘") }
                    )
                    FilterChip(
                        selected = driver == "WebDav",
                        onClick = {
                            driver = "WebDav"
                            if (mountPath.startsWith("/Quark") || mountPath.startsWith("/115")) mountPath = "/WebDAV"
                        },
                        label = { Text("WebDAV") }
                    )
                }
                OutlinedTextField(
                    value = mountPath,
                    onValueChange = { mountPath = it },
                    label = { Text("挂载路径") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = remark,
                    onValueChange = { remark = it },
                    label = { Text("备注（可选）") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                when (driver) {
                    "Quark" -> {
                        QuarkQrLoginPanel(
                            onCookieCaptured = { capturedCookie, _ ->
                                busy = true
                                try {
                                    onAddQuark(mountPath, capturedCookie, rootId, remark)
                                } finally {
                                    busy = false
                                }
                            }
                        )
                        TextButton(
                            onClick = { showManualCookie = !showManualCookie },
                            modifier = Modifier.align(Alignment.Start)
                        ) {
                            Text(if (showManualCookie) "收起手动输入 Cookie" else "高级：手动粘贴 Cookie")
                        }
                        if (showManualCookie) {
                            OutlinedTextField(
                                value = cookie,
                                onValueChange = { cookie = it },
                                label = { Text("夸克 Cookie") },
                                minLines = 3,
                                maxLines = 5,
                                modifier = Modifier.fillMaxWidth()
                            )
                            OutlinedTextField(
                                value = rootId,
                                onValueChange = { rootId = it },
                                label = { Text("根目录 ID（默认 0）") },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth()
                            )
                            Button(
                                onClick = {
                                    scope.launch {
                                        busy = true
                                        runCatching { onAddQuark(mountPath, cookie, rootId, remark) }
                                        busy = false
                                    }
                                },
                                enabled = !busy && mountPath.isNotBlank() && cookie.isNotBlank(),
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Text("使用 Cookie 保存并同步")
                            }
                        }
                    }
                    "115 Cloud" -> {
                        OneOneFiveQrLoginPanel(
                            source = source115,
                            onSourceChange = { source115 = it },
                            onCookieCaptured = { capturedCookie, _ ->
                                busy = true
                                try {
                                    onAdd115(mountPath, capturedCookie, source115.key, rootId, remark)
                                } finally {
                                    busy = false
                                }
                            }
                        )
                        TextButton(
                            onClick = { showManualCookie = !showManualCookie },
                            modifier = Modifier.align(Alignment.Start)
                        ) {
                            Text(if (showManualCookie) "收起手动输入 Cookie" else "高级：手动粘贴 Cookie")
                        }
                        if (showManualCookie) {
                            OutlinedTextField(
                                value = cookie,
                                onValueChange = { cookie = it },
                                label = { Text("115 Cookie（UID=...; CID=...; SEID=...）") },
                                minLines = 3,
                                maxLines = 5,
                                modifier = Modifier.fillMaxWidth()
                            )
                            OutlinedTextField(
                                value = rootId,
                                onValueChange = { rootId = it },
                                label = { Text("根目录 ID（默认 0）") },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth()
                            )
                            Button(
                                onClick = {
                                    scope.launch {
                                        busy = true
                                        runCatching { onAdd115(mountPath, cookie, source115.key, rootId, remark) }
                                        busy = false
                                    }
                                },
                                enabled = !busy && mountPath.isNotBlank() && cookie.isNotBlank(),
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Text("使用 Cookie 保存并同步")
                            }
                        }
                    }
                    else -> {
                        OutlinedTextField(
                            value = address,
                            onValueChange = { address = it },
                            label = { Text("WebDAV 地址") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                        OutlinedTextField(
                            value = username,
                            onValueChange = { username = it },
                            label = { Text("用户名") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                        OutlinedTextField(
                            value = password,
                            onValueChange = { password = it },
                            label = { Text("密码") },
                            singleLine = true,
                            visualTransformation = PasswordVisualTransformation(),
                            modifier = Modifier.fillMaxWidth()
                        )
                    }
                }
            }
        },
        confirmButton = {
            if (driver == "WebDav") {
                Button(
                    onClick = { onAddWebDav(mountPath, address, username, password, remark) },
                    enabled = mountPath.isNotBlank() && address.isNotBlank()
                ) {
                    Text("保存并同步")
                }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("取消") }
        }
    )
}

@Composable
private fun ReauthQuarkDialog(
    storage: MediaStorageItem,
    onDismiss: () -> Unit,
    onUpdateCookie: suspend (String, String?) -> Unit
) {
    val scope = rememberCoroutineScope()
    val is115 = storage.driver == "115 Cloud"
    var source115 by remember { mutableStateOf(OneOneFiveLoginSource.TV) }
    var showManual by remember { mutableStateOf(false) }
    var cookie by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(if (is115) "扫码更新 115 授权" else "扫码更新夸克授权") },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Text(
                    text = "挂载路径：${storage.mountPath}",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                if (is115) {
                    OneOneFiveQrLoginPanel(
                        source = source115,
                        onSourceChange = { source115 = it },
                        onCookieCaptured = { capturedCookie, _ ->
                            busy = true
                            try {
                                onUpdateCookie(capturedCookie, source115.key)
                            } finally {
                                busy = false
                            }
                        }
                    )
                } else {
                    QuarkQrLoginPanel(
                        onCookieCaptured = { capturedCookie, _ ->
                            busy = true
                            try {
                                onUpdateCookie(capturedCookie, null)
                            } finally {
                                busy = false
                            }
                        }
                    )
                }
                TextButton(
                    onClick = { showManual = !showManual },
                    modifier = Modifier.align(Alignment.Start)
                ) {
                    Text(if (showManual) "收起手动输入 Cookie" else "高级：手动粘贴 Cookie")
                }
                if (showManual) {
                    OutlinedTextField(
                        value = cookie,
                        onValueChange = { cookie = it },
                        label = { Text(if (is115) "新的 115 Cookie" else "新的夸克 Cookie") },
                        minLines = 3,
                        maxLines = 5,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Button(
                        onClick = {
                            scope.launch {
                                busy = true
                                runCatching { onUpdateCookie(cookie, if (is115) source115.key else null) }
                                busy = false
                            }
                        },
                        enabled = !busy && cookie.isNotBlank(),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text("更新并同步")
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("取消") }
        }
    )
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun AdvancedConsoleDialog(onDismiss: () -> Unit) {
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(modifier = Modifier.fillMaxSize()) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .statusBarsPadding()
                    .navigationBarsPadding()
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "OpenList 后台控制台（高级调试）",
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Rounded.Close, contentDescription = "关闭")
                    }
                }
                HorizontalDivider()
                AndroidView(
                    modifier = Modifier.fillMaxSize(),
                    factory = { ctx ->
                        WebView(ctx).apply {
                            settings.javaScriptEnabled = true
                            settings.domStorageEnabled = true
                            webChromeClient = WebChromeClient()
                            webViewClient = object : WebViewClient() {
                                override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                                    return request?.url?.scheme == OpenListConstants.PLAYBACK_SCHEME
                                }
                            }
                            loadUrl("${OpenListConstants.ORIGIN}/@manage")
                        }
                    }
                )
            }
        }
    }
}

@Composable
private fun LibraryManagementDialog(
    repository: MediaLibraryRepository,
    selectedFolders: List<String>,
    onToggleFolder: (String) -> Unit,
    onRemoveFolder: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val pathStack = remember { mutableStateListOf("/") }
    var entries by remember { mutableStateOf<List<MediaEntry>>(emptyList()) }
    var loading by remember { mutableStateOf(false) }
    var errText by remember { mutableStateOf<String?>(null) }

    val currentPath = pathStack.lastOrNull() ?: "/"

    LaunchedEffect(currentPath) {
        loading = true
        errText = null
        runCatching { repository.listDirectory(currentPath, refresh = false) }
            .onSuccess { entries = it.filter { e -> e.isDir } }
            .onFailure { errText = it.message ?: "读取目录失败" }
        loading = false
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(modifier = Modifier.fillMaxSize()) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .statusBarsPadding()
                    .navigationBarsPadding()
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "媒体库管理",
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.weight(1f)
                    )
                    Button(onClick = onDismiss) {
                        Text("完成")
                    }
                }
                HorizontalDivider()

                LazyColumn(
                    contentPadding = PaddingValues(16.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier.fillMaxSize()
                ) {
                    item {
                        Text(
                            text = "已加入媒体库的文件夹 (${selectedFolders.size})",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.SemiBold
                        )
                    }
                    if (selectedFolders.isEmpty()) {
                        item {
                            Text(
                                text = "未选择自定义文件夹，当前媒体库自动展示默认片源目录。下方可浏览并勾选任意文件夹。",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    } else {
                        items(selectedFolders, key = { "sel::$it" }) { folderPath ->
                            OutlinedCard(shape = RoundedCornerShape(14.dp), modifier = Modifier.fillMaxWidth()) {
                                Row(
                                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Icon(Icons.Rounded.Star, contentDescription = null, tint = Color(0xFFFFC107))
                                    Spacer(Modifier.width(10.dp))
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = folderPath.substringAfterLast('/').ifEmpty { folderPath },
                                            style = MaterialTheme.typography.bodyMedium,
                                            fontWeight = FontWeight.Medium
                                        )
                                        Text(
                                            text = folderPath,
                                            style = MaterialTheme.typography.labelSmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant
                                        )
                                    }
                                    TextButton(onClick = { onRemoveFolder(folderPath) }) {
                                        Text("移除", color = MaterialTheme.colorScheme.error)
                                    }
                                }
                            }
                        }
                    }

                    item {
                        HorizontalDivider(modifier = Modifier.padding(vertical = 6.dp))
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                text = "浏览并选择文件夹",
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.SemiBold,
                                modifier = Modifier.weight(1f)
                            )
                            Text(
                                text = currentPath,
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }

                    if (pathStack.size > 1) {
                        item {
                            Row(
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                OutlinedButton(
                                    onClick = { pathStack.removeAt(pathStack.lastIndex) },
                                    modifier = Modifier.weight(1f)
                                ) {
                                    Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = null, modifier = Modifier.size(18.dp))
                                    Spacer(Modifier.width(4.dp))
                                    Text("上一级")
                                }
                                val addedCurrent = selectedFolders.contains(currentPath)
                                FilledTonalButton(
                                    onClick = { onToggleFolder(currentPath) },
                                    modifier = Modifier.weight(1f)
                                ) {
                                    Icon(
                                        imageVector = if (addedCurrent) Icons.Rounded.Star else Icons.Rounded.StarBorder,
                                        contentDescription = null,
                                        modifier = Modifier.size(18.dp)
                                    )
                                    Spacer(Modifier.width(4.dp))
                                    Text(if (addedCurrent) "移出当前目录" else "加入当前目录")
                                }
                            }
                        }
                    }

                    if (loading && entries.isEmpty()) {
                        item {
                            Box(modifier = Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
                                CircularProgressIndicator(modifier = Modifier.size(26.dp))
                            }
                        }
                    } else if (errText != null && entries.isEmpty()) {
                        item {
                            Text(text = errText ?: "读取失败", color = MaterialTheme.colorScheme.error)
                        }
                    } else if (entries.isEmpty()) {
                        item {
                            Text(
                                text = "当前目录下没有子文件夹",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    } else {
                        items(entries, key = { "pick::${it.path}" }) { folder ->
                            val isAdded = selectedFolders.contains(folder.path)
                            ElevatedCard(
                                onClick = { pathStack.add(folder.path) },
                                shape = RoundedCornerShape(14.dp),
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Row(
                                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Icon(Icons.Rounded.Folder, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                                    Spacer(Modifier.width(10.dp))
                                    Text(
                                        text = folder.name,
                                        style = MaterialTheme.typography.bodyMedium,
                                        modifier = Modifier.weight(1f),
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis
                                    )
                                    IconButton(onClick = { onToggleFolder(folder.path) }) {
                                        Icon(
                                            imageVector = if (isAdded) Icons.Rounded.CheckCircle else Icons.Rounded.AddCircleOutline,
                                            contentDescription = if (isAdded) "移出媒体库" else "加入媒体库",
                                            tint = if (isAdded) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
