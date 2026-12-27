import SwiftUI
import AVKit

struct Sensor: Identifiable { let id: Int; let name: String; let c: Double }

final class Monitor: NSObject, ObservableObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
    @Published var cpu = "–"
    @Published var gpu = "–"
    @Published var clock = "–"
    @Published var ram = "–"
    @Published var note = ""
    @Published var sensors: [Sensor] = []
    let layer = AVSampleBufferDisplayLayer()
    private var pip: AVPictureInPictureController?
    private let queue = DispatchQueue(label: "sample", qos: .userInteractive)
    private var timer: DispatchSourceTimer?

    func start() {
        guard timer == nil else { return }
        if AVPictureInPictureController.isPictureInPictureSupported() {
            pip = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: layer, playbackDelegate: self))
            pip?.delegate = self
        }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1)
        t.setEventHandler { [weak self] in
            var raw = Array(repeating: Reading(), count: 128)
            let n = Int(read_temps(&raw, 128))
            let list = (0..<n).map { i in
                Sensor(id: i, name: withUnsafeBytes(of: raw[i].name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }, c: raw[i].celsius)
            }
            let ghz = cpu_ghz()
            DispatchQueue.main.async { self?.update(list, ghz) }
        }
        t.resume(); timer = t
    }

    private func update(_ list: [Sensor], _ ghz: Double) {
        let live = list.filter { !$0.name.hasPrefix("Max:") && !$0.name.hasPrefix("Avg:") }
        func hottest(_ keys: [String]) -> String? {
            live.filter { s in keys.contains(where: { s.name.contains($0) }) && abs(s.c - 30) > 0.05 }
                .map(\.c).max().map { String(format: "%.1f°C", $0) }
        }
        cpu = hottest(["pACC", "eACC"]) ?? hottest(["tdie"]) ?? "N/A"
        gpu = hottest(["GPU"]) ?? "idle"
        note = gpu == "idle" ? "No live GPU reading right now." : ""
        ram = String(format: "%.1f/%.1f GB", ram_used() / 1_073_741_824, Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824)
        let background = UIApplication.shared.applicationState != .active
        clock = String(format: "%.2f GHz", ghz) + (background ? " bg" : "")
        sensors = list.sorted { $0.name < $1.name }
        draw()
    }

    func toggle() {
        guard let pip else { return }
        if pip.isPictureInPictureActive { pip.stopPictureInPicture(); return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        draw()
        pip.startPictureInPicture()
    }

    private func draw() {
        var pb: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary
        CVPixelBufferCreate(nil, 640, 380, kCVPixelFormatType_32BGRA, attrs, &pb)
        guard let pb else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: 640, height: 380, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            ctx.setFillColor(UIColor.black.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 380))
            ctx.translateBy(x: 0, y: 380); ctx.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(ctx)
            let text = "CPU   \(cpu)\nGPU   \(gpu)\nCLK   \(clock)\nRAM   \(ram)"
            (text as NSString).draw(at: CGPoint(x: 40, y: 25), withAttributes: [
                .font: UIFont.monospacedSystemFont(ofSize: 56, weight: .bold), .foregroundColor: UIColor.green])
            UIGraphicsPopContext()
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        var fmt: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &fmt)
        guard let fmt else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: fmt, sampleTiming: &timing, sampleBufferOut: &sb)
        guard let sb else { return }
        if let a = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true) as NSArray?,
           let d = a.firstObject as? NSMutableDictionary {
            d[kCMSampleAttachmentKey_DisplayImmediately as NSString] = true
        }
        if layer.sampleBufferRenderer.status == .failed { layer.sampleBufferRenderer.flush() }
        layer.sampleBufferRenderer.enqueue(sb)
    }

    func pictureInPictureController(_ c: AVPictureInPictureController, setPlaying playing: Bool) {}
    func pictureInPictureControllerTimeRangeForPlayback(_ c: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }
    func pictureInPictureControllerIsPlaybackPaused(_ c: AVPictureInPictureController) -> Bool { false }
    func pictureInPictureController(_ c: AVPictureInPictureController, didTransitionToRenderSize s: CMVideoDimensions) {}
    func pictureInPictureController(_ c: AVPictureInPictureController, skipByInterval i: CMTime, completion done: @escaping () -> Void) { done() }
}

struct Preview: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer
    final class Host: UIView {
        var video: CALayer?
        override func layoutSubviews() { super.layoutSubviews(); video?.frame = bounds }
    }
    func makeUIView(context: Context) -> Host {
        let v = Host(); v.video = layer; v.layer.addSublayer(layer); return v
    }
    func updateUIView(_ v: Host, context: Context) {}
}

@main struct TempClockApp: App {
    @StateObject private var m = Monitor()
    var body: some Scene {
        WindowGroup {
            List {
                Section {
                    LabeledContent("CPU temperature", value: m.cpu)
                    LabeledContent("GPU temperature", value: m.gpu)
                    LabeledContent("CPU clock (this app's core)", value: m.clock)
                    LabeledContent("RAM used", value: m.ram)
                    if !m.note.isEmpty { Text(m.note).font(.footnote) }
                }
                Section("Floating window") {
                    Preview(layer: m.layer).aspectRatio(640.0 / 380.0, contentMode: .fit)
                    Button("Open / close floating window") { m.toggle() }
                }
                Section("All sensors") {
                    ForEach(m.sensors) { LabeledContent($0.name, value: String(format: "%.1f°C", $0.c)) }
                }
            }
            .onAppear { m.start() }
        }
    }
}
