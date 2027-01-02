import AVFoundation
import UIKit
import VideoToolbox

/// H.264 from the PC to the phone's screen, each picture as soon as it is there.
final class Player {
    let layer = AVSampleBufferDisplayLayer()
    /// On the main thread.
    var onCursor: (CursorPlace) -> Void = { _ in }
    var onShape: () -> Void = {}
    /// The PC says a shape once, and maybe while another page is shown: kept here, so the pointer is never without one.
    private(set) var shapes: [Int: (CGImage, CGPoint)] = [:], place = CursorPlace()
    private var order: [Int] = []
    private let work = DispatchQueue(label: "decode", qos: .userInteractive)
    private var session: VTDecompressionSession?, format: CMVideoFormatDescription?, sps: [UInt8] = [], pps: [UInt8] = []
    private weak var link: Link?
    /// Once after each start: there is something to see now. On the main thread.
    var onFirst: () -> Void = {}
    private var first = true
    private let lock = NSLock()
    private var waiting = 0, ages: [Int] = [], decodes: [Int] = [], shown = 0, failed = 0
    private(set) var total = 0
    private var timer: Timer?

    init() { layer.videoGravity = .resize; layer.backgroundColor = UIColor.black.cgColor }

    func start(_ l: Link) { place = CursorPlace(); shapes = [:]; order = []; work.async { [self] in link = l; first = true } }
    func stop() { timer?.invalidate(); work.async { [self] in link = nil; close(); layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil) } }
    func startOver() { work.async { [self] in close() } }
    private func close() { if let session { VTDecompressionSessionInvalidate(session) }; session = nil; format = nil; sps = []; pps = [] }

    /// From the link's thread.
    func show(_ p: Picture) {
        lock.lock(); waiting += 1; lock.unlock()
        work.async { [self] in
            lock.lock(); waiting -= 1; let late = waiting > 2; lock.unlock()
            decode(p, hidden: late)          // behind: every picture is needed for the next, but only the newest is shown
        }
    }

    private func decode(_ p: Picture, hidden: Bool) {
        let u = H264.split(p.data)
        if let s = u.sps, let q = u.pps, s != sps || q != pps || session == nil { make(s, q) }
        guard let session, let format, !u.picture.isEmpty else { if !p.key { gaveUp() }; return }
        var block: CMBlockBuffer?, sample: CMSampleBuffer?, size = u.picture.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block,
              CMBlockBufferReplaceDataBytes(with: u.picture, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) == noErr,
              CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return }
        let began = Now.ms
        var image: CVImageBuffer?, result: OSStatus = noErr
        let r = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [._1xRealTimePlayback], infoFlagsOut: nil) { s, _, b, _, _ in result = s; image = b }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        guard r == noErr, result == noErr, let image else { close(); gaveUp(); return }
        if !hidden { put(image) }
        let age = link?.age(p.at)
        lock.lock()
        total += 1
        if !hidden { shown += 1; if let age { ages.append(age) } }
        decodes.append(Int(Now.ms - began))
        lock.unlock()
    }
    private func gaveUp() { lock.lock(); failed += 1; lock.unlock(); link?.pictureBroken() }

    private func make(_ s: [UInt8], _ p: [UInt8]) {
        close()
        let r = s.withUnsafeBufferPointer { a in p.withUnsafeBufferPointer { b in
            CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: 2, parameterSetPointers: [a.baseAddress!, b.baseAddress!], parameterSetSizes: [a.count, b.count], nalUnitHeaderLength: 4, formatDescriptionOut: &format) } }
        guard r == noErr, let format else { return }
        let out: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]]
        guard VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: out as CFDictionary, outputCallback: nil, decompressionSessionOut: &session) == noErr, let session else { return }
        VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        sps = s; pps = p
    }

    private func put(_ image: CVImageBuffer) {
        // What the PC's converter makes, said again in case the stream doesn't.
        CVBufferSetAttachment(image, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(image, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(image, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        var f: CMVideoFormatDescription?, s: CMSampleBuffer?
        var t = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &f) == noErr, let f,
              CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image, formatDescription: f, sampleTiming: &t, sampleBufferOut: &s) == noErr, let s else { return }
        if let a = CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: true) {
            let d = unsafeBitCast(CFArrayGetValueAtIndex(a, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        let r = layer.sampleBufferRenderer
        if r.status == .failed || r.requiresFlushToResumeDecoding { r.flush() }
        r.enqueue(s)
        if first { first = false; DispatchQueue.main.async { self.onFirst() } }
    }

    func cursorMoved(_ c: CursorPlace) { DispatchQueue.main.async { self.place = c; self.onCursor(c) } }
    func cursorShape(_ s: Shape) {
        // BGRA with colours not multiplied
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.first.rawValue)
        guard let data = CGDataProvider(data: Data(s.bgra) as CFData),
              let i = CGImage(width: s.width, height: s.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: s.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info, provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
        DispatchQueue.main.async { [self] in
            shapes[s.id] = (i, CGPoint(x: s.hotX, y: s.hotY)); order.removeAll { $0 == s.id }; order.append(s.id)
            if order.count > 24 { shapes[order.removeFirst()] = nil }
            onShape()
        }
    }

    func take(seconds: Int) -> (perSecond: Int, age: Int, worst: Int, decode: Int, failed: Int)? {
        lock.lock(); defer { ages = []; decodes = []; shown = 0; failed = 0; lock.unlock() }
        guard !ages.isEmpty else { return nil }
        let a = ages.sorted(), d = decodes.sorted()
        return (shown / seconds, a[a.count / 2], a[a.count * 95 / 100], d[d.count / 2], failed)
    }

    // MARK: for screenshots and tests: a short film from the PC's encoder, over and over

    func demo() {
        guard let u = Bundle.main.url(forResource: "sample", withExtension: "h264"), let d = try? Data(contentsOf: u) else { return }
        var r = Reader(Array(d)), film: [[UInt8]] = []
        while r.left > 4 { let n = Int(r.u32()); film.append(r.raw(n)) }
        let arrow = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 36), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { _ in
            let p = UIBezierPath(); for (n, q) in [(1, 1), (1, 28), (8, 22), (13, 33), (17, 31), (12, 20), (21, 20)].enumerated() { n == 0 ? p.move(to: CGPoint(x: q.0, y: q.1)) : p.addLine(to: CGPoint(x: q.0, y: q.1)) }
            p.close(); UIColor.white.setFill(); p.fill(); UIColor.black.setStroke(); p.lineWidth = 1.5; p.stroke()
        }
        if let c = arrow.cgImage { shapes[1] = (c, .zero); place = CursorPlace(x: 900, y: 560, on: true, shape: 1) }
        var i = 0
        timer = .scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [self] _ in
            show(Picture(number: UInt32(i), key: i % film.count == 0, at: 0, data: film[i % film.count])); i += 1
        }
    }
}
