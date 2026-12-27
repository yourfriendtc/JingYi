import AVFoundation
import Foundation

enum MicrophonePermissionStatus: Equatable, Sendable {
    case undetermined
    case granted
    case denied
}

/// 麦克风权限包装（iOS 17 `AVAudioApplication`）。
/// 只在设置向导中调用 `request()`；运行态只检查 `currentStatus()`，不得弹权限框。
enum MicrophonePermission {
    static func currentStatus() -> MicrophonePermissionStatus {
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined:
            return .undetermined
        case .granted:
            return .granted
        case .denied:
            return .denied
        @unknown default:
            return .denied
        }
    }

    static func request() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}
