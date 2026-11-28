import Foundation

/// Single place to rename the application.
/// The bundle display name is also set from these values by `scripts/build_app.sh`.
public enum AppIdentity {
    public static let name = "MacPaint Studio"
    public static let bundleIdentifier = "com.macpaintstudio.app"
    public static let version = "1.0.0"
    /// Native project format.
    public static let projectExtension = "mpaint"
    public static let projectUTI = "com.macpaintstudio.project"
}
