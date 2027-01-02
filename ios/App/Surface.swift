import UIKit
import SwiftUI

/// Takes the fingers and the keyboard. What is typed goes to the PC letter by letter and is kept nowhere.
final class Surface: UIView, UIKeyInput {
    enum Touch { case down, move, up, lost }
    var touched: (Touch, Set<UITouch>, UIEvent?) -> Void = { _, _, _ in }
    var typed: (String) -> Void = { _ in }
    var pressed: (Int, Bool) -> Void = { _, _ in }
    var closed: () -> Void = {}
    private lazy var bar = KeyBar({ [weak self] in self?.pressed($0, $1) }, close: { [weak self] in _ = self?.resignFirstResponder() })

    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { touched(.down, t, e) }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) { touched(.move, t, e) }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { touched(.up, t, e) }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { touched(.lost, t, e) }

    override var canBecomeFirstResponder: Bool { true }
    override var inputAccessoryView: UIView? { bar }
    override func resignFirstResponder() -> Bool { let r = super.resignFirstResponder(); if r { letGo(); closed() }; return r }
    func letGo() { bar.letGo() }

    var hasText: Bool { true }
    func insertText(_ s: String) { typed(s); bar.used() }
    func deleteBackward() { pressed(8, true); pressed(8, false); bar.used() }
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardAppearance: UIKeyboardAppearance = .dark
    var isSecureTextEntry = false

    // A real keyboard connected to the phone: the keys iOS doesn't turn into letters.
    private static let map: [UIKeyboardHIDUsage: Int] = [.keyboardEscape: 27, .keyboardTab: 9, .keyboardLeftArrow: 37, .keyboardUpArrow: 38, .keyboardRightArrow: 39, .keyboardDownArrow: 40,
        .keyboardLeftControl: 17, .keyboardRightControl: 17, .keyboardLeftAlt: 18, .keyboardRightAlt: 18, .keyboardLeftGUI: 17, .keyboardRightGUI: 17, .keyboardDeleteForward: 46, .keyboardHome: 36, .keyboardEnd: 35, .keyboardPageUp: 33, .keyboardPageDown: 34]
    override func pressesBegan(_ p: Set<UIPress>, with e: UIPressesEvent?) {
        let rest = p.filter { x in guard let k = x.key, let v = Self.map[k.keyCode] else { return true }; pressed(v, true); return false }
        if !rest.isEmpty { super.pressesBegan(rest, with: e) }
    }
    override func pressesEnded(_ p: Set<UIPress>, with e: UIPressesEvent?) {
        let rest = p.filter { x in guard let k = x.key, let v = Self.map[k.keyCode] else { return true }; pressed(v, false); return false }
        if !rest.isEmpty { super.pressesEnded(rest, with: e) }
    }
    override func pressesCancelled(_ p: Set<UIPress>, with e: UIPressesEvent?) { pressesEnded(p, with: e) }
}

/// The keys a phone's keyboard doesn't have. Ctrl, Alt, Shift and Win stay down for the next key.
final class KeyBar: UIInputView {
    private let press: (Int, Bool) -> Void, close: () -> Void
    private var held: [Int: UIButton] = [:]
    private static let keys: [(String, String, Int)] = [("Hide keyboard", "keyboard.chevron.compact.down", 0), ("Esc", "", 27), ("Tab", "", 9), ("Ctrl", "", 17), ("Alt", "", 18), ("Win", "", 91), ("Shift", "", 16),
        ("Left", "arrow.left", 37), ("Down", "arrow.down", 40), ("Up", "arrow.up", 38), ("Right", "arrow.right", 39), ("Del", "", 46), ("Home", "", 36), ("End", "", 35), ("Page up", "", 33), ("Page down", "", 34)]
        + (1...12).map { ("F\($0)", "", 111 + $0) }

    init(_ press: @escaping (Int, Bool) -> Void, close: @escaping () -> Void) {
        self.press = press; self.close = close
        super.init(frame: CGRect(x: 0, y: 0, width: 300, height: 52), inputViewStyle: .keyboard)
        allowsSelfSizing = false
        let row = UIStackView(); row.spacing = 6; row.translatesAutoresizingMaskIntoConstraints = false
        for (name, icon, vk) in Self.keys {
            var c = UIButton.Configuration.filled()
            c.baseBackgroundColor = UIColor.white.withAlphaComponent(0.13); c.baseForegroundColor = .white; c.cornerStyle = .medium
            c.contentInsets = .init(top: 0, leading: 13, bottom: 0, trailing: 13)
            if icon.isEmpty { c.attributedTitle = AttributedString(name, attributes: .init([.font: UIFont.systemFont(ofSize: 15, weight: .medium)])) } else { c.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)) }
            let b = UIButton(configuration: c); b.tag = vk; b.accessibilityLabel = name; b.accessibilityIdentifier = "key \(name)"
            b.heightAnchor.constraint(equalToConstant: 40).isActive = true
            b.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            b.addTarget(self, action: #selector(tapped), for: .touchUpInside)
            row.addArrangedSubview(b)
        }
        let s = UIScrollView(); s.showsHorizontalScrollIndicator = false; s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s); s.addSubview(row)
        NSLayoutConstraint.activate([s.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor), s.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor), s.topAnchor.constraint(equalTo: topAnchor), s.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: s.contentLayoutGuide.leadingAnchor, constant: 8), row.trailingAnchor.constraint(equalTo: s.contentLayoutGuide.trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: s.contentLayoutGuide.topAnchor, constant: 6), row.bottomAnchor.constraint(equalTo: s.contentLayoutGuide.bottomAnchor, constant: -6), row.heightAnchor.constraint(equalTo: s.frameLayoutGuide.heightAnchor, constant: -12)])
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped(_ b: UIButton) {
        let vk = b.tag
        if vk == 0 { close(); return }
        guard [16, 17, 18, 91].contains(vk) else { press(vk, true); press(vk, false); used(); return }
        if held[vk] != nil { light(b, false); held[vk] = nil; press(vk, false) } else { light(b, true); held[vk] = b; press(vk, true) }
    }
    private func light(_ b: UIButton, _ on: Bool) {
        b.configuration?.baseBackgroundColor = on ? UIColor(Look.accent) : UIColor.white.withAlphaComponent(0.13)
        b.configuration?.baseForegroundColor = on ? .black : .white
        b.accessibilityTraits = on ? [.button, .selected] : .button
    }
    func used() { letGo() }
    func letGo() { for (vk, b) in held { light(b, false); press(vk, false) }; held = [:] }
}
