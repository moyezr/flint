import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: AppCoordinator?

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator = AppCoordinator()
        coordinator?.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.stop()
    }
}

@MainActor
final class AppCoordinator: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let overlay = OverlayWindow()
    private let recorder = AudioRecorder()
    private let transcriptionEngine = TranscriptionEngine()
    private let dictionaryEngine = DictionaryEngine()
    private let learningStore = LearningStore()
    private let learningMetrics = LearningMetrics()
    private let cleanupEngine = CleanupEngine()
    private let textInsertionEngine = TextInsertionEngine()
    private let dictationFeedback = DictationFeedback()
    private let permissionManager = PermissionManager()
    private let modelManager = ModelManager()
    private let shortcutManager = ShortcutManager()
    private let appSettingsStore = AppSettingsStore()
    private let updateManager = UpdateManager()
    private let updateCheckPolicy = UpdateCheckPolicy()
    private let updateCheckStore = UpdateCheckStore()
    private let licenseAuthorization = LicenseAuthorizationController()
    private let historyStore = try? HistoryStore()
    // Share the settings editor's rule snapshot so starting a recording never opens SQLite.
    private lazy var appModeSettings = AppModeSettingsModel(
        settingsStore: appSettingsStore,
        onSettingsChanged: { [weak self] settings in
            self?.appAwareModesEnabled = settings.appAwareModesEnabled
        }
    )
    private let appModeResolver = AppModeResolver()
    private let activeAppDetector = ActiveAppDetector()

    private var onboardingWindow: OnboardingWindowController?
    private var memorySnapshot: MemorySnapshot = .empty
    private var isRecording = false
    private var didCancelCurrentRecording = false
    private var recordingStartedAt: Date?
    private var recordingStartActiveApp: ActiveAppInfo?
    private var recordingCleanupMode: CleanupMode?
    private var audioMeterTimer: Timer?
    private var focusedStartInsertionTarget: TextInsertionTarget?
    private var modelPreparation = ModelPreparationLifecycle()
    private var modelPreparationTask: Task<Void, Never>?
    private var modelPreparationTimeoutTask: Task<Void, Never>?
    private var processingTimeoutTask: Task<Void, Never>?
    private var backgroundUpdateTask: Task<Void, Never>?
    private var activeProcessingID: UUID?
    private var availableUpdate: UpdateRelease?
    private var cleanupMode: CleanupMode = .clean {
        didSet {
            appSettingsStore.saveCleanupMode(cleanupMode)
            updateCleanupModeUI()
            settingsWindow?.refresh()
        }
    }
    private var shortcutSettings: ShortcutSettings = .default {
        didSet {
            appSettingsStore.saveShortcutSettings(shortcutSettings)
            shortcutManager.update(settings: shortcutSettings)
            updateShortcutSettingsUI()
            settingsWindow?.refresh()
        }
    }
    private var insertionTargetBehavior: InsertionTargetBehavior = .recordingStart {
        didSet {
            appSettingsStore.saveInsertionTargetBehavior(insertionTargetBehavior)
            updateInsertionTargetBehaviorUI()
            settingsWindow?.refresh()
        }
    }
    private var appAwareModesEnabled = false {
        didSet {
            appSettingsStore.saveAppAwareModesEnabled(appAwareModesEnabled)
            if appAwareModesEnabled != oldValue {
                appModeSettings.refresh()
            }
            updateAppAwareModesUI()
            settingsWindow?.refresh()
        }
    }
    private weak var cleanupModeMenuItem: NSMenuItem?
    private var cleanupModeSelectionMenuItems: [NSMenuItem] = []
    private weak var shortcutMenuItem: NSMenuItem?
    private var shortcutSelectionMenuItems: [NSMenuItem] = []
    private weak var inputBehaviorMenuItem: NSMenuItem?
    private var inputBehaviorSelectionMenuItems: [NSMenuItem] = []
    private weak var insertionTargetBehaviorMenuItem: NSMenuItem?
    private var insertionTargetBehaviorSelectionMenuItems: [NSMenuItem] = []
    private weak var modelMenuItem: NSMenuItem?
    private var modelSelectionMenuItems: [NSMenuItem] = []
    private weak var downloadModelMenuItem: NSMenuItem?
    private weak var deleteModelMenuItem: NSMenuItem?
    private weak var permissionMenuItem: NSMenuItem?
    private weak var appAwareModesMenuItem: NSMenuItem?
    private weak var fixThisDictationMenuItem: NSMenuItem?
    private weak var updateMenuItem: NSMenuItem?
    private var privacyWindow: PrivacyWindowController?
    private var licenseWindow: LicenseWindowController?
    private var appModeSettingsWindow: AppModeSettingsWindowController?
    private var settingsWindow: SettingsWindowController?
    private var fixThisDictationWindow: FixThisDictationWindowController?
    private var quickVocabularyWindow: QuickVocabularyWindowController?
    private var recentDictationBuffer = RecentDictationBuffer()

    func start() {
        let settings = appSettingsStore.load()
        cleanupMode = settings.cleanupMode
        shortcutSettings = settings.shortcutSettings
        insertionTargetBehavior = settings.insertionTargetBehavior
        appAwareModesEnabled = settings.appAwareModesEnabled
        configureMenu()
        updateCleanupModeUI()
        updateShortcutSettingsUI()
        updateInsertionTargetBehaviorUI()
        updateAppAwareModesUI()
        updateModelMenuUI()
        overlay.configureActions(
            onFix: { [weak self] in self?.showQuickCorrection() },
            onTeach: { [weak self] in self?.showQuickVocabulary() },
            onDismiss: { [weak self] in self?.overlay.hide() }
        )
        overlay.show(state: .ready)
        licenseAuthorization.start()
        Task { [weak self] in
            await self?.initializeLearning()
        }

        shortcutManager.onStart = { [weak self] in
            Task { @MainActor in
                await self?.startDictation()
            }
        }
        shortcutManager.onFinish = { [weak self] in
            Task { @MainActor in
                await self?.finishDictation()
            }
        }
        shortcutManager.onCancel = { [weak self] in
            Task { @MainActor in
                await self?.cancelDictation()
            }
        }
        let permissionSnapshot = permissionManager.snapshot()
        let onboardingStep = OnboardingLaunchPolicy.initialStep(
            hasCompletedOnboarding: settings.hasCompletedOnboarding,
            permissionSnapshot: permissionSnapshot
        )
        if ShortcutMonitoringPermissionPolicy.shouldStart(for: permissionSnapshot) {
            ensureShortcutMonitoringStarted(reportFailure: onboardingStep == nil)
        }
        updatePermissionMenuItem()
        prepareSelectedModelIfInstalled()
        if let onboardingStep {
            showOnboarding(initialStep: onboardingStep)
        }
        scheduleAutomaticUpdateCheck()
    }

    func stop() {
        stopAudioMetering()
        processingTimeoutTask?.cancel()
        processingTimeoutTask = nil
        modelPreparationTask?.cancel()
        modelPreparationTask = nil
        modelPreparationTimeoutTask?.cancel()
        modelPreparationTimeoutTask = nil
        backgroundUpdateTask?.cancel()
        backgroundUpdateTask = nil
        modelPreparation.reset()
        activeProcessingID = nil
        shortcutManager.stop()
        licenseAuthorization.stop()
    }

    private func configureMenu() {
        statusItem.button?.image = FlintMenuBarIcon.make()
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.toolTip = "Flint"

        let menu = Self.makeStatusMenu()
        menu.addItem(NSMenuItem(title: "Start/Pause Dictation", action: #selector(toggleDictation), keyEquivalent: ""))
        let fixItem = NSMenuItem(
            title: "Fix This Dictation…",
            action: #selector(showFixThisDictation),
            keyEquivalent: ""
        )
        fixItem.isEnabled = false
        menu.addItem(fixItem)
        fixThisDictationMenuItem = fixItem
        menu.addItem(NSMenuItem(title: "Teach Flint…", action: #selector(showQuickVocabulary), keyEquivalent: ""))
        let modeItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let modeSubmenu = NSMenu()
        cleanupModeSelectionMenuItems = CleanupMode.allCases.map { mode in
            let item = NSMenuItem(title: mode.displayName, action: #selector(selectCleanupMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            modeSubmenu.addItem(item)
            return item
        }
        modeItem.submenu = modeSubmenu
        menu.addItem(modeItem)
        cleanupModeMenuItem = modeItem
        let appAwareModesItem = NSMenuItem(title: "", action: #selector(toggleAppAwareModes), keyEquivalent: "")
        appAwareModesItem.target = self
        menu.addItem(appAwareModesItem)
        appAwareModesMenuItem = appAwareModesItem
        menu.addItem(NSMenuItem(title: "Configure App Modes...", action: #selector(showAppModeSettings), keyEquivalent: ""))
        let shortcutItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let shortcutSubmenu = NSMenu()
        shortcutSelectionMenuItems = ShortcutOption.allCases.map { option in
            let item = NSMenuItem(title: option.displayName, action: #selector(selectShortcut(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            shortcutSubmenu.addItem(item)
            return item
        }
        shortcutItem.submenu = shortcutSubmenu
        menu.addItem(shortcutItem)
        shortcutMenuItem = shortcutItem
        let behaviorItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let behaviorSubmenu = NSMenu()
        inputBehaviorSelectionMenuItems = ShortcutInputBehavior.allCases.map { behavior in
            let item = NSMenuItem(title: behavior.displayName, action: #selector(selectInputBehavior(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = behavior.rawValue
            behaviorSubmenu.addItem(item)
            return item
        }
        behaviorItem.submenu = behaviorSubmenu
        menu.addItem(behaviorItem)
        inputBehaviorMenuItem = behaviorItem
        let insertionTargetItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let insertionTargetSubmenu = NSMenu()
        insertionTargetBehaviorSelectionMenuItems = InsertionTargetBehavior.allCases.map { behavior in
            let item = NSMenuItem(title: behavior.displayName, action: #selector(selectInsertionTargetBehavior(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = behavior.rawValue
            insertionTargetSubmenu.addItem(item)
            return item
        }
        insertionTargetItem.submenu = insertionTargetSubmenu
        menu.addItem(insertionTargetItem)
        insertionTargetBehaviorMenuItem = insertionTargetItem
        let modelItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let modelSubmenu = NSMenu()
        modelSubmenu.autoenablesItems = false
        modelSelectionMenuItems = ModelTier.selectable.map { tier in
            let metadata = modelManager.metadata(for: tier)
            let item = NSMenuItem(title: modelSelectionTitle(for: metadata), action: #selector(selectModelTier(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = tier.rawValue
            modelSubmenu.addItem(item)
            return item
        }
        modelSubmenu.addItem(.separator())
        let downloadItem = NSMenuItem(title: "", action: #selector(downloadSelectedModel), keyEquivalent: "")
        downloadItem.target = self
        modelSubmenu.addItem(downloadItem)
        downloadModelMenuItem = downloadItem
        let deleteItem = NSMenuItem(title: "", action: #selector(deleteSelectedModel), keyEquivalent: "")
        deleteItem.target = self
        modelSubmenu.addItem(deleteItem)
        deleteModelMenuItem = deleteItem
        modelItem.submenu = modelSubmenu
        menu.addItem(modelItem)
        modelMenuItem = modelItem
        menu.addItem(.separator())
        let permissionItem = NSMenuItem(title: "", action: #selector(showPermissions), keyEquivalent: "")
        menu.addItem(permissionItem)
        permissionMenuItem = permissionItem
        menu.addItem(NSMenuItem(title: "Run Onboarding Again…", action: #selector(restartOnboarding), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Settings", action: #selector(showSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Privacy", action: #selector(showPrivacy), keyEquivalent: ""))
        let updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        menu.addItem(updateItem)
        updateMenuItem = updateItem
        menu.addItem(NSMenuItem(title: "License", action: #selector(showLicense), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(Self.makeQuitMenuItem())

        for item in menu.items where item.action != nil {
            item.target = self
        }
        menu.delegate = self
        statusItem.menu = menu
        updatePermissionMenuItem()
        updateModelMenuUI()
    }

    func menuWillOpen(_ menu: NSMenu) {
        updatePermissionMenuItem()
        if settingsWindow?.activeModelOperationTier != nil { updateModelMenuUI() }
        fixThisDictationMenuItem?.isEnabled = !recentDictationBuffer.isEmpty
    }

    @objc func quitApplication(_ sender: Any?) {
        NSApp.terminate(sender)
    }

    static func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        return menu
    }

    static func makeQuitMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Quit Flint", action: #selector(quitApplication(_:)), keyEquivalent: "q")
        item.isEnabled = true
        return item
    }

    private func updateCleanupModeUI() {
        cleanupModeMenuItem?.title = "Current Mode: \(cleanupMode.displayName)"
        for item in cleanupModeSelectionMenuItems {
            item.state = item.representedObject as? String == cleanupMode.rawValue ? .on : .off
        }
    }

    private func updateShortcutSettingsUI() {
        shortcutMenuItem?.title = "Shortcut: \(shortcutSettings.option.displayName)"
        for item in shortcutSelectionMenuItems {
            item.state = item.representedObject as? String == shortcutSettings.option.rawValue ? .on : .off
        }

        inputBehaviorMenuItem?.title = "Input Behavior: \(shortcutSettings.behavior.displayName)"
        for item in inputBehaviorSelectionMenuItems {
            item.state = item.representedObject as? String == shortcutSettings.behavior.rawValue ? .on : .off
        }

    }

    private func updateInsertionTargetBehaviorUI() {
        insertionTargetBehaviorMenuItem?.title = "Insertion Target: \(insertionTargetBehavior.displayName)"
        for item in insertionTargetBehaviorSelectionMenuItems {
            item.state = item.representedObject as? String == insertionTargetBehavior.rawValue ? .on : .off
        }
    }

    private func updateAppAwareModesUI() {
        appAwareModesMenuItem?.title = "App-Aware Modes: \(appAwareModesEnabled ? "On" : "Off")"
        appAwareModesMenuItem?.state = appAwareModesEnabled ? .on : .off
    }

    private func updateModelMenuUI() {
        let selectedTier = modelManager.selectedTier()
        let metadata = modelManager.metadata(for: selectedTier)
        modelMenuItem?.title = modelMenuTitle(for: selectedTier)
        for item in modelSelectionMenuItems {
            guard let rawValue = item.representedObject as? String,
                  let tier = ModelTier(rawValue: rawValue) else {
                continue
            }
            item.title = modelSelectionTitle(for: modelManager.metadata(for: tier))
            item.state = tier == selectedTier ? .on : .off
        }
        let busy = settingsWindow?.activeModelOperationTier
        downloadModelMenuItem?.title = metadata.isInstalled
            ? "\(selectedTier.displayName) Installed"
            : "Download \(selectedTier.displayName)"
        if let busy {
            downloadModelMenuItem?.title = "Setting up \(busy.displayName)…"
        }
        downloadModelMenuItem?.isEnabled = !metadata.isInstalled && busy == nil
        deleteModelMenuItem?.title = "Delete \(selectedTier.displayName)"
        deleteModelMenuItem?.isEnabled = metadata.isInstalled && busy == nil
        settingsWindow?.refresh()
    }

    private func modelSelectionTitle(for metadata: ModelMetadata) -> String {
        let installedSuffix = metadata.isInstalled ? "installed" : "not installed"
        return "\(metadata.displayName) - \(metadata.sizeLabel) - \(metadata.hardwareLabel) - \(installedSuffix)"
    }

    private func modelMenuTitle(for tier: ModelTier) -> String {
        if modelPreparation.preparingTier == tier {
            return "Model: \(tier.displayName) (Preparing...)"
        }
        if modelPreparation.error(for: tier) != nil {
            return "Model: \(tier.displayName) (Unavailable)"
        }
        return "Model: \(tier.displayName)"
    }

    private func updatePermissionMenuItem() {
        let snapshot = permissionManager.snapshot()
        if snapshot.missingCount == 0 {
            permissionMenuItem?.title = "Permissions: Ready"
        } else {
            permissionMenuItem?.title = "Permissions: \(snapshot.missingCount) Missing"
        }
    }

    @objc private func toggleDictation() {
        if isRecording {
            Task { await finishDictation() }
        } else {
            Task { await startDictation() }
        }
    }

    @objc private func selectCleanupMode(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let selectedMode = CleanupMode(rawValue: rawValue) else {
            return
        }
        cleanupMode = selectedMode
    }

    @objc private func toggleAppAwareModes() {
        appAwareModesEnabled.toggle()
    }

    @objc private func selectShortcut(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let selectedShortcut = ShortcutOption(rawValue: rawValue) else {
            return
        }
        shortcutSettings.option = selectedShortcut
    }

    @objc private func selectInputBehavior(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let selectedBehavior = ShortcutInputBehavior(rawValue: rawValue) else {
            return
        }
        shortcutSettings.behavior = selectedBehavior
    }

    @objc private func selectInsertionTargetBehavior(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let selectedBehavior = InsertionTargetBehavior(rawValue: rawValue) else {
            return
        }
        insertionTargetBehavior = selectedBehavior
    }

    @objc private func selectModelTier(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let selectedTier = ModelTier(rawValue: rawValue) else {
            return
        }
        appSettingsStore.saveSelectedModelTier(selectedTier)
        prepareSelectedModelIfInstalled()
        updateModelMenuUI()
    }

    @objc private func downloadSelectedModel() {
        let controller = settingsController()
        Task { @MainActor in
            if let error = await controller.downloadSelectedModel() {
                showError(title: "Model Download Failed", message: error)
            }
        }
    }

    @objc private func deleteSelectedModel() {
        do {
            try modelManager.deleteSelectedModel()
            updateModelMenuUI()
        } catch {
            showError(title: "Model Delete Failed", message: error.localizedDescription)
        }
    }

    @objc private func showSettings() {
        settingsController().show()
    }

    private func settingsController() -> SettingsWindowController {
        if let settingsWindow { return settingsWindow }
        let controller = SettingsWindowController(
            settingsStore: appSettingsStore,
            modelManager: modelManager,
            dictionaryEngine: dictionaryEngine,
            learningStore: learningStore,
            learningMetrics: learningMetrics,
            onSettingsChanged: { [weak self] settings in
                self?.applySettingsFromWindow(settings)
            },
            onModelMetadataChanged: { [weak self] in
                self?.updateModelMenuUI()
            },
            modelPreparationAction: { [modelManager, transcriptionEngine] tier in
                do {
                    try await transcriptionEngine.prepareModel(for: tier)
                } catch {
                    try? modelManager.deleteModel(for: tier)
                    throw error
                }
            },
            onShowAppModes: { [weak self] in
                self?.showAppModeSettings()
            },
            onShowPrivacy: { [weak self] in
                self?.showPrivacy()
            },
            onLearningChanged: { [weak self] snapshot in
                self?.memorySnapshot = snapshot
            },
            vocabularyApplicationsProvider: { [weak self] in
                self?.vocabularyApplicationOptions() ?? SettingsModel.runningApplications()
            }
        )
        settingsWindow = controller
        return controller
    }

    @objc private func showAppModeSettings() {
        if let appModeSettingsWindow {
            appModeSettingsWindow.show()
            return
        }

        let controller = AppModeSettingsWindowController(model: appModeSettings)
        appModeSettingsWindow = controller
        controller.show()
    }

    @objc private func showPermissions() {
        let snapshot = permissionManager.snapshot()
        updatePermissionMenuItem()

        let alert = NSAlert()
        alert.messageText = snapshot.missingCount == 0 ? "Permissions Ready" : "Permissions Needed"
        alert.informativeText = snapshot.statuses.map { status in
            "\(status.statusLine)\n\(status.explanation)"
        }.joined(separator: "\n\n")
        alert.addButton(withTitle: "Open Privacy Settings")
        alert.addButton(withTitle: "Prompt Again")
        alert.addButton(withTitle: "OK")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            openPrivacySettings()
        case .alertSecondButtonReturn:
            Task { @MainActor in
                await permissionManager.requestMissingPermissions()
                updatePermissionMenuItem()
                synchronizeShortcutMonitoringWithPermissions(reportFailure: true)
            }
        default:
            break
        }
    }

    @objc private func showPrivacy() {
        if let privacyWindow {
            privacyWindow.show()
            return
        }

        let controller = PrivacyWindowController(
            privacyManager: PrivacyManager(
                settingsStore: appSettingsStore,
                dictionaryEngine: dictionaryEngine,
                learningStore: learningStore,
                learningMetrics: learningMetrics,
                modelManager: modelManager,
                historyStore: historyStore,
                permissionSnapshotProvider: { [permissionManager] in
                    permissionManager.snapshot()
                }
            ),
            onDeleteAllLocalData: { [weak self] in
                self?.applyPrivacyDeletionDefaults()
            },
            onLearningChanged: { [weak self] snapshot in
                self?.memorySnapshot = snapshot
            }
        )
        privacyWindow = controller
        controller.show()
    }

    @objc private func showFixThisDictation() {
        guard !recentDictationBuffer.isEmpty else { return }
        Task { [learningMetrics] in
            await learningMetrics.increment(.fixPanelOpens)
        }
        let entries = recentDictationBuffer.newestFirst
        if let fixThisDictationWindow {
            fixThisDictationWindow.update(entries: entries)
            fixThisDictationWindow.show()
            return
        }

        let controller = FixThisDictationWindowController(
            entries: entries,
            learningStore: learningStore,
            onLearningChanged: { [weak self] snapshot in
                self?.memorySnapshot = snapshot
            },
            onSaved: { [learningMetrics] acceptedMapping in
                Task {
                    await learningMetrics.increment(.fixSaves)
                    if acceptedMapping {
                        await learningMetrics.increment(.explicitMappingsAccepted)
                    }
                }
            },
            onCancel: { [learningMetrics] in
                Task { await learningMetrics.increment(.fixCancellations) }
            },
            onProposalShown: { [learningMetrics] in
                Task { await learningMetrics.increment(.eligibleMappingsShown) }
            },
            onDismiss: { [weak self] in
                self?.fixThisDictationWindow = nil
            }
        )
        fixThisDictationWindow = controller
        controller.show()
    }

    private func showQuickCorrection() {
        guard let latest = recentDictationBuffer.newestFirst.first else { return }
        Task { [learningMetrics] in
            await learningMetrics.increment(.fixPanelOpens)
        }
        if let fixThisDictationWindow {
            fixThisDictationWindow.update(entries: [latest])
            fixThisDictationWindow.show()
            return
        }

        let controller = FixThisDictationWindowController(
            entries: [latest],
            learningStore: learningStore,
            onLearningChanged: { [weak self] snapshot in
                self?.memorySnapshot = snapshot
            },
            onSaved: { [learningMetrics] acceptedMapping in
                Task {
                    await learningMetrics.increment(.fixSaves)
                    if acceptedMapping {
                        await learningMetrics.increment(.explicitMappingsAccepted)
                    }
                }
            },
            onCancel: { [learningMetrics] in
                Task { await learningMetrics.increment(.fixCancellations) }
            },
            onProposalShown: { [learningMetrics] in
                Task { await learningMetrics.increment(.eligibleMappingsShown) }
            },
            onDismiss: { [weak self] in
                self?.fixThisDictationWindow = nil
            },
            presentation: .quick
        )
        fixThisDictationWindow = controller
        controller.show()
    }

    @objc private func showQuickVocabulary() {
        if let quickVocabularyWindow {
            quickVocabularyWindow.show()
            return
        }

        let controller = QuickVocabularyWindowController(
            recentDictation: recentDictationBuffer.newestFirst.first,
            learningStore: learningStore,
            learningMetrics: learningMetrics,
            onLearningChanged: { [weak self] snapshot in
                self?.memorySnapshot = snapshot
            },
            onDismiss: { [weak self] in
                self?.quickVocabularyWindow = nil
            }
        )
        quickVocabularyWindow = controller
        controller.show()
    }

    @objc private func showOnboarding() {
        showOnboarding(initialStep: .welcome)
    }

    private func showOnboarding(initialStep: OnboardingStep) {
        overlay.hide()
        if let onboardingWindow {
            onboardingWindow.show()
            return
        }

        let controller = OnboardingWindowController(
            settingsStore: appSettingsStore,
            permissionManager: permissionManager,
            modelManager: modelManager,
            modelPreparationAction: { [modelManager, transcriptionEngine] tier in
                do {
                    try await transcriptionEngine.prepareModel(for: tier)
                } catch {
                    try? modelManager.deleteModel(for: tier)
                    throw error
                }
            },
            onTestDictation: { [weak self] in
                self?.toggleDictation()
            },
            onSettingsChanged: { [weak self] settings in
                self?.applyOnboardingSettings(settings)
            },
            onPermissionsChanged: { [weak self] in
                self?.synchronizeShortcutMonitoringWithPermissions(reportFailure: false)
            },
            onComplete: { [weak self] in
                self?.completeOnboarding()
            },
            initialStep: initialStep
        )
        onboardingWindow = controller
        controller.show()
    }

    @objc private func restartOnboarding() {
        let alert = NSAlert()
        alert.messageText = "Run Onboarding Again?"
        alert.informativeText = "Flint will restart setup from the welcome screen. Your models, vocabulary, settings, and existing macOS permissions will be preserved."
        alert.addButton(withTitle: "Run Onboarding")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        appSettingsStore.saveHasCompletedOnboarding(false)
        onboardingWindow?.close()
        onboardingWindow = nil
        showOnboarding()
    }

    @objc private func checkForUpdates() {
        if let availableUpdate {
            showAvailableUpdate(availableUpdate)
            return
        }

        updateMenuItem?.title = "Checking for Updates…"
        updateMenuItem?.isEnabled = false
        Task { [weak self] in
            await self?.performUpdateCheck(interactive: true)
        }
    }

    private func scheduleAutomaticUpdateCheck() {
        guard updateCheckPolicy.shouldCheck(lastSuccessfulCheck: updateCheckStore.lastSuccessfulCheck),
              case .ready = updateManager.readiness() else {
            return
        }

        backgroundUpdateTask?.cancel()
        backgroundUpdateTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.performUpdateCheck(interactive: false)
        }
    }

    private func performUpdateCheck(interactive: Bool) async {
        do {
            let result = try await updateManager.checkForUpdates()
            updateCheckStore.markSuccessfulCheck()
            switch result {
            case .upToDate:
                availableUpdate = nil
                restoreUpdateMenuItem()
                if interactive {
                    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                    showInformation(
                        title: "Flint Is Up to Date",
                        message: version.map { "You are running Flint \($0)." } ?? "You are running the latest Flint beta."
                    )
                }
            case .updateAvailable(let release):
                availableUpdate = release
                updateCheckStore.markNotified(version: release.version)
                updateMenuItem?.title = "Download Flint \(release.version)…"
                updateMenuItem?.isEnabled = true
                statusItem.button?.image = FlintMenuBarIcon.make(hasUpdate: true)
                statusItem.button?.toolTip = "Flint \(release.version) is available"
                if interactive {
                    showAvailableUpdate(release)
                }
            }
        } catch {
            restoreUpdateMenuItem()
            if interactive {
                showError(
                    title: "Could Not Check for Updates",
                    message: "Flint could not reach the release service. Dictation remains available offline. Try again when you have an internet connection."
                )
            }
        }
    }

    private func restoreUpdateMenuItem() {
        updateMenuItem?.title = "Check for Updates…"
        updateMenuItem?.isEnabled = true
        statusItem.button?.image = FlintMenuBarIcon.make()
        statusItem.button?.toolTip = "Flint"
    }

    private func showAvailableUpdate(_ release: UpdateRelease) {
        let alert = NSAlert()
        alert.messageText = "Flint \(release.version) Is Available"
        let notes = release.notes.prefix(4).map { "• \($0)" }.joined(separator: "\n")
        alert.informativeText = notes.isEmpty
            ? "A new Flint beta is ready. Dictation continues to work offline if you choose to update later."
            : "A new Flint beta is ready:\n\n\(notes)"
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(release.downloadURL)
        }
    }

    private func showInformation(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    @objc private func showLicense() {
        if let licenseWindow {
            licenseWindow.show()
            return
        }

        let controller = LicenseWindowController(
            activationClient: { licenseKey in
                try await ProductionLicenseActivationClient().activate(licenseKey: licenseKey)
            },
            deactivationAction: {
                try await ProductionLicenseActivationClient().deactivateCurrentDevice()
            },
            onActivationChanged: { [weak self] in
                self?.licenseAuthorization.refreshLocalAuthorization()
            }
        )
        licenseWindow = controller
        controller.show()
    }

    private func showNotBuiltYet(_ title: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "This screen is not part of the Phase 1 scaffold yet."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func showError(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func completeOnboarding() {
        let settings = appSettingsStore.load()
        applyOnboardingSettings(settings)
        updatePermissionMenuItem()
        ensureShortcutMonitoringStarted()
        prepareSelectedModelIfInstalled()
        onboardingWindow?.close()
        onboardingWindow = nil
    }

    private func applyOnboardingSettings(_ settings: AppSettings) {
        shortcutSettings = settings.shortcutSettings
        appAwareModesEnabled = settings.appAwareModesEnabled
        prepareSelectedModelIfInstalled()
        updateModelMenuUI()
    }

    private func applySettingsFromWindow(_ settings: AppSettings) {
        cleanupMode = settings.cleanupMode
        shortcutSettings = settings.shortcutSettings
        insertionTargetBehavior = settings.insertionTargetBehavior
        appAwareModesEnabled = settings.appAwareModesEnabled
        prepareSelectedModelIfInstalled()
        updateModelMenuUI()
    }

    private func applyPrivacyDeletionDefaults() {
        let settings = appSettingsStore.load()
        cleanupMode = settings.cleanupMode
        shortcutSettings = settings.shortcutSettings
        insertionTargetBehavior = settings.insertionTargetBehavior
        appAwareModesEnabled = settings.appAwareModesEnabled
        appModeSettings.refresh()
        memorySnapshot = .empty
        updateModelMenuUI()
        updatePermissionMenuItem()
    }

    private func initializeLearning() async {
        do {
            let legacyReplacements = dictionaryEngine.listCustomReplacements()
            _ = try await learningStore.migrateLegacyVocabulary(
                legacyReplacements,
                userDefaults: appSettingsStore.defaults
            )
            memorySnapshot = try await learningStore.memorySnapshot()
            try await learningStore.runRetention()
        } catch {
            memorySnapshot = .empty
            NSLog("Flint learning storage unavailable; continuing with built-in vocabulary: \(error.localizedDescription)")
        }
    }

    private func vocabularyApplicationOptions() -> [VocabularyApplicationOption] {
        var options = SettingsModel.runningApplications()
        var seen = Set(options.map(\.bundleIdentifier))
        for entry in recentDictationBuffer.newestFirst {
            guard let bundleIdentifier = entry.applicationBundleID,
                  !bundleIdentifier.isEmpty,
                  seen.insert(bundleIdentifier).inserted else { continue }
            options.append(VocabularyApplicationOption(
                name: entry.applicationName ?? bundleIdentifier,
                bundleIdentifier: bundleIdentifier
            ))
        }
        return options.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func prepareSelectedModelIfInstalled(force: Bool = false) {
        let tier = modelManager.selectedTier()
        guard modelManager.metadata(for: tier).isInstalled else {
            cancelModelPreparation()
            updateModelMenuUI()
            return
        }
        guard let generation = modelPreparation.begin(tier: tier, force: force) else { return }

        modelPreparationTask?.cancel()
        modelPreparationTimeoutTask?.cancel()
        updateModelMenuUI()
        NSLog("Flint is preparing the \(tier.displayName) model.")

        modelPreparationTask = Task { [weak self, transcriptionEngine] in
            do {
                try await transcriptionEngine.prepareModel(for: tier)
                guard !Task.isCancelled else { return }
                self?.completeModelPreparation(tier: tier, generation: generation)
            } catch {
                guard !Task.isCancelled else { return }
                self?.failModelPreparation(tier: tier, generation: generation, error: error)
            }
        }

        modelPreparationTimeoutTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(120))
            } catch {
                return
            }
            self?.timeOutModelPreparation(tier: tier, generation: generation)
        }
    }

    private func completeModelPreparation(tier: ModelTier, generation: Int) {
        guard modelPreparation.complete(tier: tier, generation: generation) else { return }
        modelPreparationTask = nil
        modelPreparationTimeoutTask?.cancel()
        modelPreparationTimeoutTask = nil
        updateModelMenuUI()
        if modelManager.selectedTier() == tier, !isRecording {
            overlay.show(state: .ready)
        }
        NSLog("Flint \(tier.displayName) model is ready.")
    }

    private func failModelPreparation(tier: ModelTier, generation: Int, error: Error) {
        guard modelPreparation.fail(
            tier: tier,
            generation: generation,
            message: error.localizedDescription
        ) else { return }
        modelPreparationTask = nil
        modelPreparationTimeoutTask?.cancel()
        modelPreparationTimeoutTask = nil
        updateModelMenuUI()
        overlay.show(state: .error("Model preparation failed. Press the dictation shortcut to retry."))
        NSLog("Flint model preparation failed: \(error.localizedDescription)")
    }

    private func timeOutModelPreparation(tier: ModelTier, generation: Int) {
        let message = "Model preparation timed out."
        guard modelPreparation.fail(tier: tier, generation: generation, message: message) else { return }
        modelPreparationTask?.cancel()
        modelPreparationTask = nil
        modelPreparationTimeoutTask = nil
        updateModelMenuUI()
        overlay.show(state: .error("Model preparation took too long. Press the dictation shortcut to retry."))
        NSLog("Flint \(tier.displayName) model preparation timed out.")
    }

    private func cancelModelPreparation() {
        modelPreparationTask?.cancel()
        modelPreparationTask = nil
        modelPreparationTimeoutTask?.cancel()
        modelPreparationTimeoutTask = nil
        modelPreparation.reset()
    }

    private func beginProcessingTimeout(for processingID: UUID) {
        processingTimeoutTask?.cancel()
        activeProcessingID = processingID
        processingTimeoutTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(90))
            } catch {
                return
            }

            guard let self, activeProcessingID == processingID else { return }
            activeProcessingID = nil
            processingTimeoutTask = nil
            overlay.show(state: .error("Transcription timed out. Try again or choose a smaller model."))
            dictationFeedback.perform(.failed, settings: appSettingsStore.load())
        }
    }

    private func endProcessingTimeout(for processingID: UUID) {
        guard activeProcessingID == processingID else { return }
        processingTimeoutTask?.cancel()
        processingTimeoutTask = nil
        activeProcessingID = nil
    }

    private func synchronizeShortcutMonitoringWithPermissions(reportFailure: Bool) {
        let snapshot = permissionManager.snapshot()
        updatePermissionMenuItem()
        guard ShortcutMonitoringPermissionPolicy.shouldStart(for: snapshot) else {
            shortcutManager.stop()
            return
        }
        ensureShortcutMonitoringStarted(reportFailure: reportFailure)
    }

    private func ensureShortcutMonitoringStarted(reportFailure: Bool = true) {
        switch shortcutManager.start() {
        case .started:
            break
        case .eventTapUnavailable:
            guard !shortcutManager.isRunning else { return }
            guard reportFailure else { return }
            let accessibility = permissionManager.snapshot().status(for: .accessibility)
            let message = accessibility.isReady
                ? PermissionStatus.shortcutMonitoringFailureMessage
                : accessibility.failureMessage
            overlay.show(state: .error(message))
            dictationFeedback.perform(.failed, settings: appSettingsStore.load())
        }
    }

    private func startDictation() async {
        guard !isRecording else { return }

        if let licenseMessage = licenseAuthorization.blockingMessage {
            overlay.show(state: .error(licenseMessage))
            dictationFeedback.perform(.failed, settings: appSettingsStore.load())
            return
        }

        let selectedTier = modelManager.selectedTier()
        guard modelManager.metadata(for: selectedTier).isInstalled else {
            overlay.show(state: .error("Download the selected model before dictation."))
            dictationFeedback.perform(.failed, settings: appSettingsStore.load())
            return
        }
        if modelPreparation.preparingTier == selectedTier {
            overlay.show(state: .preparingModel)
            return
        }
        if modelPreparation.error(for: selectedTier) != nil {
            prepareSelectedModelIfInstalled(force: true)
            overlay.show(state: .preparingModel)
            return
        }

        do {
            didCancelCurrentRecording = false
            recordingStartedAt = Date()
            recordingStartActiveApp = activeAppDetector.detect()
            let settings = appSettingsStore.load()
            recordingCleanupMode = resolvedCleanupMode(
                for: recordingStartActiveApp,
                settings: settings
            )
            focusedStartInsertionTarget = textInsertionEngine.captureFocusedTarget()
            isRecording = true
            overlay.resetAudioLevel()
            overlay.show(state: .listening)
            try await recorder.start(microphoneID: settings.microphoneID)
            guard isRecording else {
                let audioURL = try? recorder.stop()
                if let audioURL {
                    try? FileManager.default.removeItem(at: audioURL)
                }
                stopAudioMetering()
                return
            }
            dictationFeedback.perform(.started, settings: appSettingsStore.load())
            startAudioMetering()
        } catch {
            isRecording = false
            recordingStartedAt = nil
            recordingStartActiveApp = nil
            recordingCleanupMode = nil
            focusedStartInsertionTarget = nil
            stopAudioMetering()
            updateCleanupModeUI()
            if let recorderError = error as? AudioRecorder.RecorderError,
               recorderError == .microphonePermissionDenied {
                overlay.show(state: .error(PermissionStatus(kind: .microphone, readiness: .denied).failureMessage))
                updatePermissionMenuItem()
            } else if let failure = error as? AudioRecorder.RecorderError, failure == .microphoneUnavailable {
                overlay.show(state: .error(failure.localizedDescription))
            } else {
                overlay.show(state: .error("Microphone recording failed."))
            }
            dictationFeedback.perform(.failed, settings: appSettingsStore.load())
        }
    }

    private func finishDictation() async {
        guard isRecording else { return }

        isRecording = false
        stopAudioMetering()
        let startedAt = recordingStartedAt
        let activeApp = recordingStartActiveApp
        let effectiveMode = recordingCleanupMode
        defer {
            focusedStartInsertionTarget = nil
            recordingStartedAt = nil
            recordingStartActiveApp = nil
            recordingCleanupMode = nil
            updateCleanupModeUI()
        }

        let audioURL: URL
        do {
            audioURL = try recorder.stop()
            dictationFeedback.perform(.stopped, settings: appSettingsStore.load())
        } catch {
            let message = (error as? AudioRecorder.RecorderError)?.errorDescription ?? "Microphone recording failed."
            overlay.show(state: .error(message))
            dictationFeedback.perform(.failed, settings: appSettingsStore.load())
            return
        }
        defer { try? FileManager.default.removeItem(at: audioURL) }

        if didCancelCurrentRecording {
            overlay.show(state: .cancelled)
            dictationFeedback.perform(.cancelled, settings: appSettingsStore.load())
            return
        }

        do {
            overlay.show(state: .processingLocally)
            let processingID = UUID()
            beginProcessingTimeout(for: processingID)
            defer { endProcessingTimeout(for: processingID) }

            let appliedSettings = appSettingsStore.load()
            let appliedCleanupMode = effectiveMode ?? resolvedCleanupMode(for: activeApp, settings: appliedSettings)
            let appliedTier = modelManager.selectedTier()
            let transcript = try await transcriptionEngine.transcribe(audioFileURL: audioURL, tier: appliedTier)
            guard activeProcessingID == processingID else { return }
            let dictionaryResult = dictionaryEngine.apply(
                to: transcript,
                snapshot: memorySnapshot,
                activeApp: activeApp,
                language: appliedSettings.language
            )
            let cleanedTranscript = cleanupEngine.clean(
                dictionaryResult.text,
                mode: appliedCleanupMode,
                preferences: CleanupPreferences(
                    removeFillerWords: appliedSettings.removeFillerWords,
                    addTerminalPunctuation: appliedSettings.addTerminalPunctuation
                )
            )

            guard let usableTranscript = DictationOutputPolicy.usableOutput(from: cleanedTranscript) else {
                overlay.show(state: .error(DictationOutputPolicy.emptyOutputMessage))
                dictationFeedback.perform(.failed, settings: appSettingsStore.load())
                return
            }

            if appliedSettings.autoInsert {
                overlay.show(state: .inserting)
            }
            let result = await textInsertionEngine.deliver(
                usableTranscript,
                autoInsert: appliedSettings.autoInsert,
                preferredTarget: focusedStartInsertionTarget,
                targetBehavior: insertionTargetBehavior
            )
            recentDictationBuffer.append(RecentDictation(
                rawText: transcript,
                insertedText: usableTranscript,
                applicationName: activeApp?.name,
                applicationBundleID: activeApp?.bundleIdentifier,
                language: appliedSettings.language,
                cleanupMode: appliedCleanupMode,
                deliveryResult: result
            ))
            fixThisDictationMenuItem?.isEnabled = true
            fixThisDictationWindow?.update(entries: recentDictationBuffer.newestFirst)
            if result == .inserted {
                overlay.show(state: .inserted)
                dictationFeedback.perform(.inserted, settings: appSettingsStore.load())
            } else if !permissionManager.snapshot().status(for: .accessibility).isReady {
                overlay.show(state: .error(PermissionStatus(kind: .accessibility, readiness: .denied).failureMessage))
                updatePermissionMenuItem()
                dictationFeedback.perform(.failed, settings: appSettingsStore.load())
            } else {
                overlay.show(state: .copiedToClipboard)
            }
            Task { [learningMetrics] in
                await learningMetrics.increment(.completedUsableDictations)
                let appliedCount = dictionaryResult.matchedMemoryCounts.values.reduce(0, +)
                if appliedCount > 0 {
                    await learningMetrics.increment(.activeMemoriesApplied, by: appliedCount)
                }
            }
            recordHistoryIfEnabled(
                rawTranscript: transcript,
                finalText: usableTranscript,
                durationMS: durationMS(startedAt: startedAt),
                activeApp: activeApp,
                mode: appliedCleanupMode,
                modelName: appliedTier.modelName,
                settings: appliedSettings
            )
            if !dictionaryResult.matchedMemoryCounts.isEmpty {
                Task { [learningStore] in
                    try? await learningStore.incrementUsageCounts(dictionaryResult.matchedMemoryCounts)
                }
            }
        } catch {
            overlay.show(state: .error(TranscriptionEngine.userFacingMessage(for: error)))
            dictationFeedback.perform(.failed, settings: appSettingsStore.load())
        }
    }

    private func cancelDictation() async {
        guard isRecording else { return }
        didCancelCurrentRecording = true
        isRecording = false
        recordingStartedAt = nil
        recordingStartActiveApp = nil
        recordingCleanupMode = nil
        stopAudioMetering()
        focusedStartInsertionTarget = nil
        if let audioURL = try? recorder.stop() {
            try? FileManager.default.removeItem(at: audioURL)
        }
        updateCleanupModeUI()
        overlay.show(state: .cancelled)
        dictationFeedback.perform(.cancelled, settings: appSettingsStore.load())
    }

    private func startAudioMetering() {
        stopAudioMetering()

        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateAudioMeter()
            }
        }
        audioMeterTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopAudioMetering() {
        audioMeterTimer?.invalidate()
        audioMeterTimer = nil
        overlay.resetAudioLevel()
    }

    private func updateAudioMeter() {
        guard isRecording else {
            stopAudioMetering()
            return
        }

        let powerLevels = recorder.currentPowerLevels
        overlay.updateAudioLevels(
            average: powerLevels.average,
            peak: powerLevels.peak
        )
    }

    private func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func recordHistoryIfEnabled(
        rawTranscript: String,
        finalText: String,
        durationMS: Int,
        activeApp: ActiveAppInfo?,
        mode: CleanupMode,
        modelName: String,
        settings: AppSettings
    ) {
        let historyRecorder = DictationHistoryRecorder(
            settingsProvider: { settings },
            historyStore: historyStore
        )
        do {
            _ = try historyRecorder.record(
                rawTranscript: rawTranscript,
                finalText: finalText,
                durationMS: durationMS,
                activeApp: activeApp,
                mode: mode,
                modelName: modelName,
                language: settings.language
            )
        } catch {
            NSLog("Flint history write failed: \(error.localizedDescription)")
        }
    }

    private func resolvedCleanupMode(for activeApp: ActiveAppInfo?, settings: AppSettings) -> CleanupMode {
        guard settings.appAwareModesEnabled else { return settings.cleanupMode }
        return appModeResolver.resolve(
            context: AppModeResolutionContext(
                appAwareModesEnabled: true,
                manualMode: settings.cleanupMode,
                activeAppBundleID: activeApp?.bundleIdentifier
            ),
            rules: appModeSettings.rules
        )
    }

    private func durationMS(startedAt: Date?) -> Int {
        guard let startedAt else {
            return 0
        }
        return max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
    }
}
