import Foundation

/// Whether nobody is using the Mac, so an update may restart Dictate. Five minutes without input; one is enough
/// once the screen is off or locked, because a MacBook on battery sleeps before five minutes are up. Never just
/// after waking: the last input is hours old then, but somebody has probably opened the lid to use the Mac.
public func isAway(idle: TimeInterval, screenOff: Bool, sinceWake: TimeInterval) -> Bool {
    sinceWake >= 60 && idle >= (screenOff ? 60 : 5 * 60)
}
