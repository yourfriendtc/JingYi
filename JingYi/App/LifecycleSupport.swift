import Foundation
import UIKit

/// 音频采集抽象：正式实现为 `AudioCaptureService`；测试使用假实现。
protocol AudioChunkSource: AnyObject {
    var chunks: AsyncStream<AudioChunk> { get }
    var events: AsyncStream<AudioCaptureEvent> { get }
    func start() throws
    func stop()
    func suspendForBackground()
    func resumeIfSuspended() throws
}

extension AudioCaptureService: AudioChunkSource {}

@MainActor
protocol MicrophonePermissionProviding: AnyObject {
    func currentStatus() -> MicrophonePermissionStatus
    func request() async -> Bool
}

@MainActor
final class SystemMicrophonePermissionProvider: MicrophonePermissionProviding {
    func currentStatus() -> MicrophonePermissionStatus {
        MicrophonePermission.currentStatus()
    }

    func request() async -> Bool {
        await MicrophonePermission.request()
    }
}

@MainActor
protocol IdleTimerControlling: AnyObject {
    func setIdleTimerDisabled(_ disabled: Bool)
}

@MainActor
final class SystemIdleTimerController: IdleTimerControlling {
    func setIdleTimerDisabled(_ disabled: Bool) {
        UIApplication.shared.isIdleTimerDisabled = disabled
    }
}

@MainActor
enum SystemSettingsURL {
    static var settingsURLString: String {
        UIApplication.openSettingsURLString
    }
}
