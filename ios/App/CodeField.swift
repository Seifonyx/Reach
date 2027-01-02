import SwiftUI
import UIKit

/// The field for the pairing code. Letter and dash go in as one step: writing the text again afterwards, as SwiftUI's own field
/// needs it, loses letters that are typed quickly.
struct CodeField: UIViewRepresentable {
    @Binding var code: String
    @Binding var typing: Bool
    var done: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let f = UITextField()
        f.font = .monospacedSystemFont(ofSize: 24, weight: .regular); f.adjustsFontSizeToFitWidth = true; f.minimumFontSize = 14
        f.textColor = .white; f.tintColor = UIColor(Look.accent); f.keyboardAppearance = .dark
        f.attributedPlaceholder = NSAttributedString(string: "XXXX-XXXX-XXXX-XXXX", attributes: [.foregroundColor: UIColor(white: 1, alpha: 0.22)])
        f.autocapitalizationType = .allCharacters; f.autocorrectionType = .no; f.spellCheckingType = .no; f.keyboardType = .asciiCapable
        f.smartDashesType = .no; f.smartInsertDeleteType = .no; f.returnKeyType = .done
        f.accessibilityIdentifier = "code"; f.accessibilityLabel = "Code from the PC"
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        f.delegate = context.coordinator
        return f
    }
    func updateUIView(_ f: UITextField, context: Context) {
        context.coordinator.field = self
        if typing != f.isFirstResponder { DispatchQueue.main.async { if typing { f.becomeFirstResponder() } else { f.resignFirstResponder() } } }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var field: CodeField
        init(_ f: CodeField) { field = f }
        func textField(_ f: UITextField, shouldChangeCharactersIn range: NSRange, replacementString s: String) -> Bool {
            let r = Code.edit(f.text ?? "", from: range.location, count: range.length, to: s)
            f.text = r.text
            if let p = f.position(from: f.beginningOfDocument, offset: r.caret) { f.selectedTextRange = f.textRange(from: p, to: p) }
            field.code = r.text
            return false
        }
        func textFieldDidBeginEditing(_ f: UITextField) { if !field.typing { field.typing = true } }
        func textFieldDidEndEditing(_ f: UITextField) { if field.typing { field.typing = false } }
        func textFieldShouldReturn(_ f: UITextField) -> Bool { field.done(); return false }
    }
}
