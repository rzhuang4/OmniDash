import Foundation
import AVFoundation
import CoreMedia

/// Maintains a rolling ring buffer of 30-second dashcam MP4 segments (up to ~3 minutes)
/// inside temporary storage so drivers can lock and export clips on demand without exhausting storage.
final class DashcamRingBufferRecorder {
    private let queue = DispatchQueue(label: "com.omnidash.dashcam.recorder")
    private let segmentDurationSec: Double = 30.0
    private let maxSegments = 6
    private let bufferDir: URL

    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var currentSegmentURL: URL?
    private var segmentStartTime: CMTime = .invalid
    private var completedSegments: [URL] = []
    private var isRecording = false

    init() {
        self.bufferDir = FileManager.default.temporaryDirectory.appendingPathComponent("OmniDashRingBuffer", isDirectory: true)
        try? FileManager.default.createDirectory(at: bufferDir, withIntermediateDirectories: true)
    }

    func start() {
        queue.async { [weak self] in
            self?.isRecording = true
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.isRecording = false
            self?.finalizeCurrentSegment(completion: nil)
        }
    }

    func append(sampleBuffer: CMSampleBuffer) {
        queue.async { [weak self] in
            guard let self, self.isRecording else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            guard let fmt = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
            let mediaType = CMFormatDescriptionGetMediaType(fmt)

            if self.writer == nil && mediaType == kCMMediaType_Video {
                let dims = CMVideoFormatDescriptionGetDimensions(fmt)
                self.startNewSegment(width: Int(dims.width), height: Int(dims.height), startTime: pts)
            }

            if mediaType == kCMMediaType_Video,
               self.segmentStartTime.isValid,
               (pts - self.segmentStartTime).seconds >= self.segmentDurationSec {
                let dims = CMVideoFormatDescriptionGetDimensions(fmt)
                self.finalizeCurrentSegment { [weak self] in
                    self?.startNewSegment(width: Int(dims.width), height: Int(dims.height), startTime: pts)
                }
                return
            }

            guard let writer = self.writer, writer.status == .writing else { return }
            if mediaType == kCMMediaType_Video, let vIn = self.videoInput, vIn.isReadyForMoreMediaData {
                vIn.append(sampleBuffer)
            } else if mediaType == kCMMediaType_Audio, let aIn = self.audioInput, aIn.isReadyForMoreMediaData {
                aIn.append(sampleBuffer)
            }
        }
    }

    func latestCompletedSegmentURL() -> URL? {
        queue.sync {
            completedSegments.last ?? currentSegmentURL
        }
    }

    private func startNewSegment(width: Int, height: Int, startTime: CMTime) {
        let filename = String(format: "seg_%.0f.mp4", Date().timeIntervalSince1970 * 1000)
        let url = bufferDir.appendingPathComponent(filename)
        try? FileManager.default.removeItem(at: url)

        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: max(640, width),
            AVVideoHeightKey: max(360, height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 4_500_000,
                AVVideoMaxKeyFrameIntervalKey: 30
            ]
        ]
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vIn.expectsMediaDataInRealTime = true
        if writer.canAdd(vIn) { writer.add(vIn) }

        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000
        ]
        let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        aIn.expectsMediaDataInRealTime = true
        if writer.canAdd(aIn) { writer.add(aIn) }

        guard writer.startWriting() else { return }
        writer.startSession(atSourceTime: startTime)

        self.writer = writer
        self.videoInput = vIn
        self.audioInput = aIn
        self.currentSegmentURL = url
        self.segmentStartTime = startTime
    }

    private func finalizeCurrentSegment(completion: (() -> Void)?) {
        guard let writer = self.writer, let url = self.currentSegmentURL else {
            completion?()
            return
        }
        let vIn = self.videoInput
        let aIn = self.audioInput
        self.writer = nil
        self.videoInput = nil
        self.audioInput = nil
        self.segmentStartTime = .invalid

        vIn?.markAsFinished()
        aIn?.markAsFinished()
        writer.finishWriting { [weak self] in
            guard let self else { return }
            self.queue.async {
                if writer.status == .completed {
                    self.completedSegments.append(url)
                    while self.completedSegments.count > self.maxSegments {
                        let old = self.completedSegments.removeFirst()
                        try? FileManager.default.removeItem(at: old)
                    }
                }
                completion?()
            }
        }
    }
}
