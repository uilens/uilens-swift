import Foundation

/// The framework's own bundle, where its nibs and storyboards are compiled.
public enum DesignSystemUIKitResources {
    public static var bundle: Bundle { Bundle(for: Marker.self) }
    private final class Marker {}
}
