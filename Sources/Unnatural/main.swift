import AppKit
import Darwin
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var naturalScrolling = true
    private var frameworkHandle: UnsafeMutableRawPointer?
    private var setSwipeScrollDirectionFunction: (@convention(c) (Bool) -> Void)?
    private var onImage: NSImage?
    private var offImage: NSImage?
    private var aboutWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item

        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])

        // Cache immutable template images once; updateUI only swaps pointers.
        onImage = Self.makeSymbolImage(names: ["trackpad", "rectangle.and.hand.point.up.left.filled", "arrow.up.down"], enabled: true)
        offImage = Self.makeSymbolImage(names: ["computermouse", "mouse", "arrow.down.up"], enabled: false)

        naturalScrolling = readNaturalScrollingPreference()
        updateUI()

        // Event-driven refresh: the system posts this when the global
        // preference changes (e.g. via System Settings or another app).
        // No polling timer needed.
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(preferenceDidChange),
            name: NSNotification.Name("SwipeScrollDirectionDidChangeNotification"),
            object: nil
        )
    }

    @objc private func preferenceDidChange() {
        let current = readNaturalScrollingPreference()
        if current != naturalScrolling {
            naturalScrolling = current
            updateUI()
        }
    }

    @objc private func statusItemClicked(_ sender: Any) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            // Refresh before building the menu so status is current even if
            // a change arrived without a notification.
            naturalScrolling = readNaturalScrollingPreference()
            updateUI()
            showMenu()
        } else {
            toggleNaturalScrolling()
        }
    }

    private func readNaturalScrollingPreference() -> Bool {
        guard let unmanaged = CFPreferencesCopyValue(
            "com.apple.swipescrolldirection" as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) else {
            return true
        }
        let value: AnyObject = unmanaged
        if let number = value as? NSNumber { return number.boolValue }
        if let boolValue = value as? Bool { return boolValue }
        return true
    }

    private func loadSetSwipeScrollDirection() -> (@convention(c) (Bool) -> Void)? {
        if let function = setSwipeScrollDirectionFunction { return function }
        let path = "/System/Library/PrivateFrameworks/PreferencePanesSupport.framework/PreferencePanesSupport"
        guard let handle = dlopen(path, RTLD_NOW) else { return nil }
        guard let symbol = dlsym(handle, "setSwipeScrollDirection") else {
            dlclose(handle)
            return nil
        }
        let function = unsafeBitCast(symbol, to: (@convention(c) (Bool) -> Void).self)
        frameworkHandle = handle
        setSwipeScrollDirectionFunction = function
        return function
    }

    private func toggleNaturalScrolling() {
        guard let setSwipeScrollDirection = loadSetSwipeScrollDirection() else {
            showLoadError()
            return
        }
        let newValue = !readNaturalScrollingPreference()
        setSwipeScrollDirection(newValue)
        CFPreferencesSetValue(
            "com.apple.swipescrolldirection" as CFString,
            NSNumber(value: newValue),
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        CFPreferencesSynchronize(
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name("SwipeScrollDirectionDidChangeNotification"),
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        naturalScrolling = newValue
        updateUI()
    }

    private func showLoadError() {
        let alert = NSAlert()
        alert.messageText = "Unnatural Error"
        alert.informativeText = "Failed to load setSwipeScrollDirection from PreferencePanesSupport.framework. The natural scrolling setting was not changed."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - Menu Bar Icon

    private static func makeSymbolImage(names: [String], enabled: Bool) -> NSImage? {
        for name in names {
            if let image = NSImage(systemSymbolName: name, accessibilityDescription: enabled ? "Unnatural: Natural scrolling On" : "Unnatural: Natural scrolling Off") {
                image.isTemplate = true
                image.size = NSSize(width: 18, height: 18)
                return image
            }
        }
        return nil
    }

    private func updateUI() {
        guard let button = statusItem?.button else { return }
        if naturalScrolling {
            button.image = onImage
            button.title = onImage == nil ? "NS ON" : ""
        } else {
            button.image = offImage
            button.title = offImage == nil ? "NS OFF" : ""
        }
        button.toolTip = naturalScrolling ? "Unnatural: Natural scrolling On" : "Unnatural: Natural scrolling Off"
    }

    // MARK: - Menu

    private func showMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let heading = NSMenuItem(title: "Unnatural", action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(heading)

        let statusMenuItem = NSMenuItem(
            title: naturalScrolling ? "Natural Scrolling: On" : "Natural Scrolling: Off",
            action: nil, keyEquivalent: ""
        )
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        menu.addItem(NSMenuItem.separator())

        let launchItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        launchItem.target = self
        launchItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(launchItem)

        let aboutItem = NSMenuItem(title: "About Unnatural", action: #selector(showAbout(_:)), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit Unnatural", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func toggleLaunchAtLogin(_ sender: Any) {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            showLaunchAtLoginError(error)
        }
    }

    private func showLaunchAtLoginError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Launch at Login"
        if SMAppService.mainApp.status == .requiresApproval {
            alert.informativeText = "Launch at Login requires approval in System Settings > General > Login Items. Open System Settings to approve Unnatural, or try again."
        } else {
            alert.informativeText = "Could not change Launch at Login: \(error.localizedDescription)"
        }
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - About

    @objc private func showAbout(_ sender: Any) {
        if let window = aboutWindow, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "About Unnatural"
        window.isReleasedWhenClosed = false
        window.center()
        aboutWindow = window

        let text = NSTextField(labelWithString: "")
        text.isEditable = false
        text.isBordered = false
        text.backgroundColor = .clear
        text.alignment = .center
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 6
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        text.attributedStringValue = NSAttributedString(string: """
            Unnatural
            Version \(version)

            Because natural scrolling isn't always natural.

            Created by Fahad Sami
            """, attributes: attributes)

        let linkButton = NSButton(title: "github.com/fahads/Unnatural", target: self, action: #selector(openRepository(_:)))
        linkButton.isBordered = false
        linkButton.font = NSFont.systemFont(ofSize: 13)
        linkButton.contentTintColor = .linkColor

        let stack = NSStackView(views: [text, linkButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = NSView(frame: window.contentLayoutRect)
        window.contentView?.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: (window.contentView ?? stack).centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: (window.contentView ?? stack).centerYAnchor),
        ])
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openRepository(_ sender: Any) {
        if let url = URL(string: "https://github.com/fahads/Unnatural") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
