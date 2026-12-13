import Foundation

/// Public handle on the AppKit resource bundle so tools can load its nibs and storyboards.
public enum DesignSystemAppKitResources {
    public static var bundle: Bundle { .module }
}
