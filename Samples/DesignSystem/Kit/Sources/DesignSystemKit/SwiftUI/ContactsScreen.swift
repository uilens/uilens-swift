import SwiftUI

public struct Contact: Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let email: String
    public init(id: Int, name: String, email: String) { (self.id, self.name, self.email) = (id, name, email) }

    public static let samples: [Contact] = [
        Contact(id: 1, name: "Ada Lovelace", email: "ada@example.com"),
        Contact(id: 2, name: "Grace Hopper", email: "grace@example.com"),
        Contact(id: 3, name: "Alan Turing", email: "alan@example.com"),
        Contact(id: 4, name: "Katherine Johnson", email: "katherine@example.com"),
    ]
}

/// A full screen with loading, empty, error and data states.
public struct ContactsScreen: View {
    public enum Phase: Equatable, Sendable { case loading, empty, failed(String), loaded([Contact]) }

    let title: String
    let phase: Phase
    let onSelect: (Contact) -> Void
    let onRetry: () -> Void

    public init(title: String = "Contacts", phase: Phase, onSelect: @escaping (Contact) -> Void = { _ in }, onRetry: @escaping () -> Void = {}) {
        (self.title, self.phase, self.onSelect, self.onRetry) = (title, phase, onSelect, onRetry)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.largeTitle.bold()).padding(DSTokens.spacing)
            Divider()
            Group {
                switch phase {
                case .loading:
                    ProgressView("Loading contacts…").frame(maxWidth: .infinity, maxHeight: .infinity)
                case .empty:
                    ContentUnavailableView("No contacts", systemImage: "person.2.slash", description: Text("Invite someone to get started."))
                case .failed(let message):
                    VStack(spacing: 12) {
                        ContentUnavailableView("Cannot load contacts", systemImage: "wifi.exclamationmark", description: Text(message))
                        DSButton("Retry", variant: .secondary, action: onRetry)
                    }
                case .loaded(let contacts):
                    List(contacts) { contact in
                        Button { onSelect(contact) } label: {
                            VStack(alignment: .leading) {
                                Text(contact.name).font(DSTokens.titleFont)
                                Text(contact.email).font(DSTokens.bodyFont).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
