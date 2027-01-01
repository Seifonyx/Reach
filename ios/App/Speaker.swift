import AVFoundation

/// The PC's sound on this iPhone. Other apps go on playing beside it.
final class Speaker {
    private let work = DispatchQueue(label: "sound", qos: .userInteractive)
    private var engine: AVAudioEngine?, jitter = Jitter(milliseconds: 40), packets = SoundPackets(), converter: AVAudioConverter?, wanted = false, tried = Date.distantPast
    private(set) var loudest: Float = 0, heard = 0
    private static let plain = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    private static let aac: AVAudioFormat? = {
        var d = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: UInt32(MPEG4ObjectID.AAC_LC.rawValue), mBytesPerPacket: 0, mFramesPerPacket: 1024, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        return AVAudioFormat(streamDescription: &d)
    }()

    init() {
        for n in [AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification, .AVAudioEngineConfigurationChange] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: nil) { [weak self] _ in self?.work.async { self?.halt() } }       // the next packet starts it again
        }
    }
    func start() { work.async { [self] in wanted = true } }
    func stop() { work.async { [self] in wanted = false; halt() } }
    /// For now: nobody hears it.
    func quiet() { work.async { [self] in halt() } }
    func fresh(far: Bool) { work.async { [self] in halt(); packets = SoundPackets(); converter = nil; jitter = Jitter(milliseconds: far ? 90 : 40) } }
    private func halt() { engine?.stop(); engine = nil; try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }

    private func run() {
        guard wanted, engine == nil, Date().timeIntervalSince(tried) > 1 else { return }
        tried = Date()
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.playback, mode: .default, options: [.mixWithOthers]); try? s.setPreferredSampleRate(48000); try? s.setPreferredIOBufferDuration(0.005); try s.setActive(true)
            let e = AVAudioEngine(), j = jitter
            let node = AVAudioSourceNode(format: Speaker.plain) { _, _, n, list in
                let b = UnsafeMutableAudioBufferListPointer(list)
                guard b.count == 2, let l = b[0].mData, let r = b[1].mData else { return noErr }
                j.pull(Int(n), l.assumingMemoryBound(to: Float.self), r.assumingMemoryBound(to: Float.self)); return noErr
            }
            e.attach(node); e.connect(node, to: e.mainMixerNode, format: Speaker.plain); e.prepare(); try e.start(); engine = e
        } catch { engine = nil }
    }

    /// From the link's thread.
    func came(_ p: [UInt8]) { work.async { [self] in
        guard wanted else { return }
        run()
        for x in packets.take(p) {
            switch x {
            case .gap: jitter.push([Float](repeating: 0, count: 480))
            case .samples(let b): jitter.push(stride(from: 0, to: b.count - 1, by: 2).map { Float(Int16(bitPattern: UInt16(b[$0]) | UInt16(b[$0 + 1]) << 8)) / 32768 })
            case .aac(let b): let s = decode(b); heard += s.count / 2; loudest = max(loudest, s.max() ?? 0); jitter.push(s)
            }
        }
    } }
    private func decode(_ b: [UInt8]) -> [Float] {
        guard let f = Speaker.aac else { return [] }
        if converter == nil { converter = AVAudioConverter(from: f, to: Speaker.plain) }
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: Speaker.plain, frameCapacity: 2048) else { return [] }
        let box = AVAudioCompressedBuffer(format: f, packetCapacity: 1, maximumPacketSize: max(b.count, 1))
        b.withUnsafeBytes { box.data.copyMemory(from: $0.baseAddress!, byteCount: b.count) }
        box.byteLength = UInt32(b.count); box.packetCount = 1
        box.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(b.count))
        var given = false, e: NSError?
        converter.convert(to: out, error: &e) { _, s in if given { s.pointee = .noDataNow; return nil }; given = true; s.pointee = .haveData; return box }
        guard e == nil, let c = out.floatChannelData else { converter.reset(); return [] }
        return (0..<Int(out.frameLength)).flatMap { [c[0][$0], c[1][$0]] }
    }
    func report() -> String { work.sync { engine == nil ? "" : ", sound \(jitter.waiting) ms, lost \(packets.lost), ran dry \(jitter.dry) times" } }

    /// Tests: a second of the PC encoder's AAC, without playing it.
    func demo() -> String {
        guard let u = Bundle.main.url(forResource: "sample", withExtension: "aacs"), let d = try? Data(contentsOf: u) else { return "no sample" }
        var r = Reader(Array(d)); work.sync { wanted = true; tried = Date() }
        while r.left > 4 { let n = Int(r.u32()); came(r.raw(n)) }
        return work.sync { wanted = false; return heard > 40000 && loudest > 0.2 && loudest < 0.35 ? "sound right" : "sound wrong: \(heard), \(loudest)" }
    }
}
