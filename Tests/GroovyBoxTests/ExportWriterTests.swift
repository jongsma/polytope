import AudioToolbox
import Foundation
import Testing

@testable import GroovyBox

@Suite("Export Writer Tests")
struct ExportWriterTests {
    private func buffer(_ name: String) -> StereoBuffer {
        let samples = [Float](repeating: 0.1, count: 4410)
        return StereoBuffer(left: samples, right: samples, name: name)
    }

    private var stems: [StereoBuffer] { ["kick", "snare", "hihat"].map(buffer) }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExportWriterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func midiData() -> Data {
        MIDIExporter.exportMix(pattern: SequencerPattern(), trackIndices: [0], steps: 16, repetitions: 1)
    }

    private func size(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int) ?? 0
    }

    @Test func writableFolderHasNoFailures() throws {
        let tmp = try makeFolder()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let mix = ExportWriter.writeMix(buffer("mix"), to: tmp.appendingPathComponent("export.wav"), format: .wav16)
        let stemOutcome = ExportWriter.writeStems(stems, into: tmp, format: .aiff24)
        let midi = ExportWriter.writeMIDI(midiData(), to: tmp.appendingPathComponent("export.mid"))

        for outcome in [mix, stemOutcome, midi] {
            #expect(outcome.succeeded)
            #expect(outcome.failures.isEmpty)
        }
        #expect(stemOutcome.attempted == 3)
        for name in ["export.wav", "kick.aiff", "snare.aiff", "hihat.aiff", "export.mid"] {
            #expect(size(tmp.appendingPathComponent(name)) > 0, "\(name)")
        }
    }

    @Test func missingFolderFailsEveryFile() throws {
        let tmp = try makeFolder()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let missing = tmp.appendingPathComponent("does-not-exist", isDirectory: true)

        let mix = ExportWriter.writeMix(buffer("mix"), to: missing.appendingPathComponent("export.wav"), format: .wav16)
        #expect(mix.failures == [ExportFailure(fileName: "export.wav", reason: AudioExporter.missingFolderReason)])

        let stemOutcome = ExportWriter.writeStems(stems, into: missing, format: .wav16)
        #expect(stemOutcome.failures.map(\.fileName) == ["kick.wav", "snare.wav", "hihat.wav"])
        #expect(stemOutcome.failures.allSatisfy { $0.reason == AudioExporter.missingFolderReason })
        #expect(stemOutcome.alertMessage.hasSuffix("0 of 3 stems were written."))

        let midi = ExportWriter.writeMIDI(midiData(), to: missing.appendingPathComponent("export.mid"))
        #expect(midi.failures.count == 1)
        #expect(midi.failures.first?.fileName == "export.mid")
        #expect(midi.failures.first?.reason.isEmpty == false)
    }

    @Test(.enabled(if: geteuid() != 0))
    func stemsIntoReadOnlyFolder() throws {
        let folder = try makeFolder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)

        let stemOutcome = ExportWriter.writeStems(stems, into: folder, format: .wav16)
        #expect(stemOutcome.failures.count == 3)
        #expect(stemOutcome.failures.allSatisfy { $0.reason == AudioExporter.permissionReason })
        #expect(stemOutcome.alertMessage.hasSuffix("0 of 3 stems were written."))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)

        let mix = ExportWriter.writeMix(buffer("mix"), to: folder.appendingPathComponent("export.wav"), format: .wav16)
        #expect(mix.failures.map(\.reason) == [AudioExporter.permissionReason])

        let midi = ExportWriter.writeMIDI(midiData(), to: folder.appendingPathComponent("export.mid"))
        #expect(midi.failures.count == 1)
        #expect(midi.failures.first?.reason.isEmpty == false)
    }

    @Test func stemsPartialFailureKeepsWrittenFiles() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let blocker = folder.appendingPathComponent("snare.wav")
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: false)

        let outcome = ExportWriter.writeStems(stems, into: folder, format: .wav16)
        #expect(outcome.failures.count == 1)
        let failure = try #require(outcome.failures.first)
        #expect(failure.fileName == "snare.wav")
        #expect(!failure.reason.isEmpty)
        #expect(failure.reason != AudioExporter.missingFolderReason)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("kick.wav").path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("hihat.wav").path))
        #expect(outcome.alertMessage == "snare.wav: \(failure.reason)\n2 of 3 stems were written.")

        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: blocker.path, isDirectory: &isDir))
        #expect(isDir.boolValue)
    }

    @Test func alertMessageForMixHasNoCountLine() {
        let outcome = ExportOutcome(
            attempted: 1,
            failures: [ExportFailure(fileName: "export.wav", reason: "The disk is full.")],
            isAudioStems: false)
        #expect(outcome.alertMessage == "export.wav: The disk is full.")
    }

    @Test(arguments: [
        (OSStatus(-34), AudioExporter.diskFullReason),
        (OSStatus(28), AudioExporter.diskFullReason),
        (OSStatus(69), AudioExporter.diskFullReason),
        (OSStatus(-54), AudioExporter.permissionReason),
        (OSStatus(-61), AudioExporter.permissionReason),
        (OSStatus(-5000), AudioExporter.permissionReason),
        (OSStatus(13), AudioExporter.permissionReason),
        (OSStatus(1), AudioExporter.permissionReason),
        (OSStatus(30), AudioExporter.permissionReason),
        (OSStatus(kAudioFilePermissionsError), AudioExporter.permissionReason),
        (OSStatus(-45), AudioExporter.lockedReason),
        (OSStatus(-47), AudioExporter.lockedReason),
        (OSStatus(-49), AudioExporter.lockedReason),
        (OSStatus(16), AudioExporter.lockedReason),
        (OSStatus(26), AudioExporter.lockedReason),
        (OSStatus(-43), AudioExporter.missingFolderReason),
        (OSStatus(-120), AudioExporter.missingFolderReason),
        (OSStatus(2), AudioExporter.missingFolderReason),
        (OSStatus(20), AudioExporter.missingFolderReason),
        (OSStatus(-1), "Failed to create audio file (error -1)."),
    ])
    func reasonTable(status: OSStatus, expected: String) {
        #expect(AudioExporter.reason(for: status, fallback: "Failed to create audio file") == expected)
    }
}
