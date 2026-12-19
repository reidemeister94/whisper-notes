import Accelerate
import AppKit
import AVFoundation
import Foundation
import Testing
@testable import WhisperNotesLib

/// The recording path, per minute of 48 kHz microphone input: the whole tap work, then each part of it alone.
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
struct RecordingBenchmarks {
    @Test func tapWork() throws {
        let temp = try TemporaryDirectory()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffers = try Self.speechLikeBuffers(format: format, seconds: 60)
        let converted = try Self.convert(buffers, from: format)
        let samples = converted.flatMap { Array(UnsafeBufferPointer(start: $0.floatChannelData![0], count: Int($0.frameLength))) }
        var rows = try [
            Benchmark.measure("RecordingWriter, file only", runs: 5) {
                try Self.record(buffers, format: format, in: temp, onSegment: nil)
            },
            Benchmark.measure("RecordingWriter, file + segment fan-out", runs: 5) {
                try Self.record(buffers, format: format, in: temp) { _ in }
            },
            Benchmark.measure("part: conversion 48 kHz to 16 kHz", runs: 5) { _ = try Self.convert(buffers, from: format) },
            Benchmark.measure("part: WAV write", runs: 5) { try Self.write(converted, in: temp) },
        ]
        rows.append(Benchmark.measure("part: level (sum of squares)", runs: 5) {
            var sum: Float = 0
            for sample in samples {
                sum += sample * sample
            }
            #expect(sum > 0)
        })
        rows.append(Benchmark.measure("part: segmenter", runs: 5) {
            var segmenter = SpeechSegmenter()
            for buffer in converted {
                _ = segmenter.append(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            }
        })
        Benchmark.report("Recording tap work per minute of audio", rows)
    }

    /// The main thread while recording: ten level and time reports a second, each redrawing what observes the take.
    @MainActor
    @Test func mainThreadWhileRecording() throws {
        let library = try BenchLibrary(notes: 5000)
        let appState = library.makeAppState()
        let window = BenchWindow(appState)
        let sheet = BenchWindow(appState, content: RecordingView(capture: appState.quickCapture))
        let recorder = appState.quickCapture.recorder
        var tick = 0.0
        let row = Benchmark.measure("one report: level, time, quiet hint", runs: 101) {
            tick += 0.1
            recorder.show(CaptureProgress(duration: tick, level: Float(tick.truncatingRemainder(dividingBy: 1)), quietDuration: 0))
            window.render()
            sheet.render()
        }
        Benchmark.report("Main thread while recording (5,000 notes, sheet open)", [row])
    }

    private static func record(
        _ buffers: [AVAudioPCMBuffer], format: AVAudioFormat, in temp: TemporaryDirectory, onSegment: (@Sendable ([Float]) -> Void)?
    ) throws {
        let url = temp.url.appendingPathComponent("\(UUID().uuidString).wav")
        let writer = try RecordingWriter(url: url, inputFormat: format, onSegment: onSegment)
        for buffer in buffers {
            _ = try writer.append(buffer)
        }
        _ = writer.finish()
        try FileManager.default.removeItem(at: url)
    }

    private static func convert(_ buffers: [AVAudioPCMBuffer], from format: AVAudioFormat) throws -> [AVAudioPCMBuffer] {
        let target = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false))
        let converter = try #require(AVAudioConverter(from: format, to: target))
        return try buffers.map { input in
            let output = try #require(AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 4096))
            var given = false
            var error: NSError?
            _ = converter.convert(to: output, error: &error) { _, status in
                if given {
                    status.pointee = .noDataNow
                    return nil
                }
                given = true
                status.pointee = .haveData
                return input
            }
            return output
        }
    }

    private static func write(_ buffers: [AVAudioPCMBuffer], in temp: TemporaryDirectory) throws {
        let url = temp.url.appendingPathComponent("\(UUID().uuidString).wav")
        let file = try AVAudioFile(
            forWriting: url,
            settings: RecordingWriter.fileSettings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        for buffer in buffers {
            try file.write(from: buffer)
        }
        try FileManager.default.removeItem(at: url)
    }

    /// 4096-frame tap buffers of a tone that pauses 2 s in every 6, so segments close as in speech.
    private static func speechLikeBuffers(format: AVAudioFormat, seconds: Int) throws -> [AVAudioPCMBuffer] {
        let total = seconds * Int(format.sampleRate)
        return try stride(from: 0, to: total, by: 4096).map { start in
            let count = min(4096, total - start)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
            buffer.frameLength = AVAudioFrameCount(count)
            for i in 0 ..< count {
                let frame = start + i
                let gate: Float = frame / Int(format.sampleRate) % 6 >= 4 ? 0 : 1
                buffer.floatChannelData![0][i] = gate * Float(0.2 * sin(2 * .pi * 220 * Double(frame) / format.sampleRate))
            }
            return buffer
        }
    }
}
