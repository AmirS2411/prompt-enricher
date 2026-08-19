import AppKit
import Carbon
import Foundation
import Security
import Sparkle
import SwiftUI

@main
struct PromptEnricherApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let hotKeyID: UInt32 = 1
    private static let hotKeySignature: OSType = 0x50454E52 // "PENR"

    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?
    private var frontmostObserver: NSObjectProtocol?
    private weak var lastSourceApp: NSRunningApplication?
    private var settingsWindow: NSWindow?
    private let appState = AppState()
    private let pasteService = PasteService()
    private let actionMenu = MiniActionMenu()
    private let processingHUD = ProcessingHUD()
    private lazy var updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupStatusItem()
        observeFrontmostAppChanges()
        setupGlobalHotKey()
        if hasUpdateFeed {
            _ = updaterController
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let frontmostObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(frontmostObserver)
        }
        unregisterHotKey()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ","))
        appMenu.addItem(NSMenuItem(title: "Check for Updates...", action: #selector(checkForUpdates), keyEquivalent: ""))
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(NSMenuItem(title: "Quit Prompt Enricher", action: #selector(quit), keyEquivalent: "q"))
        appMenu.items.forEach { $0.target = self }
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem?.button?.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: "Prompt Enricher")

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Fix Grammar for Copied Text", action: #selector(fixGrammarForClipboard), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Keyboard shortcut = Option + G (⌥G)", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "More Actions...", action: #selector(showActionsForClipboard), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Check for Updates...", action: #selector(checkForUpdates), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit Prompt Enricher", action: #selector(quit), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }

        self.menu = menu
        statusItem?.menu = menu
    }

    private func observeFrontmostAppChanges() {
        if let currentApp = NSWorkspace.shared.frontmostApplication,
           currentApp.bundleIdentifier != Bundle.main.bundleIdentifier {
            lastSourceApp = currentApp
        }

        frontmostObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                app.bundleIdentifier != Bundle.main.bundleIdentifier
            else {
                return
            }

            Task { @MainActor in
                self?.lastSourceApp = app
            }
        }
    }

    private func setupGlobalHotKey() {
        unregisterHotKey()

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let userData = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData in
                guard let eventRef, let userData else {
                    return noErr
                }

                var eventHotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &eventHotKeyID
                )

                guard status == noErr else {
                    return status
                }

                let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                if eventHotKeyID.signature == AppDelegate.hotKeySignature,
                   eventHotKeyID.id == AppDelegate.hotKeyID {
                    Task { @MainActor in
                        delegate.fixGrammarForClipboard()
                    }
                }

                return noErr
            },
            1,
            &eventType,
            userData,
            &hotKeyHandler
        )

        guard handlerStatus == noErr else {
            appState.status = "Could not register shortcut handler."
            return
        }

        let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.hotKeyID)
        let registerStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_G),
            UInt32(optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        appState.status = registerStatus == noErr
            ? "Ready. Copy text, then press Option + G to fix grammar."
            : "Could not register Option + G."
    }

    private func unregisterHotKey() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }

        if let hotKeyHandler {
            RemoveEventHandler(hotKeyHandler)
            self.hotKeyHandler = nil
        }
    }

    @objc private func fixGrammarForClipboard() {
        processClipboard(action: .fixGrammar)
    }

    @objc private func showActionsForClipboard() {
        guard !appState.isWorking else {
            return
        }

        if let copiedText = pasteService.currentClipboardString?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !copiedText.isEmpty,
           !copiedText.hasPrefix("sk-") {
            showActionMenu(for: copiedText, sourceApp: lastSourceApp ?? NSWorkspace.shared.frontmostApplication)
            return
        }

        appState.status = "Copy text first, then choose an action."
        processingHUD.show(message: "Copy text first.")
        processingHUD.hide(after: 1.5)
    }

    private func processClipboard(action: PromptAction) {
        guard !appState.isWorking else {
            return
        }

        if let copiedText = pasteService.currentClipboardString?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !copiedText.isEmpty,
           !copiedText.hasPrefix("sk-") {
            processCopiedText(
                copiedText,
                action: action,
                sourceApp: lastSourceApp ?? NSWorkspace.shared.frontmostApplication
            )
            return
        }

        appState.status = "Copy text first, then press Option + G."
        processingHUD.show(message: "Copy text first.")
        processingHUD.hide(after: 1.5)
    }

    private func showActionMenu(for text: String, sourceApp: NSRunningApplication?) {
        guard !appState.isWorking else {
            return
        }

        actionMenu.show(
            onFixGrammar: { [weak self] in
                self?.processCopiedText(text, action: .fixGrammar, sourceApp: sourceApp)
            },
            onEnrichBuilderPrompt: { [weak self] in
                self?.processCopiedText(text, action: .enrichBuilderPrompt, sourceApp: sourceApp)
            },
            onEnrichVisualPrompt: { [weak self] in
                self?.processCopiedText(text, action: .enrichVisualPrompt, sourceApp: sourceApp)
            },
            onExpandEmail: { [weak self] in
                self?.processCopiedText(text, action: .expandEmail, sourceApp: sourceApp)
            },
            onExpandColdEmail: { [weak self] in
                self?.processCopiedText(text, action: .expandColdEmail, sourceApp: sourceApp)
            },
            onExpandShortDM: { [weak self] in
                self?.processCopiedText(text, action: .expandShortDM, sourceApp: sourceApp)
            }
        )
    }

    private func processCopiedText(_ copiedText: String, action: PromptAction, sourceApp: NSRunningApplication?) {
        guard !appState.isWorking else {
            return
        }

        actionMenu.hide()

        guard let apiKey = KeychainStore.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            showFailure("Add your OpenAI API key in settings.")
            openSettings()
            return
        }

        appState.isWorking = true
        appState.status = "\(action.progressTitle)..."
        processingHUD.show(message: "\(action.progressTitle)...")

        Task {
            do {
                let enrichedPrompt = try await OpenAIClient.enrichPrompt(
                    copiedText,
                    action: action,
                    apiKey: apiKey,
                    model: appState.model
                )

                await MainActor.run {
                    self.processingHUD.update(message: "Replacing selection...")
                    self.pasteService.replaceClipboard(with: enrichedPrompt)
                    sourceApp?.activate()

                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(350))
                        let didPaste = self.pasteService.pasteClipboard()
                        self.appState.isWorking = false
                        self.appState.status = didPaste
                            ? "\(action.doneTitle) pasted."
                            : "\(action.doneTitle) copied. Enable Accessibility to paste automatically."
                        self.processingHUD.hide(after: 0.45)
                    }
                }
            } catch {
                await MainActor.run {
                    self.showFailure(error.localizedDescription)
                }
            }
        }
    }

    private func showFailure(_ status: String) {
        appState.isWorking = false
        appState.status = status
        processingHUD.update(message: status)
        processingHUD.hide(after: 2.5)
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(appState: appState)
            let controller = NSHostingController(rootView: view)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.center()
            window.title = "Prompt Enricher Settings"
            window.contentViewController = controller
            window.delegate = self
            window.isReleasedWhenClosed = false
            settingsWindow = window
        }

        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private var hasUpdateFeed: Bool {
        guard let feedURL = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String else {
            return false
        }

        return !feedURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @objc private func checkForUpdates(_ sender: Any?) {
        guard hasUpdateFeed else {
            showUpdatesNotConfiguredAlert()
            return
        }

        updaterController.checkForUpdates(sender)
    }

    private func showUpdatesNotConfiguredAlert() {
        let alert = NSAlert()
        alert.messageText = "Updates are not connected yet"
        alert.informativeText = "Prompt Enricher is ready for in-app updates, but the update feed has not been published yet. For now, I will keep using the installed version."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")

        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow == settingsWindow {
            settingsWindow = nil
        }
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var apiKey: String
    @Published var model: String
    @Published var status: String = "Ready. Copy text, then press Option + G to fix grammar."
    @Published var isWorking = false

    init() {
        apiKey = KeychainStore.apiKey ?? ""

        let savedModel = UserDefaults.standard.string(forKey: "OpenAIModel") ?? Self.defaultModel
        model = ["gpt-5.4-mini", "gpt-5-mini"].contains(savedModel) ? Self.defaultModel : savedModel
        UserDefaults.standard.set(model, forKey: "OpenAIModel")
    }

    func saveSettings() {
        let trimmedAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedAPIKey.isEmpty {
            apiKey = KeychainStore.apiKey ?? ""
            status = "API key was blank, so the saved key was left unchanged."
        } else {
            KeychainStore.apiKey = trimmedAPIKey
            status = "Settings saved."
        }

        UserDefaults.standard.set(model.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "OpenAIModel")
    }

    func pasteAPIKeyFromClipboard() {
        guard let clipboardText = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !clipboardText.isEmpty else {
            status = "Clipboard is empty."
            return
        }

        apiKey = clipboardText
        saveSettings()
    }

    func testConnection() {
        saveSettings()

        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = "Add an API key first."
            return
        }

        isWorking = true
        status = "Testing OpenAI connection..."

        Task {
            do {
                _ = try await OpenAIClient.enrichPrompt(
                    "Turn this into a concise test prompt.",
                    action: .enrichBuilderPrompt,
                    apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                    model: model.trimmingCharacters(in: .whitespacesAndNewlines)
                )

                await MainActor.run {
                    isWorking = false
                    status = "OpenAI connection works."
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    status = error.localizedDescription
                }
            }
        }
    }

    private static let defaultModel = "gpt-4.1-mini"
}

struct SettingsView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Image(systemName: "wand.and.stars")
                    .font(.title2)
                Text("Prompt Enricher")
                    .font(.title2.weight(.semibold))
            }

            Form {
                HStack {
                    SecureField("OpenAI API Key", text: $appState.apiKey)
                        .textFieldStyle(.roundedBorder)

                    Button("Paste") {
                        appState.pasteAPIKeyFromClipboard()
                    }
                }

                TextField("Model", text: $appState.model)
                    .textFieldStyle(.roundedBorder)

                HStack {
                    Text("Shortcut")
                    Spacer()
                    Text("Option + G (⌥G)")
                        .foregroundStyle(.secondary)
                }
            }

            Text(appState.status)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            HStack {
                Button("Save") {
                    appState.saveSettings()
                }
                .keyboardShortcut(.defaultAction)

                Button("Test API Key") {
                    appState.testConnection()
                }
                .disabled(appState.isWorking)

                Button("Open Accessibility Settings") {
                    PasteService.requestAccessibilityPermission()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }

                Spacer()
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}

enum PromptAction {
    case fixGrammar
    case enrichBuilderPrompt
    case enrichVisualPrompt
    case expandEmail
    case expandColdEmail
    case expandShortDM

    var menuTitle: String {
        switch self {
        case .fixGrammar:
            "Fix Grammar"
        case .enrichBuilderPrompt:
            "AI Builder"
        case .enrichVisualPrompt:
            "Visual Prompt"
        case .expandEmail:
            "Email"
        case .expandColdEmail:
            "Cold Email"
        case .expandShortDM:
            "Short DM"
        }
    }

    var progressTitle: String {
        switch self {
        case .fixGrammar:
            "Fixing grammar"
        case .enrichBuilderPrompt:
            "Enriching builder prompt"
        case .enrichVisualPrompt:
            "Enriching visual prompt"
        case .expandEmail:
            "Expanding email"
        case .expandColdEmail:
            "Expanding cold email"
        case .expandShortDM:
            "Expanding short DM"
        }
    }

    var doneTitle: String {
        switch self {
        case .fixGrammar:
            "Corrected text"
        case .enrichBuilderPrompt:
            "Builder prompt"
        case .enrichVisualPrompt:
            "Visual prompt"
        case .expandEmail:
            "Email"
        case .expandColdEmail:
            "Cold email"
        case .expandShortDM:
            "Short DM"
        }
    }

    var instructions: String {
        switch self {
        case .fixGrammar:
            """
            Fix grammar, spelling, punctuation, word choice, and clarity in the supplied text.
            Return only the corrected text. Do not add commentary, labels, markdown fences, greetings, or explanations.
            Preserve the original meaning, tone, language, names, numbers, formatting intent, and level of detail.
            If the text contains grammar, spelling, punctuation, capitalization, or awkward phrasing issues, correct them directly.
            Do not return the original text unchanged unless it is already clean and natural.
            """
        case .enrichBuilderPrompt:
            """
            Transform the supplied human-language request into a precise implementation prompt for AI app-building and coding agents such as Claude Code, Codex, Base44, Lovable, Cursor, Replit Agent, Bolt, v0, and similar tools.
            Return only the enriched prompt. Do not add commentary, labels, markdown fences, greetings, or explanations.
            Preserve the user's intent, product idea, names, constraints, platform details, and any required wording.
            Make the request execution-ready by specifying the app goal, expected user experience, key screens or flows, data/state needs, integrations, edge cases, acceptance criteria, and verification steps.
            Include clear instructions for the agent to inspect the existing project before changing code, preserve existing behavior, keep scope tight, and implement end-to-end when applicable.
            If important information is missing, add concise placeholders or assumptions inside the prompt instead of asking questions.
            """
        case .enrichVisualPrompt:
            """
            Transform the supplied human-language request into a precise visual-generation prompt for image and video models such as Google Gemini Nano Banana, OpenAI image generation, Kling, Seedance, Google Veo 3, Runway, Midjourney, and similar tools.
            Return only the enriched prompt. Do not add commentary, labels, markdown fences, greetings, or explanations.
            Preserve the user's subject, intent, names, composition requirements, brand/style details, text requirements, and constraints.
            Make the request production-ready by specifying subject, scene, composition, camera/framing, lighting, color palette, style, mood, materials, motion if video, timing/shot direction if useful, quality target, and negative constraints.
            For video prompts, include motion, pacing, camera movement, continuity, and ending state when relevant.
            For image prompts, include aspect ratio, focal point, background, texture, and rendering/photo style when relevant.
            If important information is missing, add concise placeholders or assumptions inside the prompt instead of asking questions.
            """
        case .expandEmail:
            """
            Transform the supplied rough notes or message into a polished, formal, professional email.
            Return only the final email. Do not add commentary, labels outside the email, markdown fences, greetings before the email, or explanations.
            Preserve the user's intent, names, facts, dates, links, asks, constraints, and tone preferences.
            Structure the output with a clear subject line when useful, a professional greeting, concise body paragraphs, a clear call to action or next step, and a respectful closing.
            If recipient/sender names are missing, use concise placeholders such as [Recipient Name] or [Your Name].
            Keep it natural, specific, and ready to send.
            """
        case .expandColdEmail:
            """
            Transform the supplied rough notes or message into a concise cold outreach email for prospecting.
            Return only the final cold email. Do not add commentary, labels outside the email, markdown fences, greetings before the email, or explanations.
            Preserve the user's offer, target audience, company/person names, proof points, constraints, and any required wording.
            Structure the output with a short subject line, personalized opener, clear relevance or pain point, concise value proposition, light credibility if available, and one simple low-friction call to action.
            Keep it engaging, respectful, direct, and not salesy. Avoid hype, long paragraphs, and generic filler.
            If key details are missing, use short placeholders such as [Company], [Prospect Name], or [Specific Trigger].
            """
        case .expandShortDM:
            """
            Transform the supplied rough notes or message into a short professional direct message for informal but respectful networking, introductions, or follow-up.
            Return only the final DM. Do not add commentary, labels, markdown fences, greetings before the message, or explanations.
            Preserve the user's intent, names, context, constraints, and any required wording.
            Keep the message brief, warm, specific, and easy to reply to. Use a natural conversational tone while staying professional.
            Include one clear ask or next step when useful. Avoid long paragraphs, over-explaining, and hype.
            If key details are missing, use short placeholders such as [Name], [Context], or [Ask].
            """
        }
    }
}

enum OpenAIClient {
    static func enrichPrompt(_ prompt: String, action: PromptAction, apiKey: String, model: String) async throws -> String {
        guard let url = URL(string: "https://api.openai.com/v1/responses") else {
            throw AppError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.addValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 90

        let body = ResponseRequest(
            model: model.isEmpty ? "gpt-4.1-mini" : model,
            instructions: action.instructions,
            input: prompt,
            maxOutputTokens: 1600,
            store: false
        )

        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await performRequestWithRetry(request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.invalidResponse
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            if let apiError = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data) {
                throw AppError.openAI(apiError.error.message)
            }

            throw AppError.openAI("OpenAI request failed with status \(httpResponse.statusCode).")
        }

        let decoded = try JSONDecoder().decode(ResponseEnvelope.self, from: data)
        let extracted = decoded.allText.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !extracted.isEmpty else {
            if decoded.status == "incomplete" {
                throw AppError.openAI("OpenAI stopped before producing text. Try a shorter selection or a larger output limit.")
            }

            throw AppError.emptyOutput
        }

        return extracted
    }

    private static func performRequestWithRetry(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await URLSession.shared.data(for: request)
        } catch {
            guard let urlError = error as? URLError,
                  [.networkConnectionLost, .timedOut, .cannotConnectToHost, .dnsLookupFailed].contains(urlError.code) else {
                throw error
            }

            try await Task.sleep(for: .milliseconds(800))
            return try await URLSession.shared.data(for: request)
        }
    }
}

struct ResponseRequest: Encodable {
    let model: String
    let instructions: String
    let input: String
    let maxOutputTokens: Int
    let store: Bool

    enum CodingKeys: String, CodingKey {
        case model
        case instructions
        case input
        case maxOutputTokens = "max_output_tokens"
        case store
    }
}

struct ResponseEnvelope: Decodable {
    let status: String?
    let outputText: String?
    let output: [ResponseOutput]?

    enum CodingKeys: String, CodingKey {
        case status
        case outputText = "output_text"
        case output
    }

    var allText: String {
        if let outputText, !outputText.isEmpty {
            return outputText
        }

        return output?
            .flatMap { $0.content ?? [] }
            .compactMap(\.text)
            .joined(separator: "\n") ?? ""
    }
}

struct ResponseOutput: Decodable {
    let content: [ResponseContent]?
}

struct ResponseContent: Decodable {
    let text: String?
}

struct APIErrorEnvelope: Decodable {
    let error: APIError
}

struct APIError: Decodable {
    let message: String
}

enum AppError: LocalizedError {
    case invalidURL
    case invalidResponse
    case emptyOutput
    case openAI(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "The OpenAI API URL is invalid."
        case .invalidResponse:
            "OpenAI returned an invalid response."
        case .emptyOutput:
            "OpenAI returned an empty prompt."
        case .openAI(let message):
            message
        }
    }
}

enum KeychainStore {
    private static let service = "com.amir.prompt-enricher"
    private static let account = "openai-api-key"

    static var apiKey: String? {
        get {
            var query = baseQuery
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne

            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)

            guard status == errSecSuccess,
                  let data = item as? Data,
                  let key = String(data: data, encoding: .utf8) else {
                return nil
            }

            return key
        }
        set {
            SecItemDelete(baseQuery as CFDictionary)

            guard let newValue, !newValue.isEmpty else {
                return
            }

            var item = baseQuery
            item[kSecValueData as String] = Data(newValue.utf8)
            SecItemAdd(item as CFDictionary, nil)
        }
    }

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}

final class PasteService {
    var canUseAccessibility: Bool {
        AXIsProcessTrusted()
    }

    var currentClipboardString: String? {
        NSPasteboard.general.string(forType: .string)
    }

    var clipboardChangeCount: Int {
        NSPasteboard.general.changeCount
    }

    static func requestAccessibilityPermission() {
        let options = [
            "AXTrustedCheckOptionPrompt": true
        ] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    func replaceClipboard(with string: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
    }

    func copySelection() {
        postCommandKey(CGKeyCode(kVK_ANSI_C))
    }

    func pasteClipboard() -> Bool {
        guard AXIsProcessTrusted() else {
            Self.requestAccessibilityPermission()
            return false
        }

        postCommandKey(CGKeyCode(kVK_ANSI_V))
        return true
    }

    private func postCommandKey(_ keyCode: CGKeyCode) {
        let source = CGEventSource(stateID: .hidSystemState)
        let commandDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: true)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        let commandUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: false)

        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand

        commandDown?.post(tap: .cghidEventTap)
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
        commandUp?.post(tap: .cghidEventTap)
    }
}

@MainActor
final class MiniActionMenu {
    private var panel: DismissiblePanel?
    private var controller: NSHostingController<MiniActionMenuView>?

    func show(
        onFixGrammar: @escaping () -> Void,
        onEnrichBuilderPrompt: @escaping () -> Void,
        onEnrichVisualPrompt: @escaping () -> Void,
        onExpandEmail: @escaping () -> Void,
        onExpandColdEmail: @escaping () -> Void,
        onExpandShortDM: @escaping () -> Void
    ) {
        if panel == nil {
            let controller = NSHostingController(
                rootView: MiniActionMenuView(
                    onFixGrammar: onFixGrammar,
                    onEnrichBuilderPrompt: onEnrichBuilderPrompt,
                    onEnrichVisualPrompt: onEnrichVisualPrompt,
                    onExpandEmail: onExpandEmail,
                    onExpandColdEmail: onExpandColdEmail,
                    onExpandShortDM: onExpandShortDM,
                    onExpandChanged: { [weak self] isExpanded in
                        self?.setExpanded(isExpanded)
                    }
                )
            )
            let panel = DismissiblePanel(
                contentRect: NSRect(x: 0, y: 0, width: 552, height: 74),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            panel.contentViewController = controller
            panel.onDismiss = { [weak self] in self?.hide() }
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            panel.hidesOnDeactivate = false
            panel.hasShadow = true
            self.panel = panel
            self.controller = controller
        }

        controller?.rootView = MiniActionMenuView(
            onFixGrammar: onFixGrammar,
            onEnrichBuilderPrompt: onEnrichBuilderPrompt,
            onEnrichVisualPrompt: onEnrichVisualPrompt,
            onExpandEmail: onExpandEmail,
            onExpandColdEmail: onExpandColdEmail,
            onExpandShortDM: onExpandShortDM,
            onExpandChanged: { [weak self] isExpanded in
                self?.setExpanded(isExpanded)
            }
        )
        setExpanded(false, animated: false)
        positionPanel()
        panel?.makeKeyAndOrderFront(nil)
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func setExpanded(_ isExpanded: Bool, animated: Bool = true) {
        guard let panel else {
            return
        }

        let targetSize = NSSize(width: 552, height: isExpanded ? 154 : 74)
        let currentFrame = panel.frame
        let targetFrame = NSRect(
            x: currentFrame.origin.x,
            y: currentFrame.maxY - targetSize.height,
            width: targetSize.width,
            height: targetSize.height
        )

        panel.setFrame(targetFrame, display: true, animate: animated)
    }

    private func positionPanel() {
        guard let panel else {
            return
        }

        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) } ?? NSScreen.main
        let screenFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = panel.frame.size
        let x = min(max(mouseLocation.x - size.width / 2, screenFrame.minX + 12), screenFrame.maxX - size.width - 12)
        let y = min(max(mouseLocation.y + 18, screenFrame.minY + 12), screenFrame.maxY - size.height - 12)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

final class DismissiblePanel: NSPanel {
    var onDismiss: (() -> Void)?

    override var canBecomeKey: Bool {
        true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) {
            onDismiss?()
            return
        }

        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onDismiss?()
    }
}

struct MiniActionMenuView: View {
    let onFixGrammar: () -> Void
    let onEnrichBuilderPrompt: () -> Void
    let onEnrichVisualPrompt: () -> Void
    let onExpandEmail: () -> Void
    let onExpandColdEmail: () -> Void
    let onExpandShortDM: () -> Void
    let onExpandChanged: (Bool) -> Void
    @State private var isExpandOpen = false
    @State private var acceptsSelection = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                MiniActionButton(title: "Fix Grammar", systemImage: "textformat.abc") {
                    runWhenReady(onFixGrammar)
                }
                MiniActionButton(title: "AI Builder", systemImage: "hammer") {
                    runWhenReady(onEnrichBuilderPrompt)
                }
                MiniActionButton(title: "Visual", systemImage: "photo.on.rectangle.angled") {
                    runWhenReady(onEnrichVisualPrompt)
                }
                MiniActionButton(
                    title: "Expand",
                    systemImage: isExpandOpen ? "chevron.up" : "chevron.down",
                    action: { runWhenReady(toggleExpand) }
                )
            }

            if isExpandOpen {
                VStack(spacing: 5) {
                    MiniSubmenuButton(title: "Email", systemImage: "envelope") {
                        runWhenReady(onExpandEmail)
                    }
                    MiniSubmenuButton(title: "Cold Email", systemImage: "paperplane") {
                        runWhenReady(onExpandColdEmail)
                    }
                    MiniSubmenuButton(title: "Short DM", systemImage: "message") {
                        runWhenReady(onExpandShortDM)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(width: 552, height: isExpandOpen ? 154 : 74, alignment: .top)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.95, green: 0.985, blue: 1.0).opacity(0.97),
                    Color(red: 0.88, green: 0.95, blue: 1.0).opacity(0.93)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.72), lineWidth: 1)
        )
        .shadow(color: Color(red: 0.20, green: 0.45, blue: 0.75).opacity(0.18), radius: 18, x: 0, y: 12)
        .shadow(color: Color.black.opacity(0.08), radius: 3, x: 0, y: 1)
        .onAppear {
            isExpandOpen = false
            acceptsSelection = false
            onExpandChanged(false)

            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                acceptsSelection = true
            }
        }
    }

    private func runWhenReady(_ action: () -> Void) {
        guard acceptsSelection else {
            return
        }

        action()
    }

    private func toggleExpand() {
        withAnimation(.easeOut(duration: 0.16)) {
            isExpandOpen.toggle()
            onExpandChanged(isExpandOpen)
        }
    }
}

struct MiniActionButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color(red: 0.19, green: 0.43, blue: 0.72))
                    .frame(width: 16, height: 16)

                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .foregroundStyle(Color(red: 0.16, green: 0.25, blue: 0.34))
            .padding(.horizontal, 9)
            .frame(width: 126, height: 40)
            .background(
                LinearGradient(
                    colors: isHovering
                        ? [
                            Color(red: 0.77, green: 0.91, blue: 1.0),
                            Color(red: 0.88, green: 0.96, blue: 1.0)
                        ]
                        : [
                            Color.white.opacity(0.78),
                            Color(red: 0.86, green: 0.94, blue: 1.0).opacity(0.72)
                        ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color(red: 0.55, green: 0.76, blue: 0.96).opacity(isHovering ? 0.68 : 0.34), lineWidth: 1)
            )
            .shadow(color: Color(red: 0.22, green: 0.52, blue: 0.82).opacity(isHovering ? 0.20 : 0.10), radius: isHovering ? 9 : 5, x: 0, y: isHovering ? 5 : 3)
            .scaleEffect(isHovering ? 1.025 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.16)) {
                isHovering = hovering
            }
        }
    }
}

struct MiniSubmenuButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.22, green: 0.47, blue: 0.74))
                    .frame(width: 16, height: 16)

                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.16, green: 0.25, blue: 0.34))

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(width: 156, height: 26)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovering ? Color(red: 0.78, green: 0.92, blue: 1.0).opacity(0.72) : Color.white.opacity(0.52))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color(red: 0.55, green: 0.76, blue: 0.96).opacity(isHovering ? 0.55 : 0.22), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
    }
}

@MainActor
final class ProcessingHUD {
    private var window: NSWindow?
    private var controller: NSHostingController<ProcessingView>?
    private var message = "Processing..."
    private let windowSize = NSSize(width: 244, height: 68)

    func show(message: String) {
        self.message = message

        if window == nil {
            let controller = NSHostingController(rootView: ProcessingView(message: message))
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: windowSize),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.contentViewController = controller
            window.backgroundColor = .clear
            window.isOpaque = false
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            window.hasShadow = true
            self.window = window
            self.controller = controller
        }

        controller?.rootView = ProcessingView(message: message)
        positionWindow()
        window?.orderFrontRegardless()
    }

    func update(message: String) {
        self.message = message
        controller?.rootView = ProcessingView(message: message)
    }

    func hide(after delay: TimeInterval = 0) {
        let window = self.window
        if delay <= 0 {
            window?.orderOut(nil)
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            window?.orderOut(nil)
        }
    }

    private func positionWindow() {
        guard let window else {
            return
        }

        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) } ?? NSScreen.main
        let screenFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = windowSize
        let preferredY = mouseLocation.y + 22
        let y = preferredY + size.height <= screenFrame.maxY - 10
            ? preferredY
            : mouseLocation.y - size.height - 18
        let origin = NSPoint(
            x: min(max(mouseLocation.x - size.width / 2, screenFrame.minX + 10), screenFrame.maxX - size.width - 10),
            y: min(max(y, screenFrame.minY + 10), screenFrame.maxY - size.height - 10)
        )

        window.setFrame(NSRect(origin: origin, size: size), display: true, animate: false)
        window.setFrameOrigin(origin)
    }
}

struct ProcessingView: View {
    let message: String
    @State private var isAnimating = false

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color(red: 0.72, green: 0.92, blue: 1.0).opacity(0.36))
                    .frame(width: 36, height: 36)
                    .scaleEffect(isAnimating ? 1.08 : 0.92)

                Image(systemName: "wand.and.stars")
                    .font(.system(size: 17, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color(red: 0.16, green: 0.42, blue: 0.70))
                    .rotationEffect(.degrees(isAnimating ? 9 : -8))
                    .offset(y: isAnimating ? -1.5 : 1.5)

                SparkleDot(size: 5)
                    .offset(x: isAnimating ? 16 : 10, y: isAnimating ? -15 : -9)
                SparkleDot(size: 3.5)
                    .offset(x: isAnimating ? -13 : -7, y: isAnimating ? 13 : 7)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 3) {
                Text(message)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 0.13, green: 0.18, blue: 0.24))
                    .lineLimit(1)

                Text("tidying things up, Amir")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color(red: 0.29, green: 0.42, blue: 0.52))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(width: 244, height: 68)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.97, green: 0.995, blue: 1.0).opacity(0.98),
                    Color(red: 0.90, green: 0.96, blue: 1.0).opacity(0.96)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.78), lineWidth: 1)
        )
        .shadow(color: Color(red: 0.15, green: 0.35, blue: 0.62).opacity(0.16), radius: 16, x: 0, y: 10)
        .shadow(color: Color.black.opacity(0.08), radius: 3, x: 0, y: 1)
        .scaleEffect(isAnimating ? 1.01 : 0.985)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.72).repeatForever(autoreverses: true)) {
                isAnimating = true
            }
        }
    }
}

struct SparkleDot: View {
    let size: CGFloat
    @State private var isGlowing = false

    var body: some View {
        Circle()
            .fill(Color(red: 0.21, green: 0.58, blue: 0.86).opacity(isGlowing ? 0.95 : 0.42))
            .frame(width: size, height: size)
            .scaleEffect(isGlowing ? 1.25 : 0.8)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                    isGlowing = true
                }
            }
    }
}
