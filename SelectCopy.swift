import Cocoa
import Carbon
import ServiceManagement

func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value
}
func fallbackAllowed(_ id:String, _ flags:NSEvent.ModifierFlags, _ excluded:Set<String> = [])->Bool {
    !excluded.contains(id) &&
    flags.intersection([.option,.control,.command,.shift]).isEmpty
}
func offersCopy(_ pid:pid_t)->Bool {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app,0.15)
    guard let bar = attribute(app,kAXMenuBarAttribute), CFGetTypeID(bar)==AXUIElementGetTypeID() else{return false}
    func children(_ e:AXUIElement)->[AXUIElement] {attribute(e,kAXChildrenAttribute) as? [AXUIElement] ?? []}
    let menus = children(bar as! AXUIElement)
    let edit = menus.filter{attribute($0,kAXTitleAttribute) as? String == "Edit"}
    for top in (edit.isEmpty ? menus : edit) {
        guard let menu = children(top).first else{continue}
        for item in children(menu) {
            guard (attribute(item,kAXMenuItemCmdCharAttribute) as? String)?.lowercased() == "c",
                  (attribute(item,kAXMenuItemCmdModifiersAttribute) as? NSNumber)?.intValue == 0 else{continue}
            return attribute(item,kAXEnabledAttribute) as? Bool == true
        }
    }
    return false
}
func copyKeys(_ letter:Int = kVK_ANSI_C)->[CGEvent]? {
    guard let source = CGEventSource(stateID:.combinedSessionState) else{return nil}
    var keys:[CGEvent] = []
    for (code,down,command) in [(kVK_Command,true,true),(letter,true,true),(letter,false,true),(kVK_Command,false,false)] {
        guard let key = CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(code),keyDown:down) else{return nil}
        if code == kVK_Command {key.type = .flagsChanged}
        key.flags = command ? .maskCommand : []
        keys.append(key)
    }
    return keys
}
enum Selection {case text(String), missing, secure}
func selection(_ pid: pid_t) -> Selection {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.15)
    guard let value = attribute(app, kAXFocusedUIElementAttribute),
          CFGetTypeID(value) == AXUIElementGetTypeID() else { return .missing }
    let element = value as! AXUIElement
    guard attribute(element,kAXSubroleAttribute) as? String != "AXSecureTextField" else {return .secure}
    guard
          let text = attribute(element,kAXSelectedTextAttribute) as? String,
          !text.isEmpty else { return .missing }
    return .text(text)
}
struct History {
    var items = [String]()
    mutating func add(_ text: String) {
        items.removeAll { $0 == text }
        items.insert(text, at: 0)
        items = Array(items.prefix(10))
    }
}
func moved(_ a: CGPoint, _ b: CGPoint) -> Bool {
    hypot(a.x-b.x,a.y-b.y) >= 3
}
class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var dismissal: Timer?
    private lazy var badge: NSPanel = {
        let rect = NSRect(x: 0, y: 0, width: 102, height: 34)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSView(frame: rect)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.93).cgColor
        view.layer?.cornerRadius = 17
        let label = NSTextField(labelWithString: "✓  Copied")
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = .white
        label.sizeToFit()
        label.setFrameOrigin(NSPoint(x: round(rect.midX-label.frame.midX), y: round(rect.midY-label.frame.midY)))
        view.addSubview(label)
        panel.contentView = view
        return panel
    }()
    func showBadge() {
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(p) }) ?? NSScreen.main else { return }
        let bounds = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let y = p.y - 54 < bounds.minY ? p.y + 18 : p.y - 54
        badge.setFrameOrigin(NSPoint(x: max(bounds.minX, min(p.x + 12, bounds.maxX - badge.frame.width)),
                                     y: min(y, bounds.maxY - badge.frame.height)))
        badge.orderFrontRegardless()
        dismissal?.invalidate()
        dismissal = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: false) { [weak self] _ in
            self?.badge.orderOut(nil)
            self?.refresh()
        }
    }
    let bar = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let menu = NSMenu()
    let prefs = UserDefaults.standard
    var exclusions = Set(UserDefaults.standard.stringArray(forKey:"excluded") ?? [])
    var history = History()
    var enabled: Bool { !prefs.bool(forKey:"paused") }
    var trusted = false
    var monitor: Any?
    var middleTap: CFMachPort?
    var press: (CGEvent,NSRunningApplication)?
    var middleEnabled:Bool {prefs.bool(forKey:"middlePaste")}
    func installMiddle() {
        guard middleEnabled, trusted, middleTap == nil else{return}
        let mask = [CGEventType.otherMouseDown,.otherMouseDragged,.otherMouseUp].reduce(CGEventMask(0)){$0 | (1 << $1.rawValue)}
        guard let tap = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,eventsOfInterest:mask,callback:{ proxy,type,event,ptr in
            guard let ptr else{return Unmanaged.passUnretained(event)}
            return Unmanaged<Controller>.fromOpaque(ptr).takeUnretainedValue().middle(proxy,type,event)
        },userInfo:Unmanaged.passUnretained(self).toOpaque()) else{return}
        middleTap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(),CFMachPortCreateRunLoopSource(nil,tap,0),.commonModes)
        CGEvent.tapEnable(tap:tap,enable:true)
    }
    func middle(_ proxy:CGEventTapProxy,_ type:CGEventType,_ event:CGEvent)->Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            press = nil
            if let tap = middleTap {CGEvent.tapEnable(tap:tap,enable:true)}
            return pass
        }
        guard event.getIntegerValueField(.mouseEventButtonNumber)==2 else{return pass}
        let plain = event.flags.intersection([.maskAlternate,.maskCommand,.maskControl,.maskShift]).isEmpty
        if type == .otherMouseDown {
            guard middleEnabled, enabled, plain, !tracking, !IsSecureEventInputEnabled(),
                  let app = NSWorkspace.shared.frontmostApplication, app != .current,
                  let id = app.bundleIdentifier,!exclusions.contains(id),let saved = event.copy() else{return pass}
            press = (saved,app)
            return nil
        }
        guard let (down,app) = press else{return pass}
        if type == .otherMouseDragged && !moved(down.location,event.location) {return nil}
        press = nil
        guard type == .otherMouseUp,plain,!moved(down.location,event.location),app.isActive,
              middleEnabled,enabled,!tracking,!IsSecureEventInputEnabled() else {
            down.tapPostEvent(proxy)
            return pass
        }
        DispatchQueue.main.async { [weak self] in
            guard let self,self.middleEnabled,self.enabled,!self.tracking,app.isActive,
                  let id = app.bundleIdentifier,!self.exclusions.contains(id),
                  fallbackAllowed(id,NSEvent.modifierFlags),!IsSecureEventInputEnabled(),
                  CGPreflightPostEventAccess(),let keys = copyKeys(kVK_ANSI_V) else{return}
            if case .secure = selection(app.processIdentifier) {return}
            guard app.isActive,!IsSecureEventInputEnabled() else{return}
            for key in keys {key.post(tap:.cghidEventTap)}
        }
        return nil
    }
    @objc func toggleMiddle(){
        prefs.set(!middleEnabled,forKey:"middlePaste")
        if !middleEnabled,let tap = middleTap {CFMachPortInvalidate(tap);middleTap=nil;press=nil}
        installMiddle()
    }
    var start = CGPoint.zero
    var pending: DispatchWorkItem?
    var target: NSRunningApplication?
    var tracking = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        bar.menu = menu
        menu.delegate = self
        refresh()
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            self?.handle(event)
        }
        if !trusted { permission() }
    }
    func refresh() {
        trusted = AXIsProcessTrusted()
        installMiddle()
        let symbol = !trusted ? "exclamationmark.triangle" : enabled ? "doc.on.doc" : "pause.circle"
        bar.button?.image = NSImage(systemSymbolName:symbol, accessibilityDescription:"SelectCopy")
        bar.button?.toolTip = "SelectCopy — " + (!trusted ? "Accessibility required" : enabled ? "Hold Option to skip" : "Paused")
    }
    func handle(_ event: NSEvent) {
        pending?.cancel()
        pending = nil
        let previous = target
        target = nil
        guard enabled, !tracking, !event.modifierFlags.contains(.option) else { return }
        let point = event.locationInWindow
        if event.type == .leftMouseDown {
            start = point
            target = NSWorkspace.shared.frontmostApplication
            return
        }
        guard moved(start,point), let app = previous, let id = app.bundleIdentifier,
              !exclusions.contains(id), app != .current else { return }
        refresh()
        guard trusted else { return }
        let count = NSPasteboard.general.changeCount
        let job = DispatchWorkItem { [weak self] in
            guard let self, self.enabled, !self.tracking, app.isActive,
                  !self.exclusions.contains(id), NSEvent.pressedMouseButtons == 0,
                  !NSEvent.modifierFlags.contains(.option),

                  NSPasteboard.general.changeCount == count else { return }
            let result = selection(app.processIdentifier)
            guard app.isActive, NSPasteboard.general.changeCount == count, !NSEvent.modifierFlags.contains(.option), NSEvent.pressedMouseButtons == 0 else{return}
            switch result {
            case .secure: return
            case .text(let text): self.copy(text)
            case .missing:
                guard fallbackAllowed(id,NSEvent.modifierFlags,self.exclusions), !IsSecureEventInputEnabled(),
                      CGPreflightPostEventAccess(), let keys = copyKeys(),
                      NSWorkspace.shared.frontmostApplication == app else{return}
                // Only use Copy when the foreground app offers an enabled Copy command.
                guard offersCopy(app.processIdentifier), app.isActive, !IsSecureEventInputEnabled(),
                      fallbackAllowed(id,NSEvent.modifierFlags,self.exclusions),
                      NSPasteboard.general.changeCount == count, NSEvent.pressedMouseButtons == 0 else{return}
                for key in keys {key.post(tap:.cghidEventTap)}
                self.observeCopy(app,count,8)
            }
        }
        pending = job
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35,execute:job)
    }
    func observeCopy(_ app:NSRunningApplication,_ count:Int,_ attempts:Int) {
        DispatchQueue.main.asyncAfter(deadline:.now()+0.06){ [weak self] in
            guard let self,self.enabled,app.isActive,!self.tracking else{return}
            let board = NSPasteboard.general
            if board.changeCount == count {
                if attempts>1 {self.observeCopy(app,count,attempts-1)}
                return
            }
            guard !IsSecureEventInputEnabled(), let text = board.string(forType:.string),!text.isEmpty else{return}
            self.confirm(text)
        }
    }
    func copy(_ text:String) {
        let board = NSPasteboard.general
        board.clearContents()
        if board.setString(text,forType:.string) {confirm(text)}
    }
    func confirm(_ text:String) {
            history.add(text)
            showBadge()
            bar.button?.image = NSImage(systemSymbolName:"checkmark",accessibilityDescription:"Copied")
    }
    @discardableResult func item(_ title:String,_ action:Selector? = nil) -> NSMenuItem {
        let entry = menu.addItem(withTitle:title,action:action,keyEquivalent:"")
        entry.target = self
        return entry
    }
    func menuDidClose(_ menu:NSMenu) { tracking = false }
    func menuWillOpen(_ menu:NSMenu) {
        refresh()
        tracking = true
        pending?.cancel()
        target = nil
        menu.removeAllItems()
        item("SelectCopy").isEnabled = false
        if !trusted { item("Open Device Control Settings…",#selector(settings)) }
        item(enabled ? "Pause Auto-Copy" : "Resume Auto-Copy",#selector(toggle))
        item("Middle-Click Paste",#selector(toggleMiddle)).state = middleEnabled ? .on : .off
        if middleEnabled && middleTap == nil {item("Mouse access unavailable • check permissions")}
        item("Hold ⌥ to bypass copy or paste")
        if let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier {
            let name = app.localizedName ?? id
            item((exclusions.contains(id) ? "Allow " : "Exclude ") + name,#selector(exclude(_:))).representedObject = id
        }
        if !exclusions.isEmpty { item("Allow All Apps",#selector(resetApps)) }
        let status = SMAppService.mainApp.status
        item("Launch at Login",#selector(login)).state = status == .enabled ? .on : .off
        if status == .requiresApproval { item("Approve in Login Items…",#selector(approve)) }
        menu.addItem(.separator())
        item("Recent Auto-Copies")
        if history.items.isEmpty { item("No selections yet") }
        for text in history.items {
            let label = text.prefix(48).split(whereSeparator: { $0.isWhitespace }).joined(separator:" ")
            item(label.isEmpty ? "(Whitespace)" : label,#selector(restore(_:))).representedObject = text
        }
        if !history.items.isEmpty { item("Clear History",#selector(clear)) }
        menu.addItem(.separator())
        item("Quit SelectCopy",#selector(quit))
    }
    @objc func permission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary)
    }
    @objc func settings() {
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func toggle() { prefs.set(enabled,forKey:"paused"); refresh() }
    @objc func exclude(_ sender:NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        exclusions.formSymmetricDifference([id])
        prefs.set(Array(exclusions),forKey:"excluded")
    }
    @objc func resetApps() { exclusions.removeAll(); prefs.removeObject(forKey:"excluded") }
    @objc func login() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error:error).runModal() }
    }
    @objc func approve() { SMAppService.openSystemSettingsLoginItems() }
    @objc func restore(_ sender:NSMenuItem) { if let text = sender.representedObject as? String { copy(text) } }
    @objc func clear() { history = History() }
    @objc func quit() { NSApp.terminate(nil) }
}
if CommandLine.arguments.contains("--test") {
    precondition(fallbackAllowed("com.openai.codex",[]) && fallbackAllowed("com.meta.endo",[]))
    precondition(fallbackAllowed("com.apple.Safari",[]) && !fallbackAllowed("example",[],["example"]) && !fallbackAllowed("com.openai.codex",.option))
    let paste = copyKeys(kVK_ANSI_V)!
    precondition(paste.map{$0.getIntegerValueField(.keyboardEventKeycode)} == [55,9,9,55])
    let k = copyKeys()!
    precondition(k.map{$0.type} == [.flagsChanged,.keyDown,.keyUp,.flagsChanged])
    precondition(k.map{$0.getIntegerValueField(.keyboardEventKeycode)} == [55,8,8,55])
    precondition(k.map{$0.flags.contains(.maskCommand)} == [true,true,true,false])
    var h = History()
    for i in 1...12 { h.add(String(i)) }
    h.add("5")
    precondition(h.items.count == 10 && h.items.first == "5" && Set(h.items).count == 10)
    precondition(!moved(.zero,CGPoint(x:1,y:1)) && moved(.zero,CGPoint(x:4,y:0)))
    print("Tests passed. Accessibility:",AXIsProcessTrusted())
    exit(0)
}
let application = NSApplication.shared
let controller = Controller()
application.delegate = controller
if CommandLine.arguments.contains("--preview-test") {
    controller.showBadge()
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    precondition(application.windows.contains { $0 is NSPanel && $0.isVisible && $0.ignoresMouseEvents && $0.frame.width == 102 })
    RunLoop.main.run(until: Date().addingTimeInterval(1))
    precondition(!application.windows.contains { $0 is NSPanel && $0.isVisible && $0.frame.width == 102 })
    print("Badge appeared and dismissed")
    exit(0)
}
application.run()
