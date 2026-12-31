import AppKit
import AVFoundation
import WebKit

/// Draws a page an agent wrote as a picture, and puts pictures together as a video (spec section 58). The page is not
/// trusted: it is drawn in a web view nobody sees, in a session of its own that keeps nothing, with JavaScript off and
/// every request to the network or to a file refused. The page is its own HTML, CSS and SVG, with this Mac's fonts.
@MainActor
protocol ChatRendering: AnyObject {
    /// The page as a PNG of exactly `width` × `height` pixels.
    func picture(_ html: String, width: Int, height: Int) async throws -> Data
    /// The pictures as an MP4: each for its seconds, with a slow zoom, one fading into the next.
    /// With `sound` it gets a sound track; `sound` in the answer says whether it has one.
    func video(_ stills: [Data], seconds: [Double], width: Int, height: Int, sound: VideoSound?) async throws -> (data: Data, sound: Bool)
}

@MainActor
final class PageRenderer: NSObject, ChatRendering, WKNavigationDelegate {
    static let shared = PageRenderer()
    static let drawSeconds = 20.0

    /// Nothing but inline styles and pictures that are already in the page.
    static let rules = "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; media-src data:"
    /// Every load is refused; a `data:` picture in the page is not a load.
    private static let blockAll = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]"#

    private var blocker: WKContentRuleList?
    private var loaded: [ObjectIdentifier: CheckedContinuation<Bool, Never>] = [:]
    /// One drawing at a time: each takes a view of its own.
    private var last: Task<Void, Never>?

    /// The page with the rules in front of everything else in it: they hold for all that follows.
    static func guarded(_ html: String) -> String {
        let meta = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(rules)\">"
        guard let doctype = html.range(of: #"^\s*<!doctype[^>]*>"#, options: [.regularExpression, .caseInsensitive]) else { return meta + html }
        return String(html[..<doctype.upperBound]) + meta + String(html[doctype.upperBound...])
    }

    private func rulesList() async -> WKContentRuleList? {
        if let blocker { return blocker }
        blocker = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "lahlah-render", encodedContentRuleList: Self.blockAll)
        return blocker
    }

    func picture(_ html: String, width: Int, height: Int) async throws -> Data {
        let before = last
        let work = Task { @MainActor () throws -> Data in
            await before?.value
            return try await self.draw(html, width: width, height: height)
        }
        last = Task { _ = try? await work.value }
        return try await work.value
    }

    private func draw(_ html: String, width: Int, height: Int) async throws -> Data {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.suppressesIncrementalRendering = true
        // Without the list nothing is drawn: the page must not reach the network.
        guard let list = await rulesList() else { throw WFFileProblem(WFOutputs.notDrawn) }
        configuration.userContentController.add(list)
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        let view = WKWebView(frame: frame, configuration: configuration)
        view.navigationDelegate = self
        view.setValue(false, forKey: "drawsBackground")
        // A window that is never shown: a view in no window is not always painted.
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer {
            view.navigationDelegate = nil
            view.stopLoading()
            loaded[ObjectIdentifier(view)] = nil
            window.contentView = nil
        }
        let late = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.drawSeconds))
            if !Task.isCancelled { self?.finish(view, false) }
        }
        defer { late.cancel() }
        let ok = await withCheckedContinuation { waiting in
            loaded[ObjectIdentifier(view)] = waiting
            view.loadHTMLString(Self.guarded(html), baseURL: URL(string: "about:blank"))
        }
        guard ok else { throw WFFileProblem(WFOutputs.notDrawn) }
        let shot = WKSnapshotConfiguration()
        shot.rect = frame
        shot.snapshotWidth = NSNumber(value: width)
        shot.afterScreenUpdates = true
        for attempt in 0..<5 {
            try? await Task.sleep(for: .milliseconds(attempt == 0 ? 120 : 300))
            guard let image = try? await view.takeSnapshot(configuration: shot), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), cg.width > 0 else { continue }
            guard let png = Self.png(cg, width: width, height: height) else { break }
            return png
        }
        throw WFFileProblem(WFOutputs.notDrawn)
    }

    /// Exactly that many pixels, on a Retina screen too. A page without a background is white.
    static func png(_ image: CGImage, width: Int, height: Int) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let made = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, made, nil)
        return CGImageDestinationFinalize(target) ? data as Data : nil
    }

    private func finish(_ view: WKWebView, _ ok: Bool) {
        loaded.removeValue(forKey: ObjectIdentifier(view))?.resume(returning: ok)
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { Task { @MainActor in self.finish(webView, true) } }
    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { Task { @MainActor in self.finish(webView, false) } }
    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { Task { @MainActor in self.finish(webView, false) } }
    nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { Task { @MainActor in self.finish(webView, false) } }

    /// Only the page itself: a link, a redirect or a frame goes nowhere.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let own = action.request.url?.absoluteString == "about:blank" && action.targetFrame?.isMainFrame == true && action.navigationType == .other
        decisionHandler(own ? .allow : .cancel)
    }

    func video(_ stills: [Data], seconds: [Double], width: Int, height: Int, sound: VideoSound?) async throws -> (data: Data, sound: Bool) {
        let before = last
        let work = Task { @MainActor () throws -> (data: Data, sound: Bool) in
            await before?.value
            return try await Task.detached { try await VideoMaker.make(stills, seconds: seconds, width: width, height: height, sound: sound) }.value
        }
        last = Task { _ = try? await work.value }
        return try await work.value
    }
}

/// Sound for a film: interleaved samples from -1 to 1. A film without it has no sound track.
struct VideoSound: Sendable {
    var rate: Double = WFSound.rate
    var channels = 2
    var samples: [Float]

    init(rate: Double = WFSound.rate, channels: Int = 2, samples: [Float]) { (self.rate, self.channels, self.samples) = (rate, channels, samples) }
    /// One channel as two, left and right the same.
    init(mono: [Float]) {
        var both = [Float](repeating: 0, count: mono.count * 2)
        for (i, x) in mono.enumerated() { both[2 * i] = x; both[2 * i + 1] = x }
        self.init(samples: both)
    }
}

/// This Mac's own voice says words into samples (spec section 58): nothing goes to the web and no key is needed.
@MainActor
enum Speaker {
    static let limit = 60.0
    private final class Session {
        let voice = AVSpeechSynthesizer()
        var samples: [Float] = [], rate = 0.0, done: CheckedContinuation<Void, Never>?
        func finish() { done?.resume(); done = nil }
    }

    static func say(_ words: String) async throws -> WFSound.Wav {
        let session = Session(), utterance = AVSpeechUtterance(string: words)
        let late = Task { @MainActor in
            try? await Task.sleep(for: .seconds(limit))
            if !Task.isCancelled { session.voice.stopSpeaking(at: .immediate); session.finish() }
        }
        defer { late.cancel() }
        await withCheckedContinuation { (waiting: CheckedContinuation<Void, Never>) in
            session.done = waiting
            session.voice.write(utterance) { buffer in
                let heard = (buffer as? AVAudioPCMBuffer).map(Speaker.mono)
                Task { @MainActor in
                    // The last buffer is empty: the words are said.
                    guard let heard, !heard.samples.isEmpty else { session.finish(); return }
                    session.rate = heard.rate
                    session.samples += heard.samples
                }
            }
        }
        guard session.rate > 0, !session.samples.isEmpty else { throw WFFileProblem("This Mac could not say the words.") }
        return WFSound.Wav(rate: session.rate, samples: session.samples)
    }

    /// A buffer of any usual kind as one channel from -1 to 1.
    nonisolated private static func mono(_ buffer: AVAudioPCMBuffer) -> (rate: Double, samples: [Float]) {
        let frames = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        guard frames > 0, channels > 0 else { return (buffer.format.sampleRate, []) }
        var out = [Float](repeating: 0, count: frames)
        if let data = buffer.floatChannelData {
            for c in 0..<channels { for i in 0..<frames { out[i] += buffer.format.isInterleaved ? data[0][i * channels + c] : data[c][i] } }
        } else if let data = buffer.int16ChannelData {
            for c in 0..<channels { for i in 0..<frames { out[i] += Float(buffer.format.isInterleaved ? data[0][i * channels + c] : data[c][i]) / 32_768 } }
        } else if let data = buffer.int32ChannelData {
            for c in 0..<channels { for i in 0..<frames { out[i] += Float(buffer.format.isInterleaved ? data[0][i * channels + c] : data[c][i]) / 2_147_483_648 } }
        } else { return (buffer.format.sampleRate, []) }
        if channels > 1 { for i in 0..<frames { out[i] /= Float(channels) } }
        return (buffer.format.sampleRate, out)
    }
}

/// Puts still pictures together as an H.264 film (spec section 58): each picture of the film is drawn and encoded as it
/// is drawn, so a 90 second video does not take 90 seconds.
enum VideoMaker {
    static let tooSlow = "The video took too long to make. Use fewer or shorter scenes."
    static let failed = "The video could not be made on this computer."

    static func make(_ stills: [Data], seconds: [Double], width: Int, height: Int, sound: VideoSound? = nil) async throws -> (data: Data, sound: Bool) {
        let pictures = try stills.map { data -> CGImage in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw WFFileProblem(failed) }
            return image
        }
        guard !pictures.isEmpty, pictures.count == seconds.count, width > 0, height > 0 else { throw WFFileProblem(failed) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lahlah-video-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: file) }
        guard let writer = try? AVAssetWriter(outputURL: file, fileType: .mp4) else { throw WFFileProblem(WFOutputs.noVideo) }
        writer.shouldOptimizeForNetworkUse = true
        let fps = WFOutputs.fps
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: WFOutputs.videoBitrate(width, height), AVVideoMaxKeyFrameIntervalKey: 2 * fps,
                                              AVVideoExpectedSourceFrameRateKey: fps, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel] as [String: Any],
        ]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw WFFileProblem(WFOutputs.noVideo) }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true, kCVPixelBufferCGImageCompatibilityKey as String: true,
        ])
        guard writer.canAdd(input) else { throw WFFileProblem(WFOutputs.noVideo) }
        writer.add(input)
        let total = WFOutputs.frameCount(seconds)
        // The sound goes in beside the pictures, a tenth of a second at a time: a writer with two tracks waits for both.
        var voice: AVAssetWriterInput?, heard = 0, ended = false
        let frames = sound.map { min($0.samples.count / max(1, $0.channels), Int(Double(total) / Double(fps) * $0.rate)) } ?? 0
        if let sound, frames > 0, sound.channels > 0 {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sound.rate, AVNumberOfChannelsKey: sound.channels, AVEncoderBitRateKey: 128_000])
            audio.expectsMediaDataInRealTime = false
            if writer.canAdd(audio) {
                writer.add(audio)
                voice = audio
            }
        }
        /// Gives the writer the sound up to `until` seconds, as far as it takes it now.
        func feed(until: Double) {
            guard let voice, let sound, !ended else { return }
            let step = Int(sound.rate / 10)
            while heard < frames, Double(heard) / sound.rate <= until, voice.isReadyForMoreMediaData {
                let count = min(step, frames - heard)
                guard let buffer = pcm(sound, from: heard, count: count), voice.append(buffer) else { heard = frames; break }
                heard += count
            }
            // The sound is all there: said at once, or the writer holds the pictures back and waits for more of it.
            if heard >= frames {
                voice.markAsFinished()
                ended = true
            }
        }
        guard writer.startWriting() else { throw WFFileProblem(WFOutputs.noVideo) }
        writer.startSession(atSourceTime: .zero)

        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let started = Date(), limit = 600.0
        for i in 0..<total {
            while !input.isReadyForMoreMediaData {
                // The encoder is slower than the drawing: wait for it, so the pictures do not pile up in memory.
                guard writer.status == .writing else { throw WFFileProblem(failed) }
                guard Date().timeIntervalSince(started) < limit else { writer.cancelWriting(); throw WFFileProblem(tooSlow) }
                feed(until: Double(i) / Double(fps) + 1)
                try await Task.sleep(for: .milliseconds(4))
            }
            feed(until: Double(i) / Double(fps) + 0.5)
            try Task.checkCancellation()
            guard let pool = adaptor.pixelBufferPool else { throw WFFileProblem(failed) }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            guard let buffer = made else { throw WFFileProblem(failed) }
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            if let context {
                context.interpolationQuality = .high
                let at = WFOutputs.frameAt(seconds, i)
                func draw(_ scene: Int, _ zoom: Double, _ alpha: Double) {
                    let w = Double(width) * zoom, h = Double(height) * zoom
                    context.setAlpha(alpha)
                    context.draw(pictures[scene], in: CGRect(x: (Double(width) - w) / 2, y: (Double(height) - h) / 2, width: w, height: h))
                }
                draw(at.a, at.zoomA, 1)
                if let b = at.b, at.mix > 0 { draw(b, at.zoomB, at.mix) }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard context != nil, adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps))) else { throw WFFileProblem(failed) }
        }
        input.markAsFinished()
        while voice != nil, !ended, writer.status == .writing {
            guard Date().timeIntervalSince(started) < limit else { writer.cancelWriting(); throw WFFileProblem(tooSlow) }
            feed(until: .infinity)
            if !ended { try await Task.sleep(for: .milliseconds(4)) }
        }
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(total), timescale: CMTimeScale(fps)))
        await writer.finishWriting()
        guard writer.status == .completed, let data = try? Data(contentsOf: file), !data.isEmpty else { throw WFFileProblem(failed) }
        return (data, voice != nil)
    }

    /// A part of the sound as a buffer of 32-bit samples, at its own time in the film.
    private static func pcm(_ sound: VideoSound, from: Int, count: Int) -> CMSampleBuffer? {
        guard count > 0, sound.channels > 0, (from + count) * sound.channels <= sound.samples.count else { return nil }
        let bytes = count * sound.channels * MemoryLayout<Float>.size
        var format = AudioStreamBasicDescription(mSampleRate: sound.rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                 mBytesPerPacket: UInt32(sound.channels * 4), mFramesPerPacket: 1, mBytesPerFrame: UInt32(sound.channels * 4),
                                                 mChannelsPerFrame: UInt32(sound.channels), mBitsPerChannel: 32, mReserved: 0)
        var description: CMAudioFormatDescription?, block: CMBlockBuffer?, buffer: CMSampleBuffer?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &format, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &description) == noErr, let description,
              CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block) == noErr, let block,
              sound.samples.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress! + from * sound.channels * MemoryLayout<Float>.size, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }) == noErr,
              CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: description, sampleCount: count,
                                                                   presentationTimeStamp: CMTime(value: CMTimeValue(from), timescale: CMTimeScale(sound.rate)), packetDescriptions: nil, sampleBufferOut: &buffer) == noErr else { return nil }
        return buffer
    }
}
