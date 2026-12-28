import AVFoundation
import Foundation

protocol AudioInputGainControlling: AnyObject {
    func setInputGain(_ gain: Double)
}

struct AudioCaptureConfiguration: Equatable {
    static let defaultInputGain: Double = PCM16GainProcessor.defaultInputGain
    static let minInputGain: Double = PCM16GainProcessor.minInputGain
    static let maxInputGain: Double = PCM16GainProcessor.maxInputGain

    var sampleRate: Int = 16_000
    var ioBufferDuration: TimeInterval = 0.04
    var tapBufferSize: AVAudioFrameCount = 1024
    var maxBufferedChunks: Int = 50
    var inputGain: Double = PCM16GainProcessor.defaultInputGain
    var sessionCategory: AVAudioSession.Category = .playAndRecord
    var sessionMode: AVAudioSession.Mode = .default
    /// 只输入、不输出：不添加默认扬声器选项，不创建播放/输出路径。
    /// Xcode 26 SDK 将蓝牙输入选项改名为 `.allowBluetoothHFP`；Xcode 16 SDK 只有 `.allowBluetooth`。
    var sessionOptions: AVAudioSession.CategoryOptions {
        #if compiler(>=6.2)
        return [.mixWithOthers, .allowBluetoothHFP]
        #else
        return [.mixWithOthers, .allowBluetooth]
        #endif
    }

    /// clamp 后的有效输入增益（默认 2.0x，范围 1.0–4.0x）。
    var effectiveInputGain: Double {
        Self.clampInputGain(inputGain)
    }

    static func clampInputGain(_ gain: Double) -> Double {
        PCM16GainProcessor.clamp(gain)
    }

    static let `default` = AudioCaptureConfiguration()
}

enum AudioCaptureState: Equatable, Sendable {
    case idle
    case starting
    case running
    case interrupted
    case suspended
    case failed(String)
}

enum AudioCaptureEvent: Equatable, Sendable {
    case state(AudioCaptureState)
    case interrupted
    case resumed
    case routeChanged
    case mediaServicesReset
}

enum AudioCaptureError: Error, Equatable, LocalizedError {
    case permissionDenied
    case invalidInputFormat
    case sessionConfigurationFailed
    case converterUnavailable
    case engineStartFailed

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "麦克风权限未授权，请先在设置中允许使用麦克风"
        case .invalidInputFormat:
            return "麦克风输入格式无效，无法开始收音"
        case .sessionConfigurationFailed:
            return "音频会话配置失败"
        case .converterUnavailable:
            return "音频格式转换初始化失败"
        case .engineStartFailed:
            return "音频引擎启动失败"
        }
    }
}

/// 第一段音频采集：只从麦克风输入，转 16 kHz PCM16 mono，应用输入增益后按 40ms/1280 字节输出。
/// 绝不创建播放器/TTS/输出节点，绝不写音频文件。
final class AudioCaptureService: AudioInputGainControlling {
    let configuration: AudioCaptureConfiguration

    private let streamLock = NSLock()
    private var _chunks: AsyncStream<AudioChunk>
    private var _events: AsyncStream<AudioCaptureEvent>
    private var _chunkContinuation: AsyncStream<AudioChunk>.Continuation
    private var _eventContinuation: AsyncStream<AudioCaptureEvent>.Continuation
    private let processingQueue = DispatchQueue(label: "com.jingyi.audio.capture.processing", qos: .userInitiated)
    private let stateLock = NSLock()
    private let gainLock = NSLock()

    var chunks: AsyncStream<AudioChunk> {
        streamLock.lock()
        defer { streamLock.unlock() }
        return _chunks
    }

    var events: AsyncStream<AudioCaptureEvent> {
        streamLock.lock()
        defer { streamLock.unlock() }
        return _events
    }

    private var _state: AudioCaptureState = .idle
    private var wantsRunning = false
    private var suspendedForBackground = false
    private var generation: UInt64 = 0
    private var observers: [NSObjectProtocol] = []
    private var _inputGain: Double

    private var engine: AVAudioEngine?
    private var inputNodeRef: AVAudioInputNode?
    private var tapInstalled = false

    var state: AudioCaptureState {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _state
    }

    var currentInputGain: Double {
        gainLock.lock()
        defer { gainLock.unlock() }
        return _inputGain
    }

    func setInputGain(_ gain: Double) {
        let clamped = AudioCaptureConfiguration.clampInputGain(gain)
        gainLock.lock()
        _inputGain = clamped
        gainLock.unlock()
    }

    init(configuration: AudioCaptureConfiguration = .default) {
        self.configuration = configuration
        self._inputGain = configuration.effectiveInputGain
        let (chunkStream, chunkCont) = AsyncStream<AudioChunk>.makeStream(
            bufferingPolicy: .bufferingNewest(max(1, configuration.maxBufferedChunks))
        )
        let (eventStream, eventCont) = AsyncStream<AudioCaptureEvent>.makeStream(
            bufferingPolicy: .bufferingNewest(64)
        )
        self._chunks = chunkStream
        self._chunkContinuation = chunkCont
        self._events = eventStream
        self._eventContinuation = eventCont
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        if tapInstalled, let input = inputNodeRef {
            input.removeTap(onBus: 0)
        }
        engine?.stop()
        currentChunkContinuation().finish()
        currentEventContinuation().finish()
    }

    // MARK: - Public control

    /// 运行态开始收音。权限未授权时抛错且不弹权限框（权限只在设置向导请求）。
    func start() throws {
        guard MicrophonePermission.currentStatus() == .granted else {
            throw AudioCaptureError.permissionDenied
        }
        if state == .idle {
            refreshStreamsForNewStart()
        }
        try startCaptureInternal()
    }

    /// 停止采集并释放音频资源；不结束 streams（可再次 start）。
    func stop() {
        stateLock.lock()
        wantsRunning = false
        suspendedForBackground = false
        stateLock.unlock()
        teardownEngine()
        deactivateSession()
        publish(.idle)
    }

    /// 切后台：停止采集、释放音频会话；不自动恢复，等待回前台后调用 `resumeIfSuspended()`。
    func suspendForBackground() {
        stateLock.lock()
        suspendedForBackground = true
        stateLock.unlock()
        teardownEngine()
        deactivateSession()
        publish(.suspended)
    }

    /// 回前台：如果之前是因后台挂起/中断停止且仍希望运行，则重新配置并开始采集。
    func resumeIfSuspended() throws {
        stateLock.lock()
        let shouldResume = wantsRunning && suspendedForBackground && _state == .suspended
        stateLock.unlock()
        guard shouldResume else { return }
        try startCaptureInternal()
    }

    // MARK: - Start / restart internals

    /// 彻底停止后再次 start 时换新 AsyncStream，避免已取消任务的旧迭代器终止流。
    private func refreshStreamsForNewStart() {
        let (chunkStream, chunkCont) = AsyncStream<AudioChunk>.makeStream(
            bufferingPolicy: .bufferingNewest(max(1, configuration.maxBufferedChunks))
        )
        let (eventStream, eventCont) = AsyncStream<AudioCaptureEvent>.makeStream(
            bufferingPolicy: .bufferingNewest(64)
        )
        streamLock.lock()
        let oldChunk = _chunkContinuation
        let oldEvent = _eventContinuation
        _chunks = chunkStream
        _chunkContinuation = chunkCont
        _events = eventStream
        _eventContinuation = eventCont
        streamLock.unlock()
        oldChunk.finish()
        oldEvent.finish()
    }

    private func currentChunkContinuation() -> AsyncStream<AudioChunk>.Continuation {
        streamLock.lock()
        defer { streamLock.unlock() }
        return _chunkContinuation
    }

    private func currentEventContinuation() -> AsyncStream<AudioCaptureEvent>.Continuation {
        streamLock.lock()
        defer { streamLock.unlock() }
        return _eventContinuation
    }

    private func startCaptureInternal() throws {
        stateLock.lock()
        if _state == .running {
            stateLock.unlock()
            return
        }
        wantsRunning = true
        suspendedForBackground = false
        stateLock.unlock()
        publish(.starting)

        do {
            try configureSession()
            try startEngine()
            installObserversIfNeeded()
            publish(.running)
        } catch {
            teardownEngine()
            deactivateSession()
            let message = (error as? LocalizedError)?.errorDescription ?? "麦克风启动失败"
            publish(.failed(message))
            throw error
        }
    }

    private func restartAfterSystemChange(event: AudioCaptureEvent) {
        stateLock.lock()
        let shouldRun = wantsRunning && !suspendedForBackground
        stateLock.unlock()
        guard shouldRun else { return }

        teardownEngine()
        do {
            try configureSession()
            try startEngine()
            currentEventContinuation().yield(event)
            publish(.running)
        } catch {
            deactivateSession()
            let message = (error as? LocalizedError)?.errorDescription ?? "麦克风启动失败"
            publish(.failed(message))
        }
    }

    private func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                configuration.sessionCategory,
                mode: configuration.sessionMode,
                options: configuration.sessionOptions
            )
            try session.setPreferredSampleRate(Double(configuration.sampleRate))
            try session.setPreferredIOBufferDuration(configuration.ioBufferDuration)
            try? session.setPreferredInputNumberOfChannels(1)
            try session.setActive(true)
        } catch {
            throw AudioCaptureError.sessionConfigurationFailed
        }
    }

    private func deactivateSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startEngine() throws {
        teardownEngine()

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw AudioCaptureError.invalidInputFormat
        }
        let fallbackGain = configuration.effectiveInputGain
        guard let pipeline = AudioConversionPipeline(
            inputFormat: format,
            targetSampleRate: Double(configuration.sampleRate),
            inputGainProvider: { [weak self] in
                self?.currentInputGain ?? fallbackGain
            }
        ) else {
            throw AudioCaptureError.converterUnavailable
        }

        let captureGeneration = bumpGeneration()
        processingQueue.async {
            pipeline.reset()
        }

        self.engine = engine
        self.inputNodeRef = input

        input.installTap(onBus: 0, bufferSize: configuration.tapBufferSize, format: format) { [weak self] buffer, _ in
            // 只输入：tap 回调只做 buffer 拷贝；转换/分块/网络/UI 都不在这里执行，也不使用任何播放/输出路径。
            guard let copied = Self.copyBuffer(buffer) else { return }
            let capturedAt = Date()
            guard let self else { return }
            self.processingQueue.async { [weak self] in
                guard let self, self.currentGeneration() == captureGeneration else { return }
                let produced = pipeline.convert(copied, capturedAt: capturedAt)
                guard !produced.isEmpty else { return }
                for chunk in produced where self.currentGeneration() == captureGeneration {
                    self.currentChunkContinuation().yield(chunk)
                }
            }
        }
        tapInstalled = true

        engine.prepare()
        do {
            try engine.start()
        } catch {
            teardownEngine()
            throw AudioCaptureError.engineStartFailed
        }
    }

    private func teardownEngine() {
        _ = bumpGeneration()
        if tapInstalled, let input = inputNodeRef {
            input.removeTap(onBus: 0)
        }
        tapInstalled = false
        inputNodeRef = nil
        engine?.stop()
        engine?.reset()
        engine = nil
    }

    private func bumpGeneration() -> UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        generation &+= 1
        return generation
    }

    private func currentGeneration() -> UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return generation
    }

    private func publish(_ newState: AudioCaptureState) {
        stateLock.lock()
        _state = newState
        stateLock.unlock()
        currentEventContinuation().yield(.state(newState))
    }

    // MARK: - Audio buffer copy

    /// 在 tap 回调内同步拷贝 buffer，随后在串行队列处理，避免 tap 复用缓冲导致数据竞争。
    private static func copyBuffer(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard source.frameLength > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength) else {
            return nil
        }
        copy.frameLength = source.frameLength
        let sourceList = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        let destinationList = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard sourceList.count == destinationList.count else { return nil }
        for index in 0..<sourceList.count {
            guard let sourceData = sourceList[index].mData,
                  let destinationData = destinationList[index].mData else { continue }
            let byteCount = min(Int(sourceList[index].mDataByteSize), Int(destinationList[index].mDataByteSize))
            memcpy(destinationData, sourceData, byteCount)
            destinationList[index].mDataByteSize = UInt32(byteCount)
        }
        return copy
    }

    // MARK: - Session notifications

    private func installObserversIfNeeded() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let queue = OperationQueue.main

        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: queue
        ) { [weak self] notification in
            self?.handleInterruption(notification)
        })

        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: queue
        ) { [weak self] _ in
            self?.restartAfterSystemChange(event: .routeChanged)
        })

        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: queue
        ) { [weak self] _ in
            self?.restartAfterSystemChange(event: .mediaServicesReset)
        })
    }

    private func handleInterruption(_ notification: Notification) {
        guard let rawType = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
            return
        }

        switch type {
        case .began:
            stateLock.lock()
            let shouldHandle = wantsRunning && !suspendedForBackground
            stateLock.unlock()
            guard shouldHandle else { return }
            teardownEngine()
            currentEventContinuation().yield(.interrupted)
            publish(.interrupted)

        case .ended:
            stateLock.lock()
            let shouldResume = wantsRunning && !suspendedForBackground
            stateLock.unlock()
            guard shouldResume else { return }
            teardownEngine()
            do {
                try configureSession()
                try startEngine()
                currentEventContinuation().yield(.resumed)
                publish(.running)
            } catch {
                deactivateSession()
                let message = (error as? LocalizedError)?.errorDescription ?? "麦克风启动失败"
                publish(.failed(message))
            }

        @unknown default:
            break
        }
    }
}

/// 只在专用串行队列上使用的转换 + 增益 + 分块流水线。
final class AudioConversionPipeline {
    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let targetSampleRate: Double
    private let inputGainProvider: () -> Double
    private var chunker = PCM16Chunker()

    init?(
        inputFormat: AVAudioFormat,
        targetSampleRate: Double,
        inputGainProvider: @escaping () -> Double
    ) {
        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: targetSampleRate,
            channels: 1,
            interleaved: true
        ), let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            return nil
        }
        self.outputFormat = outputFormat
        self.converter = converter
        self.targetSampleRate = targetSampleRate
        self.inputGainProvider = inputGainProvider
    }

    convenience init?(
        inputFormat: AVAudioFormat,
        targetSampleRate: Double,
        inputGain: Double
    ) {
        self.init(
            inputFormat: inputFormat,
            targetSampleRate: targetSampleRate,
            inputGainProvider: { inputGain }
        )
    }

    func reset() {
        chunker.reset()
    }

    func convert(_ inputBuffer: AVAudioPCMBuffer, capturedAt: Date) -> [AudioChunk] {
        let inputRate = max(1, inputBuffer.format.sampleRate)
        let ratio = max(1, targetSampleRate / inputRate)
        let capacity = AVAudioFrameCount(max(1024, Int(Double(inputBuffer.frameLength) * ratio) + 64))
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            return []
        }

        var pendingInput: AVAudioPCMBuffer? = inputBuffer
        var conversionError: NSError?
        _ = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if let next = pendingInput {
                pendingInput = nil
                outStatus.pointee = .haveData
                return next
            }
            outStatus.pointee = .noDataNow
            return nil
        }

        guard outputBuffer.frameLength > 0, let channel = outputBuffer.int16ChannelData?[0] else {
            return []
        }
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(outputBuffer.frameLength)))
        let amplified = PCM16GainProcessor.apply(samples, gain: inputGainProvider())
        return chunker.append(amplified, capturedAt: capturedAt)
    }
}
