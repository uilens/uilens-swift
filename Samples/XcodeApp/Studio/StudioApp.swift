import StudioKit
import SwiftUI

struct Track: Identifiable {
    let id = UUID()
    let title: String
    let artist: String
    let seconds: Int
    var isFavorite = false
}

@main
struct StudioApp: App {
    @State private var tracks = [
        Track(title: "First Light", artist: "The Meadows", seconds: 214),
        Track(title: "Low Tide", artist: "Harbour Lane", seconds: 187, isFavorite: true),
    ]
    @State private var level = 0.4

    var body: some Scene {
        WindowGroup {
            VStack {
                List($tracks) { $track in
                    TrackRow(title: track.title, artist: track.artist, seconds: track.seconds, isFavorite: $track.isFavorite)
                }
                HStack {
                    Level(level).fixedSize()
                    Slider(value: $level).accessibilityLabel("Volume")
                }
                .padding()
            }
            .frame(minWidth: 420, minHeight: 300)
        }
    }
}
