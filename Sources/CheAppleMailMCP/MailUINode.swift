import ApplicationServices
import Foundation

/// One element of Mail's interface, read and operated directly through the Accessibility
/// API (Path 2a, `.claude/rules/access-paths.md`). Tests replace it with a synthetic tree.
///
/// A node is the element itself, not a position such as "sheet 1 of window 1", so it keeps
/// meaning the same control when windows are opened, closed or reordered. A read answers nil
/// when the element does not answer (it is gone, or Mail is busy), never a default value.
protocol MailUINode {
    func string(_ attribute: String) -> String?
    func int(_ attribute: String) -> Int?
    func bool(_ attribute: String) -> Bool?
    func point(_ attribute: String) -> CGPoint?
    func node(_ attribute: String) -> Self?
    func nodes(_ attribute: String) -> [Self]?
    /// Whether Mail accepted the request. Callers check the effect by reading back: an
    /// accepted press can be ignored, and one that opens a menu can report a timeout.
    @discardableResult func perform(_ action: String) -> Bool
    @discardableResult func set(_ attribute: String, _ value: Any) -> Bool
    /// Whether both are the same element of Mail's interface.
    func isSame(_ other: Self) -> Bool
}

extension MailUINode {
    var role: String { string(kAXRoleAttribute) ?? "" }
    var identifier: String { string("AXIdentifier") ?? "" }
    var title: String { string(kAXTitleAttribute) ?? "" }
    var text: String? { string(kAXValueAttribute) }
    /// For walking menus and trees where an unread list only means "not found". Where "none"
    /// is a claim the caller acts on (no sheet, the editor closed), read `nodes` and keep nil.
    var children: [Self] { nodes(kAXChildrenAttribute) ?? [] }
    @discardableResult func press() -> Bool { perform(kAXPressAction) }
}

/// The real thing: an `AXUIElement` of the Mail process. Needs Accessibility, not Automation;
/// nothing goes through System Events and Mail is never brought to the front.
struct AXNode: MailUINode {
    static let mailBundleIdentifier = "com.apple.mail"
    /// How long one request may wait for Mail to answer.
    static let messagingTimeout: Float = 1.0

    let element: AXUIElement

    static func application(pid: pid_t) -> AXNode {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        return AXNode(element: app)
    }

    private func value(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    func string(_ attribute: String) -> String? {
        let raw = value(attribute)
        return (raw as? String) ?? (raw as? NSAttributedString)?.string
    }

    func int(_ attribute: String) -> Int? { (value(attribute) as? NSNumber)?.intValue }
    func bool(_ attribute: String) -> Bool? { (value(attribute) as? NSNumber)?.boolValue }

    func point(_ attribute: String) -> CGPoint? {
        guard let raw = value(attribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(raw as! AXValue, .cgPoint, &point) ? point : nil
    }

    func node(_ attribute: String) -> AXNode? {
        guard let raw = value(attribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return AXNode(element: raw as! AXUIElement)
    }

    func nodes(_ attribute: String) -> [AXNode]? {
        (value(attribute) as? [AXUIElement])?.map(AXNode.init(element:))
    }

    func perform(_ action: String) -> Bool {
        AXUIElementPerformAction(element, action as CFString) == .success
    }

    func set(_ attribute: String, _ value: Any) -> Bool {
        AXUIElementSetAttributeValue(element, attribute as CFString, value as CFTypeRef) == .success
    }

    func isSame(_ other: AXNode) -> Bool { CFEqual(element, other.element) }
}
