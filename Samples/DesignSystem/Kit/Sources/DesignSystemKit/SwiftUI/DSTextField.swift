import SwiftUI

/// A labelled text field with an optional validation message.
public struct DSTextField: View {
    let label: String
    @Binding var text: String
    let placeholder: String
    let error: String?

    public init(_ label: String, text: Binding<String>, placeholder: String = "", error: String? = nil) {
        (self.label, self._text, self.placeholder, self.error) = (label, text, placeholder, error)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(DSTokens.surface))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(error == nil ? Color.clear : DSTokens.danger))
            if let error { Text(error).font(.caption).foregroundStyle(DSTokens.danger) }
        }
        .frame(width: 260)
    }
}
