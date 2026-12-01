import Cocoa
import ApplicationServices
import ServiceManagement

// MARK: - Azioni

struct ClipAction {
    let id: String
    let title: String
    let symbol: String
    let defaultOn: Bool
    let run: (String) -> Void
}

func sendKey(_ key: CGKeyCode, flags: CGEventFlags = .maskCommand) {
    let src = CGEventSource(stateID: .combinedSessionState)
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down)
        e?.flags = flags
        e?.post(tap: .cghidEventTap)
    }
}

func openURL(_ s: String) {
    if let u = URL(string: s) { NSWorkspace.shared.open(u) }
}

func detectedURL(_ text: String) -> URL? {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return nil }
    // Cerca un link ovunque nel testo selezionato (anche "vai su www.sito.it")
    if let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
        let r = NSRange(t.startIndex..., in: t)
        if let m = det.firstMatch(in: t, options: [], range: r), let u = m.url { return u }
    }
    // Dominio semplice senza schema, es. "sito.it/pagina"
    if !t.contains(" "), t.contains("."), let u = URL(string: "https://" + t), u.host?.contains(".") == true { return u }
    return nil
}

func enc(_ t: String) -> String {
    var set = CharacterSet.urlQueryAllowed
    set.remove(charactersIn: "&+=#?/")
    return t.addingPercentEncoding(withAllowedCharacters: set) ?? t
}

let browserIDs: Set<String> = [
    "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome",
    "org.mozilla.firefox", "company.thebrowser.Browser", "com.microsoft.edgemac",
    "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "app.zen-browser.zen"
]

// MARK: - Impostazioni (salvate in UserDefaults)

enum Prefs {
    static let ud = UserDefaults.standard
    static let languages: [(code: String, name: String)] = [
        ("it", "Italiano"), ("en", "English"), ("es", "Español"),
        ("fr", "Français"), ("de", "Deutsch"), ("pt", "Português")
    ]
    static var language: String {
        get { ud.string(forKey: "lang") ?? "it" }
        set { ud.set(newValue, forKey: "lang") }
    }
    static var saveHistory: Bool {
        get { ud.object(forKey: "saveHistory") as? Bool ?? true }
        set { ud.set(newValue, forKey: "saveHistory") }
    }
    static var fallback: Bool {
        get { ud.object(forKey: "fallback") as? Bool ?? true }
        set { ud.set(newValue, forKey: "fallback") }
    }
    static func isOn(_ a: ClipAction) -> Bool { ud.object(forKey: "on_" + a.id) as? Bool ?? a.defaultOn }
    static func set(_ id: String, _ on: Bool) { ud.set(on, forKey: "on_" + id) }
}

let allActions: [ClipAction] = [
    ClipAction(id: "copy", title: "Copia", symbol: "doc.on.doc", defaultOn: true) { t in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t, forType: .string)
    },
    ClipAction(id: "cut", title: "Taglia", symbol: "scissors", defaultOn: false) { _ in sendKey(7) },
    ClipAction(id: "paste", title: "Incolla", symbol: "doc.on.clipboard", defaultOn: true) { _ in sendKey(9) },
    ClipAction(id: "link", title: "Apri link", symbol: "safari", defaultOn: true) { t in
        if let u = detectedURL(t) { NSWorkspace.shared.open(u) }
    },
    ClipAction(id: "search", title: "Cerca su Google", symbol: "magnifyingglass", defaultOn: true) { t in
        openURL("https://www.google.com/search?q=\(enc(t))")
    },
    ClipAction(id: "translate", title: "Traduci", symbol: "character.bubble", defaultOn: true) { t in
        openURL("https://translate.google.com/?sl=auto&tl=\(Prefs.language)&text=\(enc(t))&op=translate")
    },
    ClipAction(id: "wiki", title: "Wikipedia", symbol: "book", defaultOn: false) { t in
        openURL("https://\(Prefs.language).wikipedia.org/w/index.php?search=\(enc(t))")
    },
    ClipAction(id: "dict", title: "Dizionario", symbol: "character.book.closed", defaultOn: true) { t in
        openURL("dict://\(enc(t))")
    },
    ClipAction(id: "upper", title: "MAIUSCOLO", symbol: "textformat.size.larger", defaultOn: false) { t in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t.uppercased(), forType: .string)
        sendKey(9)
    },
]

func buildActions(for text: String) -> [ClipAction] {
    allActions.filter { a in
        guard Prefs.isOn(a) else { return false }
        if a.id == "link" { return detectedURL(text) != nil }
        return true
    }
}

// MARK: - Cronologia dei testi selezionati

struct HistoryItem: Codable {
    let text: String
    let date: Date
}

enum History {
    static let key = "history"
    static let maxItems = 100

    static var items: [HistoryItem] {
        get {
            guard let d = UserDefaults.standard.data(forKey: key),
                  let a = try? JSONDecoder().decode([HistoryItem].self, from: d) else { return [] }
            return a
        }
        set {
            if let d = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(d, forKey: key) }
        }
    }

    static func add(_ text: String) {
        guard Prefs.saveHistory else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 5000 else { return }
        var a = items.filter { $0.text != t }
        a.insert(HistoryItem(text: t, date: Date()), at: 0)
        items = Array(a.prefix(maxItems))
    }

    static func remove(_ item: HistoryItem) { items = items.filter { $0.text != item.text } }
    static func clear() { items = [] }
}

func copyToClipboard(_ t: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(t, forType: .string)
}

final class HistoryWindow: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    static let shared = HistoryWindow()
    private var window: NSWindow?
    private let table = NSTableView()
    private let search = NSSearchField()
    private var shown: [HistoryItem] = []
    private let fmt: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .short; return f
    }()

    func show() {
        if window == nil { build() }
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func reload() {
        let q = search.stringValue.lowercased()
        shown = History.items.filter { q.isEmpty || $0.text.lowercased().contains(q) }
        table.reloadData()
    }

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 420),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = "Cronologia DexClip"
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 440, height: 280)
        let content = w.contentView!

        search.frame = NSRect(x: 12, y: 384, width: 556, height: 24)
        search.placeholderString = "Cerca nei testi salvati"
        search.autoresizingMask = [.width, .minYMargin]
        search.delegate = self
        content.addSubview(search)

        let scroll = NSScrollView(frame: NSRect(x: 12, y: 52, width: 556, height: 322))
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let c1 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("text"))
        c1.title = "Testo"; c1.width = 400; c1.resizingMask = .autoresizingMask
        let c2 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("date"))
        c2.title = "Data"; c2.width = 130; c2.resizingMask = .userResizingMask
        table.addTableColumn(c1)
        table.addTableColumn(c2)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(copySelected)
        table.usesAlternatingRowBackgroundColors = true
        scroll.documentView = table
        content.addSubview(scroll)

        let titles = [("Copia", #selector(copySelected)), ("Elimina", #selector(deleteSelected)), ("Cancella tutto", #selector(clearAll))]
        var x: CGFloat = 12
        for (t, sel) in titles {
            let b = NSButton(title: t, target: self, action: sel)
            b.frame = NSRect(x: x, y: 14, width: t == "Cancella tutto" ? 120 : 90, height: 28)
            b.autoresizingMask = [.maxXMargin, .maxYMargin]
            content.addSubview(b)
            x += b.frame.width + 8
        }
        w.center()
        window = w
    }

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < shown.count else { return nil }
        let item = shown[row]
        let isText = tableColumn?.identifier.rawValue == "text"
        let raw = isText ? item.text.replacingOccurrences(of: "\n", with: " ⏎ ") : fmt.string(from: item.date)
        let l = NSTextField(labelWithString: raw)
        l.lineBreakMode = .byTruncatingTail
        return l
    }

    func controlTextDidChange(_ obj: Notification) { reload() }

    @objc private func copySelected() {
        let r = table.selectedRow
        guard r >= 0, r < shown.count else { return }
        copyToClipboard(shown[r].text)
    }

    @objc private func deleteSelected() {
        let r = table.selectedRow
        guard r >= 0, r < shown.count else { return }
        History.remove(shown[r])
        reload()
    }

    @objc private func clearAll() {
        let a = NSAlert()
        a.messageText = "Cancellare tutta la cronologia?"
        a.informativeText = "I testi salvati verranno eliminati."
        a.addButton(withTitle: "Cancella")
        a.addButton(withTitle: "Annulla")
        if a.runModal() == .alertFirstButtonReturn { History.clear(); reload() }
    }
}

// MARK: - Finestra impostazioni

final class SettingsWindow: NSObject {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show() {
        if window == nil { build() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)

        let head = NSTextField(labelWithString: "Azioni nella barra")
        head.font = .boldSystemFont(ofSize: 13)
        stack.addArrangedSubview(head)

        for a in allActions {
            let b = NSButton(checkboxWithTitle: a.title, target: self, action: #selector(toggled(_:)))
            b.identifier = NSUserInterfaceItemIdentifier(a.id)
            b.state = Prefs.isOn(a) ? .on : .off
            stack.addArrangedSubview(b)
        }

        let lang = NSTextField(labelWithString: "Lingua (Traduci e Wikipedia)")
        lang.font = .boldSystemFont(ofSize: 13)
        stack.addArrangedSubview(lang)
        stack.setCustomSpacing(18, after: stack.arrangedSubviews[stack.arrangedSubviews.count - 2])

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: Prefs.languages.map { $0.name })
        if let i = Prefs.languages.firstIndex(where: { $0.code == Prefs.language }) { popup.selectItem(at: i) }
        popup.target = self
        popup.action = #selector(langChanged(_:))
        stack.addArrangedSubview(popup)

        let hs = NSButton(checkboxWithTitle: "Memorizza i testi selezionati (cronologia)", target: self, action: #selector(historyToggled(_:)))
        hs.state = Prefs.saveHistory ? .on : .off
        stack.addArrangedSubview(hs)

        let fb = NSButton(checkboxWithTitle: "Se l'app non espone il testo, usa Cmd+C", target: self, action: #selector(fallbackToggled(_:)))
        fb.state = Prefs.fallback ? .on : .off
        stack.addArrangedSubview(fb)
        stack.setCustomSpacing(18, after: popup)

        if #available(macOS 13.0, *) {
            let lg = NSButton(checkboxWithTitle: "Avvia DexClip all'accesso", target: self, action: #selector(loginToggled(_:)))
            lg.state = SMAppService.mainApp.status == .enabled ? .on : .off
            stack.addArrangedSubview(lg)
        }

        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Impostazioni DexClip"
        w.contentView = stack
        w.setContentSize(stack.fittingSize)
        w.center()
        w.isReleasedWhenClosed = false
        window = w
    }

    @objc private func toggled(_ s: NSButton) {
        if let id = s.identifier?.rawValue { Prefs.set(id, s.state == .on) }
    }

    @objc private func loginToggled(_ s: NSButton) {
        if #available(macOS 13.0, *) {
            do {
                if s.state == .on { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {
                NSSound.beep()
                s.state = (s.state == .on) ? .off : .on
            }
        }
    }

    @objc private func historyToggled(_ s: NSButton) {
        Prefs.saveHistory = (s.state == .on)
    }

    @objc private func fallbackToggled(_ s: NSButton) {
        Prefs.fallback = (s.state == .on)
    }

    @objc private func langChanged(_ s: NSPopUpButton) {
        Prefs.language = Prefs.languages[s.indexOfSelectedItem].code
    }
}

// MARK: - Barra flottante (stile scuro, pulsanti con hover)

final class HoverButton: NSButton {
    var handler: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor(white: 1, alpha: 0.16).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func mouseDown(with event: NSEvent) {
        layer?.backgroundColor = NSColor(white: 1, alpha: 0.28).cgColor
        super.mouseDown(with: event)
    }

    @objc func fire() { handler?() }
}

final class BarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class BarController {
    private var panel: BarPanel?
    private let textIDs: Set<String> = ["copy", "cut", "paste"]   // mostrati con testo, come PopClip

    private func makeButton(_ a: ClipAction, text: String) -> HoverButton {
        let b = HoverButton()
        b.isBordered = false
        b.wantsLayer = true
        b.layer?.cornerRadius = 6
        b.toolTip = a.title
        b.target = b
        b.action = #selector(HoverButton.fire)
        b.focusRingType = .none

        let icon = NSImage(systemSymbolName: a.symbol, accessibilityDescription: a.title)
        var width: CGFloat = 32
        if textIDs.contains(a.id) || icon == nil {
            let attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: NSColor.white,
                .font: NSFont.systemFont(ofSize: 13, weight: .medium)
            ]
            let str = NSAttributedString(string: a.title, attributes: attrs)
            b.attributedTitle = str
            b.imagePosition = .noImage
            width = ceil(str.size().width) + 18
        } else {
            let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            b.image = icon?.withSymbolConfiguration(cfg)
            b.imagePosition = .imageOnly
            b.contentTintColor = .white
        }
        b.widthAnchor.constraint(equalToConstant: width).isActive = true
        b.heightAnchor.constraint(equalToConstant: 30).isActive = true
        b.handler = { [weak self] in
            self?.hide()
            // pausa breve per restituire il focus all'app di origine
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { a.run(text) }
        }
        return b
    }

    private func makeSeparator() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(white: 1, alpha: 0.18).cgColor
        v.widthAnchor.constraint(equalToConstant: 1).isActive = true
        v.heightAnchor.constraint(equalToConstant: 16).isActive = true
        return v
    }

    func show(text: String, at point: NSPoint) {
        hide()
        History.add(text)
        let actions = buildActions(for: text)
        if actions.isEmpty { return }

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 5, bottom: 4, right: 5)

        // gruppo testo (Copia/Taglia/Incolla), separatore, poi icone
        let textActions = actions.filter { textIDs.contains($0.id) }
        let iconActions = actions.filter { !textIDs.contains($0.id) }
        for a in textActions { stack.addArrangedSubview(makeButton(a, text: text)) }
        if !textActions.isEmpty && !iconActions.isEmpty { stack.addArrangedSubview(makeSeparator()) }
        for a in iconActions { stack.addArrangedSubview(makeButton(a, text: text)) }

        let size = stack.fittingSize
        let bg = NSView(frame: NSRect(origin: .zero, size: size))
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor(calibratedWhite: 0.13, alpha: 0.97).cgColor
        bg.layer?.cornerRadius = 10
        bg.layer?.masksToBounds = true
        bg.layer?.borderWidth = 0.5
        bg.layer?.borderColor = NSColor(white: 1, alpha: 0.18).cgColor
        stack.frame = bg.bounds
        bg.addSubview(stack)

        let p = BarPanel(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = bg

        var origin = NSPoint(x: point.x - size.width / 2, y: point.y + 18)
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) ?? NSScreen.main {
            let f = screen.visibleFrame
            origin.x = min(max(origin.x, f.minX + 4), f.maxX - size.width - 4)
            origin.y = min(max(origin.y, f.minY + 4), f.maxY - size.height - 4)
        }
        p.setFrameOrigin(origin)
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            p.animator().alphaValue = 1
        }
        panel = p
    }

    /// Nasconde la barra se il mouse si allontana (come PopClip)
    func mouseMoved(to point: NSPoint) {
        guard let f = panel?.frame else { return }
        if !f.insetBy(dx: -90, dy: -70).contains(point) { hide() }
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

// MARK: - Lettura selezione (Accessibilità)

func axString(_ el: AXUIElement, _ attr: String) -> String? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
    return v as? String
}

func selectedText() -> String? {
    var candidates: [AXUIElement] = []
    // 1) elemento con focus dell'app in primo piano
    if let app = NSWorkspace.shared.frontmostApplication {
        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        var focused: CFTypeRef?
        if AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focused) == .success, let f = focused {
            candidates.append(f as! AXUIElement)
        }
    }
    // 2) elemento di sistema
    let sys = AXUIElementCreateSystemWide()
    var focused2: CFTypeRef?
    if AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &focused2) == .success, let f = focused2 {
        candidates.append(f as! AXUIElement)
    }
    for el in candidates {
        if let s = axString(el, kAXSelectedTextAttribute as String),
           !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return s }
    }
    return nil
}

func enableManualAccessibility() {
    guard let app = NSWorkspace.shared.frontmostApplication else { return }
    let el = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)
}

/// Fallback per app che non espongono la selezione: simula Cmd+C e ripristina gli appunti.
func selectedTextViaCopy(completion: @escaping (String?) -> Void) {
    let pb = NSPasteboard.general
    let saved: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).map { item in
        item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
    }
    let before = pb.changeCount
    sendKey(8) // Cmd+C
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
        var result: String?
        if pb.changeCount != before, let t = pb.string(forType: .string),
           !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result = t
        }
        if pb.changeCount != before {
            pb.clearContents()
            for entry in saved {
                let item = NSPasteboardItem()
                for (t, d) in entry { item.setData(d, forType: t) }
                pb.writeObjects([item])
            }
        }
        completion(result)
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusLine: NSMenuItem?
    let historyMenu = NSMenu(title: "Cronologia")
    let bar = BarController()
    var statusItem: NSStatusItem?
    var monitors: [Any] = []
    var downPoint = NSPoint.zero
    var seq = 0

    func applicationDidFinishLaunching(_ n: Notification) {
        // La richiesta di permesso compare una sola volta, non a ogni avvio
        if !AXIsProcessTrusted() && !UserDefaults.standard.bool(forKey: "askedAX") {
            UserDefaults.standard.set(true, forKey: "askedAX")
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem?.button?.image = NSImage(systemSymbolName: "text.cursor", accessibilityDescription: "DexClip")
        let menu = NSMenu()
        statusLine = menu.addItem(withTitle: "DexClip", action: nil, keyEquivalent: "")
        menu.delegate = self
        menu.addItem(.separator())
        let histItem = menu.addItem(withTitle: "Cronologia", action: nil, keyEquivalent: "")
        historyMenu.delegate = self
        histItem.submenu = historyMenu
        menu.addItem(withTitle: "Impostazioni…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(withTitle: "Riattiva rilevamento testo", action: #selector(reloadMonitors), keyEquivalent: "")
        menu.addItem(withTitle: "Apri permessi Accessibilità", action: #selector(openAX), keyEquivalent: "")
        menu.addItem(withTitle: "Esci", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.items.forEach { if $0.action == #selector(openAX) || $0.action == #selector(openSettings) || $0.action == #selector(reloadMonitors) { $0.target = self } }
        statusItem?.menu = menu

        installMonitors()
        startWatchdog()
    }

    var trustedAtInstall = false
    var watchdog: Timer?

    /// (Re)installa i rilevatori di mouse. Va rifatto se all'avvio il permesso non era ancora pronto.
    func installMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        trustedAtInstall = AXIsProcessTrusted()

        // Memorizza dove inizia il click
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            self?.downPoint = NSEvent.mouseLocation
            self?.seq += 1
            self?.bar.hide()
            enableManualAccessibility()
        }) { monitors.append(m) }

        // Selezione completata: dopo il rilascio del mouse
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] ev in
            guard let self = self else { return }
            let p = NSEvent.mouseLocation
            let mySeq = self.seq
            let dragged = hypot(p.x - self.downPoint.x, p.y - self.downPoint.y) > 5 || ev.clickCount >= 2
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                guard self.seq == mySeq else { return }
                let bid = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
                let useCopy = dragged && Prefs.fallback && bid != "com.apple.finder"
                let show: (String?) -> Void = { t in
                    guard self.seq == mySeq else { return }
                    if let t = t { self.bar.show(text: t, at: p) } else { self.bar.hide() }
                }
                if useCopy && browserIDs.contains(bid) {
                    // Browser (Safari, Chrome...): Cmd+C è il metodo più uniforme su tutti i siti
                    selectedTextViaCopy { t in show(t ?? selectedText()) }
                } else if let t = selectedText() {
                    show(t)
                } else if useCopy {
                    selectedTextViaCopy { t in show(t) }
                } else {
                    self.bar.hide()
                }
            }
        }) { monitors.append(m) }

        if let m = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in
            self?.bar.mouseMoved(to: NSEvent.mouseLocation)
        }) { monitors.append(m) }

        // Nasconde la barra su nuovo click, tasto o scroll
        let hideMask: NSEvent.EventTypeMask = [.rightMouseDown, .keyDown, .scrollWheel]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: hideMask, handler: { [weak self] _ in
            self?.bar.hide()
        }) { monitors.append(m) }
    }

    /// All'avvio al login macOS può non aver ancora attivato i permessi: controlla e reinstalla da solo.
    func startWatchdog() {
        watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if AXIsProcessTrusted() != self.trustedAtInstall { self.installMonitors() }
        }
        for delay in [8.0, 30.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.installMonitors() }
        }
        let nc = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [NSWorkspace.didWakeNotification,
                                          NSWorkspace.sessionDidBecomeActiveNotification,
                                          NSWorkspace.screensDidWakeNotification]
        for name in names {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.installMonitors() }
            }
        }
    }

    @objc func reloadMonitors() { installMonitors() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === historyMenu { rebuildHistoryMenu(); return }
        statusLine?.title = AXIsProcessTrusted() ? "Permesso Accessibilità: OK ✓" : "Permesso Accessibilità: MANCANTE ✗"
    }

    func rebuildHistoryMenu() {
        historyMenu.removeAllItems()
        let items = History.items
        if items.isEmpty {
            historyMenu.addItem(withTitle: "Nessun testo salvato", action: nil, keyEquivalent: "")
        }
        for it in items.prefix(10) {
            var t = it.text.replacingOccurrences(of: "\n", with: " ")
            if t.count > 45 { t = String(t.prefix(45)) + "…" }
            let mi = NSMenuItem(title: t, action: #selector(copyHistoryItem(_:)), keyEquivalent: "")
            mi.representedObject = it.text
            mi.target = self
            historyMenu.addItem(mi)
        }
        historyMenu.addItem(.separator())
        let all = NSMenuItem(title: "Mostra tutta la cronologia…", action: #selector(openHistory), keyEquivalent: "")
        all.target = self
        historyMenu.addItem(all)
        let clr = NSMenuItem(title: "Cancella cronologia", action: #selector(clearHistory), keyEquivalent: "")
        clr.target = self
        historyMenu.addItem(clr)
    }

    @objc func copyHistoryItem(_ sender: NSMenuItem) {
        if let t = sender.representedObject as? String { copyToClipboard(t) }
    }

    @objc func openHistory() { HistoryWindow.shared.show() }

    @objc func clearHistory() { History.clear() }

    @objc func openSettings() { SettingsWindow.shared.show() }

    @objc func openAX() {
        openURL("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
