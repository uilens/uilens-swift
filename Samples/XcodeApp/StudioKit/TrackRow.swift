import SwiftUI

/// One track of a list: title, artist, length and a favourite button.
public struct TrackRow: View {
    let title: String
    let artist: String
    let seconds: Int
    @Binding var isFavorite: Bool

    public init(title: String, artist: String, seconds: Int, isFavorite: Binding<Bool>) {
        (self.title, self.artist, self.seconds) = (title, artist, max(seconds, 0))
        _isFavorite = isFavorite
    }

    public var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(artist).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Duration.seconds(seconds), format: .time(pattern: .minuteSecond)).monospacedDigit()
            Button(isFavorite ? "Remove from favourites" : "Add to favourites", systemImage: isFavorite ? "heart.fill" : "heart") {
                isFavorite.toggle()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        .padding(8)
    }
}
