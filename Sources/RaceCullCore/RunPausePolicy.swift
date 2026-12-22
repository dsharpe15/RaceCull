import Foundation

/// Why a cull stopped. A tap on Pause and an iPadOS background timeout are different.
public enum RunPauseCause: String, Equatable, Sendable {
    case user
    case background
}

/// Auto-resume only after iPadOS paused the run. A manual Pause stays paused until Start.
public enum RunPausePolicy {
    /// A user pause wins if the app later goes to the background.
    public static func causeAfterBackgroundExpiration(current: RunPauseCause?) -> RunPauseCause {
        current == .user ? .user : .background
    }

    public static func shouldAutoResume(
        cause: RunPauseCause?,
        isPaused: Bool,
        isForeground: Bool
    ) -> Bool {
        isForeground && isPaused && cause == .background
    }

    /// Brief app switches keep the background task. The run pauses only when that time runs out.
    public static func shouldPauseWhenBackgroundTimeExpires(isRunning: Bool) -> Bool {
        isRunning
    }
}
