import Foundation
import AVFoundation
import CoreImage
import QuartzCore
import UIKit
import Photos

/// Composites a Tesla-style **Drive Video** MP4:
/// - Top half: Real windshield dashcam recording
/// - Bottom half: Native SceneKit 3D cockpit visualization snapshot + telemetry watermark (speed, road name, timestamp)
/// Saves directly to the user's Photos library (zero cloud uploads).
final class DriveVideoCompositor {
    func exportDriveVideo(
        dashcamClipURL: URL,
        cockpitSnapshot: UIImage?,
        speedKmh: Int,
        roadName: String,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        let asset = AVURLAsset(url: dashcamClipURL)
        let composition = AVMutableComposition()
        let outSize = CGSize(width: 1280, height: 1440) // Top 720p dashcam + Bottom 720p 3D

        Task {
            do {
                let duration = try await asset.load(.duration)
                guard let sourceVideo = try await asset.loadTracks(withMediaType: .video).first,
                      let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw NSError(domain: "OmniDashCompositor", code: -1, userInfo: [NSLocalizedDescriptionKey: "找不到行車影像軌"])
                }
                let timeRange = CMTimeRange(start: .zero, duration: duration)
                try compVideo.insertTimeRange(timeRange, of: sourceVideo, at: .zero)

                if let sourceAudio = try? await asset.loadTracks(withMediaType: .audio).first,
                   let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try? compAudio.insertTimeRange(timeRange, of: sourceAudio, at: .zero)
                }

                let naturalSize = try await sourceVideo.load(.naturalSize)
                let scaleX = outSize.width / max(1.0, naturalSize.width)
                let scaleY = (outSize.height * 0.5) / max(1.0, naturalSize.height)

                // Position top dashcam track in upper 1280x720 half
                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = timeRange
                let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compVideo)
                layerInstruction.setTransform(CGAffineTransform(scaleX: scaleX, y: scaleY), at: .zero)
                instruction.layerInstructions = [layerInstruction]

                // CALayer overlay for bottom 3D snapshot & crisp HUD watermark
                let parentLayer = CALayer()
                parentLayer.frame = CGRect(origin: .zero, size: outSize)
                let videoLayer = CALayer()
                videoLayer.frame = CGRect(x: 0, y: outSize.height * 0.5, width: outSize.width, height: outSize.height * 0.5)

                let bottomLayer = CALayer()
                bottomLayer.frame = CGRect(x: 0, y: 0, width: outSize.width, height: outSize.height * 0.5)
                bottomLayer.backgroundColor = UIColor(red: 0.04, green: 0.06, blue: 0.11, alpha: 1.0).cgColor
                if let cgImg = cockpitSnapshot?.cgImage {
                    bottomLayer.contents = cgImg
                    bottomLayer.contentsGravity = .resizeAspectFill
                    bottomLayer.masksToBounds = true
                }

                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
                let hudText = CATextLayer()
                hudText.string = "OmniDash  •  \(roadName)  •  \(speedKmh) km/h  •  \(formatter.string(from: Date()))"
                hudText.fontSize = 26
                hudText.foregroundColor = UIColor.white.cgColor
                hudText.backgroundColor = UIColor.black.withAlphaComponent(0.55).cgColor
                hudText.alignmentMode = .center
                hudText.cornerRadius = 10
                hudText.frame = CGRect(x: 80, y: 24, width: outSize.width - 160, height: 42)
                hudText.contentsScale = 2.0

                parentLayer.addSublayer(videoLayer)
                parentLayer.addSublayer(bottomLayer)
                parentLayer.addSublayer(hudText)

                let videoComp = AVMutableVideoComposition()
                videoComp.renderSize = outSize
                videoComp.frameDuration = CMTime(value: 1, timescale: 30)
                videoComp.instructions = [instruction]
                videoComp.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: videoLayer, in: parentLayer)

                let outURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("OmniDash_Drive_\(Int(Date().timeIntervalSince1970)).mp4")
                try? FileManager.default.removeItem(at: outURL)

                guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
                    throw NSError(domain: "OmniDashCompositor", code: -2, userInfo: [NSLocalizedDescriptionKey: "無法建立影片匯出器"])
                }
                exporter.outputURL = outURL
                exporter.outputFileType = .mp4
                exporter.videoComposition = videoComp
                await exporter.export()

                guard exporter.status == .completed else {
                    throw exporter.error ?? NSError(domain: "OmniDashCompositor", code: -3, userInfo: [NSLocalizedDescriptionKey: "影片合成失敗"])
                }

                // Save straight to Photos
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: outURL)
                }
                DispatchQueue.main.async { completion(.success(outURL)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }
}
