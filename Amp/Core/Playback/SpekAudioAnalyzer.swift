import Accelerate
import AudioToolbox
import AVFoundation
import CoreGraphics
import Foundation
import UIKit

/// Channel view mode for the Spek-grade spectrogram.
enum SpectrogramChannelMode: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case left = "L"
    case right = "R"

    var id: String { rawValue }
}

/// Frequency axis mapping mode for the spectrogram.
enum SpectrogramFrequencyScale: String, CaseIterable, Identifiable, Sendable {
    /// Logarithmic frequency axis (20 Hz – 20 kHz, matching Poweramp's Audio Analysis view).
    case logarithmic = "Log"
    /// Linear frequency axis (0 Hz – Nyquist, matching desktop Spek for brickwall transcode detection).
    case linearSpek = "Linear (Spek)"

    var id: String { rawValue }
}

/// Per-channel dynamic range and level summary.
struct ChannelDynamicsSummary: Equatable, Sendable {
    let label: String
    let peakDbfs: Double
    let rmsDbfs: Double
    let crestDb: Double
    let drValue: Int
}

/// Complete Spek + EBU R128 / ITU-R BS.1770-4 + DR Meter analysis of an audio file.
struct AudioAnalysisResult: Equatable, Sendable {
    // File & Format
    let relativePath: String
    let codecSummary: String
    let isLossless: Bool
    let sampleRateHz: Int
    let nyquistHz: Double
    let spectralCutoffText: String
    let isSuspectedTranscode: Bool
    let bitDepthText: String
    let decodedFormatText: String
    let bitrateKbps: Int
    let channelsText: String
    let channelCount: Int
    let stereoCorrelation: Double?
    let balanceText: String?
    let sideMidDb: Double?
    let durationSeconds: Double
    let fileSizeBytes: Int64
    let totalSamples: Int64

    // Silence & Gaps
    let leadingSilenceSeconds: Double
    let trailingSilenceSeconds: Double
    let internalGapsText: String

    // Spectrogram Data (columns x halfBins in dBFS, range -120...0)
    let columns: Int
    let freqBins: Int
    let binsAllDb: [Float]
    let binsLeftDb: [Float]
    let binsRightDb: [Float]

    // Band Energy (dBFS)
    let bassDb: Double
    let midDb: Double
    let trebleDb: Double
    let subsonicDb: Double

    // Peaks, RMS & Dynamic Range
    let peakDbfs: Double
    let peakTimeSeconds: Double
    let truePeakDbtp: Double
    let truePeakTimeSeconds: Double
    let dcOffsetPercent: Double
    let rmsDbfs: Double
    let dynamicRangeDR: Int
    let perChannel: [ChannelDynamicsSummary]

    // Loudness (ITU-R BS.1770-4 / EBU R128)
    let integratedLufs: Double
    let loudnessRangeLu: Double
    let plrDb: Double
    let maxMomentaryLufs: Double
    let maxMomentaryTimeSeconds: Double
    let maxShortTermLufs: Double
    let maxShortTermTimeSeconds: Double
    let suggestedTrackGainDb: Double
    let tagTrackGainDb: Double?
    let headroomDb: Double
    let afterSuggestedGainDbtp: Double
    let afterTagGainDbtp: Double?
    let clippedSamplesCount: Int
}

/// High-precision on-device audio analyzer and spectrogram generator using Apple Accelerate (vDSP).
/// Implements Spek's Hann-windowed STFT pipeline, SoX/Spek thermal palette LUT, ITU-R BS.1770-4
/// K-weighted loudness & True Peak, and the official Pleasurize Music DR Meter algorithm.
enum SpekAudioAnalyzer {
    static let fftSize = 2048
    static let halfBins = fftSize / 2
    static let defaultColumns = 360
    static let minDb: Float = -120.0
    static let maxDb: Float = 0.0

    /// 256-entry RGBA lookup table matching Spek / SoX thermal spectrogram palette (-120 dBFS to 0 dBFS).
    private static let thermalPaletteLUT: [(r: UInt8, g: UInt8, b: UInt8)] = {
        // Control stops from -120 dB (0.0) to 0 dB (1.0):
        // Black -> Deep Indigo -> Purple -> Magenta/Crimson -> Red/Orange -> Golden Yellow -> White
        let stops: [(t: Double, r: Double, g: Double, b: Double)] = [
            (0.00,   0,   0,   0),
            (0.14,  14,   7,  46),
            (0.30,  62,  12, 112),
            (0.46, 138,  20, 114),
            (0.62, 204,  52,  48),
            (0.78, 244, 132,  16),
            (0.92, 252, 220,  56),
            (1.00, 255, 252, 224),
        ]
        return (0..<256).map { idx in
            let t = Double(idx) / 255.0
            var lower = stops[0]
            var upper = stops[stops.count - 1]
            for i in 0..<(stops.count - 1) {
                if t >= stops[i].t && t <= stops[i + 1].t {
                    lower = stops[i]
                    upper = stops[i + 1]
                    break
                }
            }
            let span = max(1e-6, upper.t - lower.t)
            let f = (t - lower.t) / span
            let r = UInt8((lower.r + (upper.r - lower.r) * f).rounded().clamped(0, 255))
            let g = UInt8((lower.g + (upper.g - lower.g) * f).rounded().clamped(0, 255))
            let b = UInt8((lower.b + (upper.b - lower.b) * f).rounded().clamped(0, 255))
            return (r, g, b)
        }
    }()

    /// Renders the spectrogram bitmap for the chosen channel and frequency axis scale.
    static func renderSpectrogramImage(
        result: AudioAnalysisResult,
        channel: SpectrogramChannelMode,
        scale: SpectrogramFrequencyScale,
        imageHeight: Int = 256
    ) -> UIImage? {
        let width = result.columns
        let height = max(64, imageHeight)
        let bins = result.freqBins
        guard width > 0, bins > 1 else { return nil }

        let sourceDb: [Float]
        switch channel {
        case .all: sourceDb = result.binsAllDb
        case .left: sourceDb = result.binsLeftDb
        case .right: sourceDb = result.binsRightDb
        }
        guard sourceDb.count == width * bins else { return nil }

        let nyquist = max(1000.0, result.nyquistHz)
        let minFreqLog = 20.0
        let maxFreqLog = max(minFreqLog * 2, min(nyquist, 22_050.0))
        let logRatio = log(maxFreqLog / minFreqLog)

        // Precompute source bin interpolation weights for each vertical pixel row (0 = top = high freq)
        var rowBinLow = [Int](repeating: 0, count: height)
        var rowBinHigh = [Int](repeating: 0, count: height)
        var rowFrac = [Float](repeating: 0, count: height)

        for y in 0..<height {
            let normY = 1.0 - Double(y) / Double(max(1, height - 1)) // 1.0 at top, 0.0 at bottom
            let freqHz: Double
            switch scale {
            case .linearSpek:
                freqHz = normY * nyquist
            case .logarithmic:
                freqHz = minFreqLog * exp(normY * logRatio)
            }
            let exactBin = (freqHz / nyquist) * Double(bins - 1)
            let clampedBin = min(max(exactBin, 0.0), Double(bins - 1))
            let b0 = Int(floor(clampedBin))
            let b1 = min(bins - 1, b0 + 1)
            rowBinLow[y] = b0
            rowBinHigh[y] = b1
            rowFrac[y] = Float(clampedBin - Double(b0))
        }

        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let lut = thermalPaletteLUT
        let invRange: Float = 255.0 / (maxDb - minDb)

        pixels.withUnsafeMutableBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return }
            for y in 0..<height {
                let b0 = rowBinLow[y]
                let b1 = rowBinHigh[y]
                let frac = rowFrac[y]
                let rowOffset = y * width * 4
                for x in 0..<width {
                    let colBase = x * bins
                    let v0 = sourceDb[colBase + b0]
                    let v1 = sourceDb[colBase + b1]
                    // Slight peak-preserving interpolation so sharp spectral lines remain crisp
                    let db = max(v0, v1) * 0.35 + (v0 + (v1 - v0) * frac) * 0.65
                    let scaled = (db - minDb) * invRange
                    let lutIdx = Int(scaled.rounded()).clamped(0, 255)
                    let color = lut[lutIdx]
                    let p = rowOffset + x * 4
                    base[p] = color.r
                    base[p + 1] = color.g
                    base[p + 2] = color.b
                    base[p + 3] = 255
                }
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              ) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    // MARK: - Full File Analysis Pipeline

    static func analyze(song: Song, columns: Int = defaultColumns, progress: (@Sendable (Double) -> Void)? = nil) -> AudioAnalysisResult? {
        let url = song.url
        let sourceDiag = SourceInspector.inspect(song)
        guard let file = try? DecodedAudioSource.open(url) else { return nil }

        let procFormat = file.processingFormat
        let fileFormat = file.fileFormat
        let sampleRate = procFormat.sampleRate
        let totalFrames = file.length
        let channelCount = Int(procFormat.channelCount)
        guard totalFrames > 0, sampleRate > 0, channelCount >= 1 else { return nil }

        let nyquist = sampleRate / 2.0
        let durationSeconds = Double(totalFrames) / sampleRate
        let fileSizeBytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? song.fileSize
        let bitrateKbps: Int = {
            if song.bitrate > 0 { return (song.bitrate + 500) / 1000 }
            if durationSeconds > 0, fileSizeBytes > 0 {
                return Int((Double(fileSizeBytes) * 8.0 / durationSeconds / 1000.0).rounded())
            }
            return 0
        }()

        // Format strings
        let rawCodec = sourceDiag.codec?.value ?? song.codec?.uppercased() ?? url.pathExtension.uppercased()
        let isLossless = MediaFormats.isLossless(rawCodec) || ["FLAC", "ALAC", "WAV", "AIFF", "PCM"].contains(rawCodec.uppercased())
        let codecSummary = "\(rawCodec), \(isLossless ? "Lossless" : "Lossy")"
        let bitDepthNum = MediaFormats.bitDepth(
            formatID: fileFormat.streamDescription.pointee.mFormatID,
            flags: fileFormat.streamDescription.pointee.mFormatFlags,
            bitsPerChannel: fileFormat.streamDescription.pointee.mBitsPerChannel
        )
        let bitDepthText = bitDepthNum.map { "\($0) bit" } ?? (isLossless ? "16 bit" : "Float")
        let decodedFormatText: String = {
            if let depth = bitDepthNum {
                return depth <= 16 ? "16 bit integer" : "\(depth) bit integer"
            }
            switch procFormat.commonFormat {
            case .pcmFormatFloat32: return "32 bit float"
            case .pcmFormatInt32: return "32 bit integer"
            case .pcmFormatInt16: return "16 bit integer"
            default: return "32 bit float"
            }
        }()
        let channelsText = MediaFormats.channelLayout(channelCount) ?? "\(channelCount) ch"

        // Prepare vDSP FFT (N = 2048, log2N = 11)
        let log2N = vDSP_Length(11)
        guard let fftSetup = vDSP_create_fftsetup(log2N, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        // Hann window normalized so a 0 dBFS sine wave yields 0 dBFS after vDSP_fft_zrip
        var hannWindow = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&hannWindow, vDSP_Length(fftSize), Int32(vDSP_HANN_DENORM))
        // Coherent gain of Hann window is 0.5; vDSP_fft_zrip has forward factor 2x, so scale window by 2 / (N * 0.5) = 4 / N / 2 = 2 / N
        var windowScale = Float(2.0 / Double(fftSize))
        vDSP_vsmul(hannWindow, 1, &windowScale, &hannWindow, 1, vDSP_Length(fftSize))

        let numCols = max(64, min(columns, Int(max(64, totalFrames / 256))))
        var colPowerAll = [Float](repeating: 0, count: numCols * halfBins)
        var colPowerL = [Float](repeating: 0, count: numCols * halfBins)
        var colPowerR = [Float](repeating: 0, count: numCols * halfBins)
        var colWindowCounts = [Int](repeating: 0, count: numCols)

        // Scratch buffers for FFT
        var windowedL = [Float](repeating: 0, count: fftSize)
        var windowedR = [Float](repeating: 0, count: fftSize)
        var realL = [Float](repeating: 0, count: halfBins)
        var imagL = [Float](repeating: 0, count: halfBins)
        var realR = [Float](repeating: 0, count: halfBins)
        var imagR = [Float](repeating: 0, count: halfBins)
        var magSqL = [Float](repeating: 0, count: halfBins)
        var magSqR = [Float](repeating: 0, count: halfBins)

        // Schedule up to 4 FFT windows per column so transients and cutoffs are captured accurately
        let windowsPerCol = max(1, min(4, Int(totalFrames) / (numCols * (fftSize / 2))))
        let totalExpectedWindows = numCols * windowsPerCol
        let windowStrideFrames = max(1, Int64(Double(max(1, totalFrames - Int64(fftSize))) / Double(max(1, totalExpectedWindows - 1))))
        var nextFftFrame: Int64 = 0

        // Rolling ring buffer of recent 2048 samples for L and R so FFT windows can straddle read boundaries
        var ringL = [Float](repeating: 0, count: fftSize)
        var ringR = [Float](repeating: 0, count: fftSize)
        var ringWriteIdx = 0
        var ringFilled = 0

        // Time-domain accumulators
        var sumSqL: Double = 0
        var sumSqR: Double = 0
        var sumLR: Double = 0
        var sumMidSq: Double = 0
        var sumSideSq: Double = 0
        var dcSumL: Double = 0
        var dcSumR: Double = 0

        var maxPeakL: Float = 0
        var maxPeakR: Float = 0
        var maxPeakFrame: Int64 = 0
        var maxTruePeakSq: Float = 0
        var maxTruePeakFrame: Int64 = 0
        var prevL0: Float = 0, prevL1: Float = 0, prevL2: Float = 0
        var prevR0: Float = 0, prevR1: Float = 0, prevR2: Float = 0

        var clippedSamples = 0
        var clipRunL = 0
        var clipRunR = 0

        // Silence & gaps tracking (10 ms blocks, -60 dBFS = 1e-3 amplitude threshold -> 1e-6 mean square)
        let silenceBlockFrames = max(64, Int((sampleRate * 0.010).rounded()))
        let silenceEnergyThreshold: Double = 1e-6
        var currentSilenceBlockEnergy: Double = 0
        var currentSilenceBlockCount = 0
        var silenceBlocks = [Bool]()
        silenceBlocks.reserveCapacity(Int(durationSeconds * 100) + 16)

        // DR Meter (3-second blocks)
        let drBlockFrames = max(1024, Int((sampleRate * 3.0).rounded()))
        var drCurFrames = 0
        var drSumSqL: Double = 0
        var drSumSqR: Double = 0
        var drPeakL: Float = 0
        var drPeakR: Float = 0
        var drBlocksL = [(rms: Double, peak: Double)]()
        var drBlocksR = [(rms: Double, peak: Double)]()

        // ITU-R BS.1770-4 K-Weighting filters & 100 ms gating blocks
        var kFilterL = KWeightFilter(sampleRate: sampleRate)
        var kFilterR = KWeightFilter(sampleRate: sampleRate)
        let lufsSubBlockFrames = max(256, Int((sampleRate * 0.100).rounded())) // 100 ms hop
        var lufsCurFrames = 0
        var lufsCurEnergy: Double = 0
        var lufsSubBlocks = [Double]() // mean square K-weighted energy per 100 ms sub-block
        lufsSubBlocks.reserveCapacity(Int(durationSeconds * 10) + 16)

        // Stream through the file in 64K frame chunks
        let chunkCapacity: AVAudioFrameCount = 65_536
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: procFormat, frameCapacity: chunkCapacity) else { return nil }
        file.framePosition = 0
        var framesReadTotal: Int64 = 0

        while framesReadTotal < totalFrames {
            if Task.isCancelled { return nil }
            let toRead = AVAudioFrameCount(min(Int64(chunkCapacity), totalFrames - framesReadTotal))
            do {
                try file.read(into: pcmBuffer, frameCount: toRead)
            } catch {
                break
            }
            let count = Int(pcmBuffer.frameLength)
            if count == 0 { break }
            guard let floatData = pcmBuffer.floatChannelData else { break }

            let ptrL = floatData[0]
            let ptrR = channelCount > 1 ? floatData[1] : floatData[0]

            // Vectorized chunk statistics via vDSP
            var chunkSqL: Float = 0
            var chunkSqR: Float = 0
            var chunkMeanL: Float = 0
            var chunkMeanR: Float = 0
            vDSP_svesq(ptrL, 1, &chunkSqL, vDSP_Length(count))
            vDSP_meanv(ptrL, 1, &chunkMeanL, vDSP_Length(count))
            dcSumL += Double(chunkMeanL) * Double(count)
            sumSqL += Double(chunkSqL)

            if channelCount > 1 {
                vDSP_svesq(ptrR, 1, &chunkSqR, vDSP_Length(count))
                vDSP_meanv(ptrR, 1, &chunkMeanR, vDSP_Length(count))
                dcSumR += Double(chunkMeanR) * Double(count)
                sumSqR += Double(chunkSqR)

                var chunkDot: Float = 0
                vDSP_dotpr(ptrL, 1, ptrR, 1, &chunkDot, vDSP_Length(count))
                sumLR += Double(chunkDot)
                // (L+R)^2 = L^2 + R^2 + 2LR; (L-R)^2 = L^2 + R^2 - 2LR
                let l2r2 = Double(chunkSqL) + Double(chunkSqR)
                let twoLR = 2.0 * Double(chunkDot)
                sumMidSq += 0.25 * max(0, l2r2 + twoLR)
                sumSideSq += 0.25 * max(0, l2r2 - twoLR)
            } else {
                sumSqR = sumSqL
                dcSumR = dcSumL
            }

            // Per-sample pass for peaks, true-peak cubic interpolation, K-weighting, DR blocks, silence, and STFT ring
            for i in 0..<count {
                let globalFrame = framesReadTotal + Int64(i)
                let sL = ptrL[i].isFinite ? ptrL[i] : 0
                let sR = channelCount > 1 ? (ptrR[i].isFinite ? ptrR[i] : 0) : sL

                let absL = abs(sL)
                let absR = abs(sR)

                // Sample peak & clipping run
                if absL > maxPeakL || absR > maxPeakR {
                    let prevBest = max(maxPeakL, maxPeakR)
                    if max(absL, absR) > prevBest {
                        maxPeakFrame = globalFrame
                    }
                    if absL > maxPeakL { maxPeakL = absL }
                    if absR > maxPeakR { maxPeakR = absR }
                }

                if absL >= 0.9999 {
                    clipRunL += 1
                    if clipRunL == 3 { clippedSamples += 3 }
                    else if clipRunL > 3 { clippedSamples += 1 }
                } else {
                    clipRunL = 0
                }
                if channelCount > 1 {
                    if absR >= 0.9999 {
                        clipRunR += 1
                        if clipRunR == 3 { clippedSamples += 3 }
                        else if clipRunR > 3 { clippedSamples += 1 }
                    } else {
                        clipRunR = 0
                    }
                }

                // 4x inter-sample True Peak estimation via 4-point Catmull-Rom cubic interpolation on high-amplitude swing (> 0.5)
                if absL > 0.5 || prevL1 > 0.5 || abs(prevL1) > 0.5 {
                    let tpSq = estimateTruePeakSq4x(prevL0, prevL1, prevL2, sL)
                    if tpSq > maxTruePeakSq {
                        maxTruePeakSq = tpSq
                        maxTruePeakFrame = max(0, globalFrame - 1)
                    }
                }
                prevL0 = prevL1; prevL1 = prevL2; prevL2 = sL

                if channelCount > 1 {
                    if absR > 0.5 || abs(prevR1) > 0.5 {
                        let tpSq = estimateTruePeakSq4x(prevR0, prevR1, prevR2, sR)
                        if tpSq > maxTruePeakSq {
                            maxTruePeakSq = tpSq
                            maxTruePeakFrame = max(0, globalFrame - 1)
                        }
                    }
                    prevR0 = prevR1; prevR1 = prevR2; prevR2 = sR
                }

                // Silence 10 ms block
                let frameEnergy = 0.5 * Double(sL * sL + sR * sR)
                currentSilenceBlockEnergy += frameEnergy
                currentSilenceBlockCount += 1
                if currentSilenceBlockCount >= silenceBlockFrames {
                    let meanE = currentSilenceBlockEnergy / Double(currentSilenceBlockCount)
                    silenceBlocks.append(meanE < silenceEnergyThreshold)
                    currentSilenceBlockEnergy = 0
                    currentSilenceBlockCount = 0
                }

                // DR 3-second block
                drSumSqL += Double(sL * sL)
                drSumSqR += Double(sR * sR)
                if absL > drPeakL { drPeakL = absL }
                if absR > drPeakR { drPeakR = absR }
                drCurFrames += 1
                if drCurFrames >= drBlockFrames {
                    let rmsL = sqrt(2.0 * drSumSqL / Double(drCurFrames))
                    let rmsR = sqrt(2.0 * drSumSqR / Double(drCurFrames))
                    drBlocksL.append((rms: rmsL, peak: Double(drPeakL)))
                    drBlocksR.append((rms: rmsR, peak: Double(drPeakR)))
                    drSumSqL = 0; drSumSqR = 0; drPeakL = 0; drPeakR = 0; drCurFrames = 0
                }

                // BS.1770 K-Weighted energy for 100 ms sub-block
                let kwL = kFilterL.process(Double(sL))
                let kwR = channelCount > 1 ? kFilterR.process(Double(sR)) : kwL
                lufsCurEnergy += kwL * kwL + (channelCount > 1 ? kwR * kwR : 0)
                lufsCurFrames += 1
                if lufsCurFrames >= lufsSubBlockFrames {
                    lufsSubBlocks.append(lufsCurEnergy / Double(lufsCurFrames))
                    lufsCurEnergy = 0
                    lufsCurFrames = 0
                }

                // Push into 2048-sample STFT ring buffer
                ringL[ringWriteIdx] = sL
                ringR[ringWriteIdx] = sR
                ringWriteIdx = (ringWriteIdx + 1) & (fftSize - 1)
                if ringFilled < fftSize { ringFilled += 1 }

                if ringFilled == fftSize && globalFrame >= nextFftFrame {
                    let windowStartFrame = globalFrame - Int64(fftSize - 1)
                    let col = Int((Double(max(0, windowStartFrame)) / Double(max(1, totalFrames))) * Double(numCols)).clamped(0, numCols - 1)

                    // Unwrap ring buffer in chronological order and apply Hann window
                    let firstPart = fftSize - ringWriteIdx
                    ringL.withUnsafeBufferPointer { srcL in
                        windowedL.withUnsafeMutableBufferPointer { dstL in
                            vDSP_vmul(srcL.baseAddress! + ringWriteIdx, 1, hannWindow, 1, dstL.baseAddress!, 1, vDSP_Length(firstPart))
                            if ringWriteIdx > 0 {
                                vDSP_vmul(srcL.baseAddress!, 1, &hannWindow[firstPart], 1, dstL.baseAddress! + firstPart, 1, vDSP_Length(ringWriteIdx))
                            }
                        }
                    }

                    // Forward Real FFT for Left channel
                    realL.withUnsafeMutableBufferPointer { rPtr in
                        imagL.withUnsafeMutableBufferPointer { iPtr in
                            var splitL = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                            windowedL.withUnsafeBytes { rawBytes in
                                let complexPtr = rawBytes.bindMemory(to: DSPComplex.self).baseAddress!
                                vDSP_ctoz(complexPtr, 2, &splitL, 1, vDSP_Length(halfBins))
                            }
                            vDSP_fft_zrip(fftSetup, &splitL, 1, log2N, FFTDirection(kFFTDirection_Forward))
                            // Zero Nyquist packed into imagp[0] before squared magnitudes
                            let nyq = iPtr[0]
                            iPtr[0] = 0
                            vDSP_zvmags(&splitL, 1, &magSqL, 1, vDSP_Length(halfBins))
                            magSqL[halfBins - 1] = max(magSqL[halfBins - 1], nyq * nyq)
                        }
                    }

                    if channelCount > 1 {
                        ringR.withUnsafeBufferPointer { srcR in
                            windowedR.withUnsafeMutableBufferPointer { dstR in
                                vDSP_vmul(srcR.baseAddress! + ringWriteIdx, 1, hannWindow, 1, dstR.baseAddress!, 1, vDSP_Length(firstPart))
                                if ringWriteIdx > 0 {
                                    vDSP_vmul(srcR.baseAddress!, 1, &hannWindow[firstPart], 1, dstR.baseAddress! + firstPart, 1, vDSP_Length(ringWriteIdx))
                                }
                            }
                        }
                        realR.withUnsafeMutableBufferPointer { rPtr in
                            imagR.withUnsafeMutableBufferPointer { iPtr in
                                var splitR = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                                windowedR.withUnsafeBytes { rawBytes in
                                    let complexPtr = rawBytes.bindMemory(to: DSPComplex.self).baseAddress!
                                    vDSP_ctoz(complexPtr, 2, &splitR, 1, vDSP_Length(halfBins))
                                }
                                vDSP_fft_zrip(fftSetup, &splitR, 1, log2N, FFTDirection(kFFTDirection_Forward))
                                let nyq = iPtr[0]
                                iPtr[0] = 0
                                vDSP_zvmags(&splitR, 1, &magSqR, 1, vDSP_Length(halfBins))
                                magSqR[halfBins - 1] = max(magSqR[halfBins - 1], nyq * nyq)
                            }
                        }
                    } else {
                        magSqR = magSqL
                    }

                    let colOffset = col * halfBins
                    for b in 0..<halfBins {
                        let pL = magSqL[b]
                        let pR = magSqR[b]
                        let pAll = 0.5 * (pL + pR)
                        // Accumulate energy across the column's windows
                        colPowerL[colOffset + b] += pL
                        colPowerR[colOffset + b] += pR
                        colPowerAll[colOffset + b] += pAll
                    }
                    colWindowCounts[col] += 1
                    nextFftFrame += windowStrideFrames
                }
            }

            framesReadTotal += Int64(count)
            progress?(min(0.95, Double(framesReadTotal) / Double(totalFrames)))
        }

        guard framesReadTotal > 0 else { return nil }

        // Finalize any partial silence block
        if currentSilenceBlockCount > 0 {
            let meanE = currentSilenceBlockEnergy / Double(currentSilenceBlockCount)
            silenceBlocks.append(meanE < silenceEnergyThreshold)
        }

        // Convert accumulated column power to dBFS (-120...0) and fill any unvisited columns from nearest neighbor
        var binsAllDb = [Float](repeating: minDb, count: numCols * halfBins)
        var binsLeftDb = [Float](repeating: minDb, count: numCols * halfBins)
        var binsRightDb = [Float](repeating: minDb, count: numCols * halfBins)

        // Band energy accumulators from FFT bins (Parseval band-integrated power per column, Hann ENBW = 1.5)
        let binHz = nyquist / Double(halfBins)
        var subsonicEnergy: Double = 0
        var bassEnergy: Double = 0
        var midEnergy: Double = 0
        var trebleEnergy: Double = 0
        var validColCount = 0

        var lastValidCol: Int?
        for c in 0..<numCols {
            let wCount = colWindowCounts[c]
            let colOffset = c * halfBins
            if wCount > 0 {
                validColCount += 1
                let invW = 1.0 / Float(wCount)
                for b in 0..<halfBins {
                    let pAll = max(1e-12, colPowerAll[colOffset + b] * invW)
                    let pL = max(1e-12, colPowerL[colOffset + b] * invW)
                    let pR = max(1e-12, colPowerR[colOffset + b] * invW)

                    binsAllDb[colOffset + b] = (10.0 * log10f(pAll)).clamped(minDb, maxDb)
                    binsLeftDb[colOffset + b] = (10.0 * log10f(pL)).clamped(minDb, maxDb)
                    binsRightDb[colOffset + b] = (10.0 * log10f(pR)).clamped(minDb, maxDb)

                    let freq = Double(b) * binHz
                    if freq > 2.0 && freq < 20.0 {
                        subsonicEnergy += Double(pAll)
                    } else if freq >= 20.0 && freq < 250.0 {
                        bassEnergy += Double(pAll)
                    } else if freq >= 250.0 && freq < 4_000.0 {
                        midEnergy += Double(pAll)
                    } else if freq >= 4_000.0 && freq <= min(20_000.0, nyquist) {
                        trebleEnergy += Double(pAll)
                    }
                }
                lastValidCol = c
            } else if let prev = lastValidCol {
                let prevOffset = prev * halfBins
                for b in 0..<halfBins {
                    binsAllDb[colOffset + b] = binsAllDb[prevOffset + b]
                    binsLeftDb[colOffset + b] = binsLeftDb[prevOffset + b]
                    binsRightDb[colOffset + b] = binsRightDb[prevOffset + b]
                }
            }
        }

        // Detect Spectral Cutoff (Full band vs transcode cutoff frequency)
        let (spectralCutoffText, isSuspectedTranscode) = detectSpectralCutoff(
            binsAllDb: binsAllDb,
            columns: numCols,
            freqBins: halfBins,
            nyquistHz: nyquist,
            isLossless: isLossless
        )

        // Band energy in dBFS (integrated over each band, normalized by column count and Hann ENBW = 1.5)
        let normCols = max(1.0, Double(validColCount) * 1.5)
        let subsonicDb = 10.0 * log10(max(1e-12, subsonicEnergy / normCols))
        let bassDb = 10.0 * log10(max(1e-12, bassEnergy / normCols))
        let midDb = 10.0 * log10(max(1e-12, midEnergy / normCols))
        let trebleDb = 10.0 * log10(max(1e-12, trebleEnergy / normCols))

        // Stereo correlation, balance & Side/Mid
        let stereoCorrelation: Double?
        let balanceText: String?
        let sideMidDb: Double?

        if channelCount > 1 {
            let denom = sqrt(sumSqL * sumSqR)
            stereoCorrelation = denom > 1e-12 ? (sumLR / denom).clamped(-1.0, 1.0) : 1.0
            if sumSqL > 1e-12 && sumSqR > 1e-12 {
                let balDb = 10.0 * log10(sumSqL / sumSqR)
                if abs(balDb) < 0.01 {
                    balanceText = "Center 0.00 dB"
                } else if balDb > 0 {
                    balanceText = String(format: "L +%.2f dB", balDb)
                } else {
                    balanceText = String(format: "R +%.2f dB", abs(balDb))
                }
            } else {
                balanceText = "Center 0.00 dB"
            }
            if sumMidSq > 1e-12 {
                sideMidDb = 10.0 * log10(max(1e-12, sumSideSq / sumMidSq))
            } else {
                sideMidDb = nil
            }
        } else {
            stereoCorrelation = nil
            balanceText = nil
            sideMidDb = nil
        }

        // Silence & internal gaps
        let blockSec = Double(silenceBlockFrames) / sampleRate
        var leadingSilentBlocks = 0
        while leadingSilentBlocks < silenceBlocks.count && silenceBlocks[leadingSilentBlocks] {
            leadingSilentBlocks += 1
        }
        var trailingSilentBlocks = 0
        var backIdx = silenceBlocks.count - 1
        while backIdx >= leadingSilentBlocks && silenceBlocks[backIdx] {
            trailingSilentBlocks += 1
            backIdx -= 1
        }
        var internalGapCount = 0
        var longestGapBlocks = 0
        var currentGapRun = 0
        if backIdx > leadingSilentBlocks {
            for idx in leadingSilentBlocks...backIdx {
                if silenceBlocks[idx] {
                    currentGapRun += 1
                } else {
                    // Count internal gaps >= 200 ms (20 blocks)
                    if currentGapRun >= 20 {
                        internalGapCount += 1
                        longestGapBlocks = max(longestGapBlocks, currentGapRun)
                    }
                    currentGapRun = 0
                }
            }
            if currentGapRun >= 20 {
                internalGapCount += 1
                longestGapBlocks = max(longestGapBlocks, currentGapRun)
            }
        }
        let leadingSilenceSeconds = Double(leadingSilentBlocks) * blockSec
        let trailingSilenceSeconds = Double(trailingSilentBlocks) * blockSec
        let internalGapsText = internalGapCount == 0
            ? "None"
            : String(format: "%d (max %.2f s)", internalGapCount, Double(longestGapBlocks) * blockSec)

        // Peak, True Peak, DC Offset, RMS, DR
        let overallPeak = Double(max(maxPeakL, maxPeakR))
        let peakDbfs = overallPeak > 1e-12 ? 20.0 * log10(overallPeak) : -120.0
        let peakTimeSeconds = Double(maxPeakFrame) / sampleRate

        let overallTruePeak = max(overallPeak, sqrt(Double(maxTruePeakSq)))
        let truePeakDbtp = overallTruePeak > 1e-12 ? 20.0 * log10(overallTruePeak) : -120.0
        let truePeakTimeSeconds = Double(maxTruePeakFrame) / sampleRate

        let meanDc = channelCount > 1
            ? ((dcSumL + dcSumR) / (2.0 * Double(framesReadTotal)))
            : (dcSumL / Double(framesReadTotal))
        let dcOffsetPercent = meanDc * 100.0

        let meanSqTotal = channelCount > 1
            ? ((sumSqL + sumSqR) / (2.0 * Double(framesReadTotal)))
            : (sumSqL / Double(framesReadTotal))
        let rmsDbfs = meanSqTotal > 1e-12 ? 10.0 * log10(meanSqTotal) : -120.0

        let rmsLDbfs = sumSqL > 1e-12 ? 10.0 * log10(sumSqL / Double(framesReadTotal)) : -120.0
        let rmsRDbfs = sumSqR > 1e-12 ? 10.0 * log10(sumSqR / Double(framesReadTotal)) : -120.0
        let peakLDbfs = maxPeakL > 1e-12 ? 20.0 * log10(Double(maxPeakL)) : -120.0
        let peakRDbfs = maxPeakR > 1e-12 ? 20.0 * log10(Double(maxPeakR)) : -120.0

        let drL = computeChannelDR(blocks: drBlocksL, fallbackCrest: peakLDbfs - rmsLDbfs)
        let drR = computeChannelDR(blocks: drBlocksR, fallbackCrest: peakRDbfs - rmsRDbfs)
        let overallDR = channelCount > 1 ? Int(((Double(drL) + Double(drR)) * 0.5).rounded()) : drL

        var perChannel: [ChannelDynamicsSummary] = []
        if channelCount > 1 {
            perChannel.append(ChannelDynamicsSummary(
                label: "L",
                peakDbfs: peakLDbfs,
                rmsDbfs: rmsLDbfs,
                crestDb: max(0, peakLDbfs - rmsLDbfs),
                drValue: drL
            ))
            perChannel.append(ChannelDynamicsSummary(
                label: "R",
                peakDbfs: peakRDbfs,
                rmsDbfs: rmsRDbfs,
                crestDb: max(0, peakRDbfs - rmsRDbfs),
                drValue: drR
            ))
        } else {
            perChannel.append(ChannelDynamicsSummary(
                label: "Mono",
                peakDbfs: peakLDbfs,
                rmsDbfs: rmsLDbfs,
                crestDb: max(0, peakLDbfs - rmsLDbfs),
                drValue: drL
            ))
        }

        // ITU-R BS.1770-4 / EBU R128 Loudness from 100 ms K-weighted sub-blocks
        let loudnessMetrics = computeEbuR128Loudness(subBlocks: lufsSubBlocks, fallbackRmsDbfs: rmsDbfs)
        let plrDb = truePeakDbtp - loudnessMetrics.integratedLufs
        // ReplayGain 2.0 reference target is -18.0 LUFS
        let suggestedTrackGainDb = -18.0 - loudnessMetrics.integratedLufs
        let headroomDb = -truePeakDbtp
        let afterSuggestedGainDbtp = truePeakDbtp + suggestedTrackGainDb

        progress?(1.0)

        return AudioAnalysisResult(
            relativePath: song.path,
            codecSummary: codecSummary,
            isLossless: isLossless,
            sampleRateHz: Int(sampleRate.rounded()),
            nyquistHz: nyquist,
            spectralCutoffText: spectralCutoffText,
            isSuspectedTranscode: isSuspectedTranscode,
            bitDepthText: bitDepthText,
            decodedFormatText: decodedFormatText,
            bitrateKbps: bitrateKbps,
            channelsText: channelsText,
            channelCount: channelCount,
            stereoCorrelation: stereoCorrelation,
            balanceText: balanceText,
            sideMidDb: sideMidDb,
            durationSeconds: durationSeconds,
            fileSizeBytes: fileSizeBytes,
            totalSamples: framesReadTotal,
            leadingSilenceSeconds: leadingSilenceSeconds,
            trailingSilenceSeconds: trailingSilenceSeconds,
            internalGapsText: internalGapsText,
            columns: numCols,
            freqBins: halfBins,
            binsAllDb: binsAllDb,
            binsLeftDb: binsLeftDb,
            binsRightDb: binsRightDb,
            bassDb: bassDb,
            midDb: midDb,
            trebleDb: trebleDb,
            subsonicDb: subsonicDb,
            peakDbfs: peakDbfs,
            peakTimeSeconds: peakTimeSeconds,
            truePeakDbtp: truePeakDbtp,
            truePeakTimeSeconds: truePeakTimeSeconds,
            dcOffsetPercent: dcOffsetPercent,
            rmsDbfs: rmsDbfs,
            dynamicRangeDR: overallDR,
            perChannel: perChannel,
            integratedLufs: loudnessMetrics.integratedLufs,
            loudnessRangeLu: loudnessMetrics.lraLu,
            plrDb: plrDb,
            maxMomentaryLufs: loudnessMetrics.maxMomentaryLufs,
            maxMomentaryTimeSeconds: loudnessMetrics.maxMomentaryTimeSec,
            maxShortTermLufs: loudnessMetrics.maxShortTermLufs,
            maxShortTermTimeSeconds: loudnessMetrics.maxShortTermTimeSec,
            suggestedTrackGainDb: suggestedTrackGainDb,
            tagTrackGainDb: nil,
            headroomDb: headroomDb,
            afterSuggestedGainDbtp: afterSuggestedGainDbtp,
            afterTagGainDbtp: nil,
            clippedSamplesCount: clippedSamples
        )
    }

    // MARK: - Helpers (True Peak, Spectral Cutoff, DR Meter, ITU-R BS.1770-4 K-Weighting)

    /// 4x oversampled inter-sample peak squared using 4-point Catmull-Rom cubic interpolation between y1 and y2.
    @inline(__always)
    private static func estimateTruePeakSq4x(_ y0: Float, _ y1: Float, _ y2: Float, _ y3: Float) -> Float {
        var best = max(y1 * y1, y2 * y2)
        let a0 = -0.5 * y0 + 1.5 * y1 - 1.5 * y2 + 0.5 * y3
        let a1 = y0 - 2.5 * y1 + 2.0 * y2 - 0.5 * y3
        let a2 = -0.5 * y0 + 0.5 * y2
        let a3 = y1
        for t in [Float(0.25), Float(0.50), Float(0.75)] {
            let v = ((a0 * t + a1) * t + a2) * t + a3
            let sq = v * v
            if sq > best { best = sq }
        }
        return best
    }

    /// Detects brickwall spectral cutoff (e.g. 16 kHz MP3 transcode vs Full band lossless).
    private static func detectSpectralCutoff(
        binsAllDb: [Float],
        columns: Int,
        freqBins: Int,
        nyquistHz: Double,
        isLossless: Bool
    ) -> (text: String, suspectedTranscode: Bool) {
        guard columns > 4, freqBins >= 128, nyquistHz >= 8_000 else {
            return ("Full band", false)
        }
        let binHz = nyquistHz / Double(freqBins)

        // Compute 90th-percentile energy per frequency bin across active columns
        var binProfile = [Float](repeating: minDb, count: freqBins)
        var colValues = [Float](repeating: minDb, count: columns)
        let p90Index = min(columns - 1, max(0, Int(Double(columns) * 0.90)))

        for b in 1..<freqBins {
            for c in 0..<columns {
                colValues[c] = binsAllDb[c * freqBins + b]
            }
            colValues.sort()
            binProfile[b] = colValues[p90Index]
        }

        // Reference midrange energy (1 kHz – 7 kHz)
        let midStartBin = max(1, Int((1_000.0 / binHz).rounded()))
        let midEndBin = min(freqBins - 1, max(midStartBin + 1, Int((7_000.0 / binHz).rounded())))
        let midSlice = Array(binProfile[midStartBin...midEndBin]).sorted()
        let midRefDb = midSlice[midSlice.count / 2]
        guard midRefDb > -85.0 else { return ("Full band", false) }

        // Active presence threshold: above -90 dBFS and within 54 dB of midrange body
        let presenceThreshold = max(Float(-90.0), midRefDb - 54.0)

        // Scan downward from 96% of Nyquist (skipping steep DAC/ADC anti-aliasing rolloff right at Nyquist)
        let startScanBin = min(freqBins - 3, Int(Double(freqBins) * 0.96))
        let minScanBin = max(4, Int((8_000.0 / binHz).rounded()))
        var cutoffBin = startScanBin

        for b in stride(from: startScanBin, through: minScanBin, by: -1) {
            if binProfile[b] >= presenceThreshold && binProfile[b - 1] >= presenceThreshold - 3.0 {
                cutoffBin = b
                break
            }
        }

        let cutoffHz = Double(cutoffBin) * binHz
        if cutoffHz >= min(20_400.0, nyquistHz * 0.92) {
            return ("Full band", false)
        }
        let cutoffKhz = cutoffHz / 1000.0
        let suspected = isLossless && cutoffHz < min(19_800.0, nyquistHz * 0.88)
        return (String(format: "%.1f kHz", cutoffKhz), suspected)
    }

    /// Official Pleasurize Music DR Meter calculation from 3-second blocks.
    private static func computeChannelDR(blocks: [(rms: Double, peak: Double)], fallbackCrest: Double) -> Int {
        guard blocks.count >= 2 else {
            return Int(max(1.0, min(30.0, fallbackCrest - 3.0)).rounded())
        }
        let sortedRms = blocks.map(\.rms).sorted(by: >)
        let topCount = max(1, Int(ceil(Double(sortedRms.count) * 0.20)))
        var sumSq: Double = 0
        for i in 0..<topCount {
            sumSq += sortedRms[i] * sortedRms[i]
        }
        let top20Rms = sqrt(sumSq / Double(topCount))
        let sortedPeaks = blocks.map(\.peak).sorted(by: >)
        let refPeak = sortedPeaks.count >= 2 ? sortedPeaks[1] : sortedPeaks[0]
        guard top20Rms > 1e-9, refPeak > top20Rms else {
            return Int(max(1.0, min(30.0, fallbackCrest - 3.0)).rounded())
        }
        let dr = 20.0 * log10(refPeak / top20Rms)
        return Int(dr.rounded()).clamped(1, 40)
    }

    /// ITU-R BS.1770-4 / EBU R128 gated integrated loudness, LRA, Momentary (400 ms) and Short-Term (3 s).
    private static func computeEbuR128Loudness(
        subBlocks: [Double],
        fallbackRmsDbfs: Double
    ) -> (integratedLufs: Double, lraLu: Double, maxMomentaryLufs: Double, maxMomentaryTimeSec: Double, maxShortTermLufs: Double, maxShortTermTimeSec: Double) {
        guard subBlocks.count >= 4 else {
            return (fallbackRmsDbfs, 0.0, fallbackRmsDbfs, 0.0, fallbackRmsDbfs, 0.0)
        }

        // 1. Momentary loudness windows (400 ms = 4 consecutive 100 ms sub-blocks, hop = 100 ms)
        var momentaryEnergies = [Double]()
        momentaryEnergies.reserveCapacity(subBlocks.count)
        var maxMomEnergy: Double = 0
        var maxMomIdx = 0

        for i in 0...(subBlocks.count - 4) {
            let e = 0.25 * (subBlocks[i] + subBlocks[i + 1] + subBlocks[i + 2] + subBlocks[i + 3])
            momentaryEnergies.append(e)
            if e > maxMomEnergy {
                maxMomEnergy = e
                maxMomIdx = i
            }
        }

        // 2. Short-term loudness windows (3.0 s = 30 consecutive 100 ms sub-blocks, hop = 100 ms)
        var shortTermEnergies = [Double]()
        var maxStEnergy: Double = maxMomEnergy
        var maxStIdx = maxMomIdx

        if subBlocks.count >= 30 {
            var rollingSum = subBlocks[0..<30].reduce(0, +)
            shortTermEnergies.reserveCapacity(subBlocks.count - 29)
            for i in 0...(subBlocks.count - 30) {
                if i > 0 {
                    rollingSum += subBlocks[i + 29] - subBlocks[i - 1]
                }
                let e = max(0, rollingSum / 30.0)
                shortTermEnergies.append(e)
                if e > maxStEnergy {
                    maxStEnergy = e
                    maxStIdx = i
                }
            }
        } else {
            shortTermEnergies = momentaryEnergies
        }

        // 3. Integrated Loudness with BS.1770-4 absolute gate (-70 LUFS) and relative gate (-10 LU)
        // L = -0.691 + 10 * log10(z)  =>  z_abs = 10^((-70 + 0.691) / 10)
        let absGateEnergy = pow(10.0, (-70.0 + 0.691) / 10.0)
        let absPassed = momentaryEnergies.filter { $0 > absGateEnergy }
        let integratedLufs: Double
        if !absPassed.isEmpty {
            let meanAbs = absPassed.reduce(0, +) / Double(absPassed.count)
            let relGateEnergy = meanAbs * 0.1 // -10 LU
            let relPassed = absPassed.filter { $0 > relGateEnergy }
            let finalMean = relPassed.isEmpty ? meanAbs : (relPassed.reduce(0, +) / Double(relPassed.count))
            integratedLufs = -0.691 + 10.0 * log10(max(1e-12, finalMean))
        } else {
            integratedLufs = fallbackRmsDbfs
        }

        // 4. Loudness Range (LRA, EBU Tech 3342: 10th to 95th percentile of gated 3s short-term blocks)
        let lraAbsPassed = shortTermEnergies.filter { $0 > absGateEnergy }
        var lraLu = 0.0
        if lraAbsPassed.count >= 4 {
            let meanSt = lraAbsPassed.reduce(0, +) / Double(lraAbsPassed.count)
            let relStGate = meanSt * 0.01 // -20 LU relative gate for LRA
            let lraRelPassed = lraAbsPassed.filter { $0 > relStGate }.sorted()
            if lraRelPassed.count >= 2 {
                let p10 = lraRelPassed[Int(Double(lraRelPassed.count - 1) * 0.10)]
                let p95 = lraRelPassed[Int(Double(lraRelPassed.count - 1) * 0.95)]
                let l10 = -0.691 + 10.0 * log10(max(1e-12, p10))
                let l95 = -0.691 + 10.0 * log10(max(1e-12, p95))
                lraLu = max(0.0, l95 - l10)
            }
        }

        let maxMomentaryLufs = maxMomEnergy > 1e-12 ? (-0.691 + 10.0 * log10(maxMomEnergy)) : -120.0
        let maxShortTermLufs = maxStEnergy > 1e-12 ? (-0.691 + 10.0 * log10(maxStEnergy)) : -120.0

        return (
            integratedLufs: integratedLufs,
            lraLu: lraLu,
            maxMomentaryLufs: maxMomentaryLufs,
            maxMomentaryTimeSec: Double(maxMomIdx) * 0.100,
            maxShortTermLufs: maxShortTermLufs,
            maxShortTermTimeSec: Double(maxStIdx) * 0.100
        )
    }
}

/// Two-stage ITU-R BS.1770-4 K-Weighting IIR filter (Stage 1 pre-filter shelf + Stage 2 RLB high-pass),
/// computed for any sample rate via bilinear transform of the standard analog prototypes.
private struct KWeightFilter {
    // Stage 1 (high shelf)
    private let b1_0: Double, b1_1: Double, b1_2: Double
    private let a1_1: Double, a1_2: Double
    private var z1_1: Double = 0, z1_2: Double = 0

    // Stage 2 (RLB high-pass)
    private let b2_0: Double, b2_1: Double, b2_2: Double
    private let a2_1: Double, a2_2: Double
    private var z2_1: Double = 0, z2_2: Double = 0

    init(sampleRate: Double) {
        let fs = max(8_000.0, sampleRate)

        // Stage 1: Acoustic head-sphere shelving filter (f0 = 1681.974450955533 Hz, G = +3.999843853973347 dB, Q = 0.7071752369554196)
        let f0_1 = 1681.974450955533
        let gDb = 3.999843853973347
        let q1 = 0.7071752369554196
        let k1 = tan(.pi * f0_1 / fs)
        let vh = pow(10.0, gDb / 20.0)
        let vb = pow(vh, 0.4996667741545416)
        let a0_1 = 1.0 + k1 / q1 + k1 * k1
        b1_0 = (vh + vb * k1 / q1 + k1 * k1) / a0_1
        b1_1 = 2.0 * (k1 * k1 - vh) / a0_1
        b1_2 = (vh - vb * k1 / q1 + k1 * k1) / a0_1
        a1_1 = 2.0 * (k1 * k1 - 1.0) / a0_1
        a1_2 = (1.0 - k1 / q1 + k1 * k1) / a0_1

        // Stage 2: RLB weighting high-pass filter (f0 = 38.13547087602444 Hz, Q = 0.5003270373238773)
        let f0_2 = 38.13547087602444
        let q2 = 0.5003270373238773
        let k2 = tan(.pi * f0_2 / fs)
        let a0_2 = 1.0 + k2 / q2 + k2 * k2
        b2_0 = 1.0 / a0_2
        b2_1 = -2.0 / a0_2
        b2_2 = 1.0 / a0_2
        a2_1 = 2.0 * (k2 * k2 - 1.0) / a0_2
        a2_2 = (1.0 - k2 / q2 + k2 * k2) / a0_2
    }

    @inline(__always)
    mutating func process(_ x: Double) -> Double {
        // Direct Form II Transposed — Stage 1
        let y1 = b1_0 * x + z1_1
        z1_1 = b1_1 * x - a1_1 * y1 + z1_2
        z1_2 = b1_2 * x - a1_2 * y1

        // Direct Form II Transposed — Stage 2
        let y2 = b2_0 * y1 + z2_1
        z2_1 = b2_1 * y1 - a2_1 * y2 + z2_2
        z2_2 = b2_2 * y1 - a2_2 * y2
        return y2
    }
}

/// Asynchronous cache for Spek audio analysis so reopening the sheet for the current song is instant.
actor SpekAudioAnalysisStore {
    static let shared = SpekAudioAnalysisStore()

    private struct CacheKey: Hashable {
        let url: URL
        let fileSize: Int64
        let dateModified: Int64
    }

    private var cache: [CacheKey: AudioAnalysisResult] = [:]

    func analyze(song: Song, progress: (@Sendable (Double) -> Void)? = nil) async -> AudioAnalysisResult? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: song.url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? song.fileSize
        let modified = (attrs?[.modificationDate] as? Date).map { Int64($0.timeIntervalSince1970 * 1000) } ?? song.dateModified
        let key = CacheKey(url: song.url, fileSize: size, dateModified: modified)

        if let cached = cache[key] {
            progress?(1.0)
            return cached
        }

        let worker = Task.detached(priority: .userInitiated) {
            SpekAudioAnalyzer.analyze(song: song, progress: progress)
        }
        let result = await withTaskCancellationHandler(
            operation: { await worker.value },
            onCancel: { worker.cancel() }
        )
        if !Task.isCancelled, let result {
            if cache.count >= 6 { cache.removeAll(keepingCapacity: true) }
            cache[key] = result
        }
        return result
    }
}
