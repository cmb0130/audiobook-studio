import AVFoundation
import Foundation

enum AudioAssembler {
    static func concatenate(_ files: [URL], to output: URL) async throws -> [TimeInterval] {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw AudioAssemblyError("Could not prepare the chapter audio.")
        }
        var cursor = CMTime.zero
        var durations: [TimeInterval] = []
        for file in files {
            let asset = AVURLAsset(url: file)
            let duration = try await asset.load(.duration)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard let source = tracks.first else {
                throw AudioAssemblyError("A speech clip had no audio.")
            }
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: source, at: cursor)
            durations.append(duration.seconds)
            cursor = cursor + duration
        }
        if FileManager.default.fileExists(atPath: output.path) {
            try FileManager.default.removeItem(at: output)
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw AudioAssemblyError("Could not export the chapter.")
        }
        session.outputURL = output
        session.outputFileType = .m4a
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        guard session.status == .completed else {
            throw session.error ?? AudioAssemblyError("Exporting the chapter failed.")
        }
        return durations
    }
}

struct AudioAssemblyError: LocalizedError {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
