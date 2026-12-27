import WebKit
import Cocoa
import CoreAudio

final class Beat {
    // Analyze fixed 10 ms blocks even when the capture callback size varies.
    var low = 0.0, mid = 0.0, count = 0, frame = 0, last = -100
    var sums = [0.0,0,0], floorLevel = [0.0,0,0], smooth = [0.0,0,0]
    var history = Array(repeating:[0.0,0,0],count:4)
    var hit = 0.0, energy = 0.0, sensitivity = 1.5
    func accept(_ samples: UnsafeBufferPointer<Float>) {
        for s in samples {
            let x = Double(s)
            low += 0.021 * (x-low)
            mid += 0.19 * (x-mid)
            sums[0] += low*low
            sums[1] += (mid-low)*(mid-low)
            sums[2] += (x-mid)*(x-mid)
            count += 1
            if count == 480 { analyze(); count = 0 }
        }
    }
    func analyze() {
        let slot = frame % 4
        var onset = 0.0, level = 0.0
        for i in 0..<3 {
            history[slot][i] = sums[i]/480
            sums[i] = 0
            let rms = sqrt(history.reduce(0.0){$0 + $1[i]} * 0.25)
            let weight = [1.0,0.76,0.45][i]
            let reference = floorLevel[i] + 0.0006
            let rise = max(0,rms-smooth[i]) / reference
            let accent = max(0,rms-floorLevel[i]) / reference
            onset = max(onset, min(rise,accent)*weight)
            level = max(level,weight * rms / reference)
            smooth[i] += (rms-smooth[i])*0.22
            floorLevel[i] += (rms-floorLevel[i])*(frame < 5 ? 0.45 : 0.029)
        }
        let strength = onset*sensitivity
        let trigger = frame-last >= 15 && strength > 0.31
        if trigger {last = frame}
        frame += 1
        let power = min(1,level*0.36 + min(0.3,strength*0.24))
        let impulse = trigger ? min(1,0.72 + strength*0.38) : 0
        DispatchQueue.main.async {
            self.hit = max(self.hit,impulse)
            self.energy = power
        }
    }
}
final class Listener {
    var ring = [UInt8](repeating:128,count:1024), cursor = 0
    var packet = Data(repeating:128,count:1024).base64EncodedString()
    var received = 0.0
    let beat = Beat(), queue = DispatchQueue(label:"audio")
    private var tap: AudioObjectID = 0, device: AudioObjectID = 0
    private var proc: AudioDeviceIOProcID?
    private var phase = 0.0
    private var lastSignal = 0.0
    private var busy = false
    private(set) var running = false
    private var message = "Press A to enable system audio"
    var status: String {
        if running && ProcessInfo.processInfo.systemUptime-lastSignal > 5 {
            return "Silent • Check playback or audio-only access"
        }
        return message
    }
    private func check(_ result:OSStatus) throws {
        if result != noErr { throw NSError(domain:NSOSStatusErrorDomain,code:Int(result)) }
    }
    func start() {
        guard !busy && !running else {return}
        busy = true
        defer {busy = false}
        do {
            let desc = CATapDescription(monoGlobalTapButExcludeProcesses: [])
            desc.name = "Undertow system audio"
            desc.isPrivate = true
            desc.muteBehavior = .unmuted
            try check(AudioHardwareCreateProcessTap(desc,&tap))
            var address = AudioObjectPropertyAddress(mSelector:kAudioTapPropertyFormat,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
            var fmt = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout.size(ofValue:fmt))
            try check(AudioObjectGetPropertyData(tap,&address,0,nil,&size,&fmt))
            guard fmt.mFormatID == kAudioFormatLinearPCM, fmt.mBitsPerChannel == 32,
                  fmt.mFormatFlags & kAudioFormatFlagIsFloat != 0, fmt.mSampleRate > 0 else {
                stop(); message = "Unsupported audio format • A to retry"; return
            }
            let config:[String:Any] = [
                kAudioAggregateDeviceNameKey:"Undertow",
                kAudioAggregateDeviceUIDKey:"local.undertow." + UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey:true,
                kAudioAggregateDeviceTapAutoStartKey:true,
                kAudioAggregateDeviceTapListKey:[[kAudioSubTapUIDKey:desc.uuid.uuidString,
                                                  kAudioSubTapDriftCompensationKey:true]]
            ]
            try check(AudioHardwareCreateAggregateDevice(config as CFDictionary,&device))
            let rate = fmt.mSampleRate
            try check(AudioDeviceCreateIOProcIDWithBlock(&proc,device,queue) { [weak self] _,input,_,_,_ in
                let b = input.pointee.mBuffers
                guard let ptr = b.mData, b.mDataByteSize > 0 else {return}
                let samples = UnsafeBufferPointer(start:ptr.assumingMemoryBound(to:Float.self),count:Int(b.mDataByteSize)/4)
                self?.ingest(samples,rate:rate)
            })
            try check(AudioDeviceStart(device,proc))
            running = true
            lastSignal = ProcessInfo.processInfo.systemUptime
            message = "Listening • System audio only"
        } catch {
            stop()
            message = "Check audio-only access • A to retry (\((error as NSError).code))"
        }
    }
    func stop() {
        running = false
        if let p = proc {
            AudioDeviceStop(device,p)
            AudioDeviceDestroyIOProcID(device,p)
            proc = nil
        }
        if device != 0 {AudioHardwareDestroyAggregateDevice(device); device = 0}
        if tap != 0 {AudioHardwareDestroyProcessTap(tap); tap = 0}
        queue.sync {
            phase = 0
            ring = [UInt8](repeating:128,count:1024)
            cursor = 0
        }
        received = 0
        message = "Press A to enable system audio"
    }
    // Keep the analyzer's 480-sample blocks at 10 ms on 44.1 and 48 kHz outputs.
    func ingest(_ input:UnsafeBufferPointer<Float>,rate:Double) {
        var samples = [Float]()
        samples.reserveCapacity(Int(ceil(Double(input.count)*48000/rate)))
        var audible = false
        for x in input {
            phase += 48000
            while phase >= rate {
                phase -= rate
                samples.append(x)
                if abs(x)>0.0001 {audible = true}
                ring[cursor] = UInt8(max(0,min(255,128+x*127)))
                cursor = (cursor+1)%1024
            }
        }
        let encoded = Data(ring[cursor...] + ring[..<cursor]).base64EncodedString()
        let hasSignal = audible
        DispatchQueue.main.async {
            guard self.running else {return}
            self.packet = encoded
            self.received = ProcessInfo.processInfo.systemUptime
            if hasSignal {self.lastSignal = self.received; self.message = "Receiving system audio only"}
        }
        samples.withUnsafeBufferPointer {beat.accept($0)}
    }
}
func render(_ c: CGContext,_ w: Double,_ h: Double,_ scene: Int,_ palette: Int,_ t: Double,_ kick: Double,_ power: Double,_ light: Double) {
    c.saveGState()
    defer {c.restoreGState()}
    c.translateBy(x:w/2,y:h/2)
    let scale = h/800
    c.scaleBy(x:scale,y:scale)
    c.setBlendMode(.plusLighter)
    let wide = w/scale
    let base = [0.54,0.72,0.03,0.43][palette]
    for i in 0..<64 {
        let f = Double(i)/63, a = f * 6.283185
        let hue = base + (palette == 2 ? 0.07 : 0.16) * f
        let path = CGMutablePath()
        for j in 0...240 {
            let u = Double(j)/240, b = u*2*Double.pi
            var x = 0.0, y = 0.0
            switch scene {
            case 0:
                x = (u-0.5)*wide
                let envelope = 65 + power*54 + kick*123
                let swell = sin(b*1.4 + t*0.52 + f*2.6)
                y = envelope*swell + 70*cos(b*2.3-t*0.35+f*3) + 65*sin(a*0.8+t*0.23)
                y += (11+kick*22)*sin(b*4.5+t+f*4)
            case 1:
                let angle = b + t*0.09 + f*0.8 + kick*0.16
                var radius = 106 + f*98 + kick*105 + 30*power
                radius += 41*sin(5*b+t*0.44+f*2) + 18*cos(8*b-t*0.36)
                x = radius*cos(angle); y = radius*sin(angle)
            default:
                let z = pow((f+t*0.045+0.034*kick).truncatingRemainder(dividingBy:1),2)
                let r = 22 + kick*52 + z*wide*0.69
                let angle = b + t*0.13 + z*1.7
                let edge = r*(1 + 0.09*cos(b*6+t*0.6))
                x = edge*cos(angle) + 92*sin(t*0.42+z*5)
                y = edge*sin(angle) + 62*cos(t*0.37+z*6)
            }
            if j == 0 {path.move(to:CGPoint(x:x,y:y))} else {path.addLine(to:CGPoint(x:x,y:y))}
        }
        let intensity = light*(0.48+0.35*power+0.44*kick)
        for (width,alpha) in [(7.0,0.038+kick*0.035),(1.15+kick*0.8,0.67)] {
            c.setStrokeColor(NSColor(deviceHue:hue,saturation:0.88,brightness:1,alpha:alpha*intensity).cgColor)
            c.setLineWidth(width); c.addPath(path); c.strokePath()
        }
    }
}
struct Playlist {
    private let file: URL
    private(set) var saved: Set<Int>
    private(set) var only = false
    private var remaining = Set<Int>()
    var current = 0 {
        didSet { remaining.remove(current) }
    }
    private(set) var seconds = 30
    private var timingFile: URL { file.deletingLastPathComponent().appendingPathComponent("interval.json") }
    mutating func adjust(_ direction: Int) -> String {
        seconds = min(300,max(5,seconds + direction*5))
        do {
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try JSONEncoder().encode(seconds).write(to:timingFile,options:.atomic)
            return "Preset duration • \(seconds) seconds"
        } catch { return "\(seconds)s • Could not save timing" }
    }
    mutating func advance() -> Int {
        only ? random() : step(1)
    }
    var cycling = false
    init(_ url: URL = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Undertow/favorites.json")) {
        file = url
        if let duration = try? JSONDecoder().decode(Int.self,from:Data(contentsOf:url.deletingLastPathComponent().appendingPathComponent("interval.json"))), (5...300).contains(duration) {
            seconds = duration
        }
        let ids = (try? JSONDecoder().decode([Int].self,from:Data(contentsOf:url))) ?? []
        saved = Set(ids.filter { (0..<100).contains($0) })
    }
    var pool: [Int] { only ? saved.sorted() : Array(0..<100) }
    var starred: Bool { saved.contains(current) }
    func step(_ direction: Int) -> Int {
        let ids = pool
        if direction < 0 {return ids.last(where:{$0 < current}) ?? ids.last ?? current}
        return ids.first(where:{$0 > current}) ?? ids.first ?? current
    }
    mutating func random() -> Int {
        guard only else {return pool.filter{$0 != current}.randomElement() ?? current}
        if remaining.isEmpty { remaining = saved }
        let choices = remaining.subtracting([current])
        let id = choices.randomElement() ?? current
        remaining.remove(id)
        return id
    }
    mutating func toggleStar() -> String {
        let previous = self
        let id = current
        if starred {
            saved.remove(id)
            remaining.remove(id)
            if only && saved.isEmpty {only = false; cycling = false}
            else if only {current = random()}
        } else {saved.insert(id)}
        do {
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try JSONEncoder().encode(saved.sorted()).write(to:file,options:.atomic)
        } catch {
            self = previous
            return "Could not save favorites • Check file access"
        }
        if saved.isEmpty {return "Last favorite removed • All presets"}
        return (saved.contains(id) ? "★ Saved " : "Removed ") + "#\(id+1) • \(saved.count) favorites"
    }
    mutating func toggleMode() -> String {
        guard !saved.isEmpty else {return "Press S to save a preset first"}
        only.toggle()
        cycling = only
        remaining = saved
        if only {current = random()}
        return only ? "★ Shuffle favorites • \(seconds)s" : "All presets • Auto paused"
    }
}

final class ShowWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
final class OutputView: NSView {
    weak var source: Stage?
    let web = WKWebView()
    var busy = false
    func update(_ stage:Stage) {
        source = stage
        web.isHidden = !stage.sceneWeb || stage.dark
        needsDisplay = true
    }
    func play(_ js:String) {
        guard !busy && !web.isHidden && !web.isLoading else {return}
        busy = true
        web.evaluateJavaScript(js) { [weak self] _,_ in self?.busy = false }
    }
    override func draw(_ dirtyRect:NSRect) {
        NSColor.black.setFill(); bounds.fill()
        guard let s = source, !s.dark && !s.sceneWeb else {return}
        render(NSGraphicsContext.current!.cgContext,bounds.width,bounds.height,s.scene,s.palette,s.t,s.pulse*min(1.28,0.39+s.gain*0.38),s.level,s.light)
    }
}
func displayOrder(_ ids:[Int], _ primary:Int) -> [Int] {
    guard !ids.isEmpty else {return []}
    let first = ids.contains(primary) ? primary : ids[0]
    return [first] + ids.filter{$0 != first}
}
func displayID(_ screen:NSScreen) -> Int {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue ?? -1
}
enum Presentation {
    case all, singleDesktop, dualDesktop
    func displays(_ ids:[Int], primary:Int) -> [Int] {
        let ordered = displayOrder(ids,primary)
        switch self {
        case .all: return ordered
        case .singleDesktop: return Array(ordered.prefix(1))
        case .dualDesktop: return Array(ordered.prefix(2))
        }
    }
}
final class Show: NSObject {
    unowned let stage: Stage
    unowned let main: NSWindow
    var outputs = [Int:NSWindow]()
    var active = false, oldHelp = true
    var mode = Presentation.all
    var pending: Presentation?
    var primary = -1
    var oldFrame = NSRect.zero
    var oldPresentation = NSApplication.PresentationOptions()
    init(_ stage:Stage,_ main:NSWindow) {
        self.stage = stage; self.main = main
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self,selector:#selector(layout),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        center.addObserver(self,selector:#selector(exited),name:NSWindow.didExitFullScreenNotification,object:main)
    }
    @objc func exited() {
        if let request = pending {pending = nil; DispatchQueue.main.async {self.toggle(request)}}
    }
    func toggle(_ requested:Presentation = .all) {
        if active && requested == mode {stop();return}
        if main.styleMask.contains(.fullScreen) {
            if pending == nil {pending = requested; main.toggleFullScreen(nil)}
            return
        }
        guard let screen = main.screen ?? NSScreen.main else {return}
        primary = displayID(screen)
        if !active {
            oldFrame = main.frame; oldHelp = stage.help
            oldPresentation = NSApp.presentationOptions
        }
        mode = requested
        stage.help = false; stage.until = 0
        active = true
        NSApp.presentationOptions = [.autoHideDock,.autoHideMenuBar]
        main.styleMask = .borderless
        main.level = mode == .all ? .floating : .normal
        main.hidesOnDeactivate = mode == .all
        layout()
    }
    @objc func layout() {
        guard active else {return}
        let screens = NSScreen.screens
        let ids = mode.displays(screens.map(displayID),primary:primary)
        guard let first = ids.first else {stop();return}
        primary = first
        for id in Array(outputs.keys) where !ids.dropFirst().contains(id) {
            outputs.removeValue(forKey:id)?.orderOut(nil)
        }
        for screen in screens {
            let id = displayID(screen)
            if id == primary {main.setFrame(screen.frame,display:true);continue}
            guard ids.contains(id) else {continue}
            if let existing = outputs[id] {
                existing.level = main.level
                existing.hidesOnDeactivate = main.hidesOnDeactivate
                existing.ignoresMouseEvents = mode == .all
                existing.setFrame(screen.frame,display:true)
                continue
            }
            let w = NSWindow(contentRect:screen.frame,styleMask:.borderless,backing:.buffered,defer:false)
            w.backgroundColor = .black; w.level = main.level; w.hidesOnDeactivate = main.hidesOnDeactivate
            w.ignoresMouseEvents = mode == .all
            let output = OutputView(frame:NSRect(origin:.zero,size:screen.frame.size))
            w.contentView = output
            output.web.frame = output.bounds
            output.web.autoresizingMask = [.width,.height]
            output.addSubview(output.web)
            output.update(stage)
            if let url = Bundle.main.url(forResource:"index",withExtension:"html") {
                output.web.loadFileURL(url,allowingReadAccessTo:url.deletingLastPathComponent())
            }
            outputs[id] = w
            w.orderFront(nil)
        }
        main.makeKeyAndOrderFront(nil)
        main.makeFirstResponder(stage)
    }
    func stop() {
        active = false
        for w in outputs.values {w.orderOut(nil)}
        outputs.removeAll()
        main.level = .normal; main.hidesOnDeactivate = false
        main.styleMask = [.titled,.closable,.miniaturizable,.resizable]
        main.title = "Undertow"
        NSApp.presentationOptions = oldPresentation
        main.setFrame(oldFrame,display:true)
        if main.screen == nil {main.center()}
        stage.help = oldHelp
        main.makeKeyAndOrderFront(nil)
        main.makeFirstResponder(stage)
    }
    var views:[OutputView] {outputs.values.compactMap{$0.contentView as? OutputView}}
}

final class Stage: NSView {
    var show:Show!
    let audio = Listener()
    let web = WKWebView()
    var list = Playlist()
    var preset: Int {list.current}
    var waiting = false
    var notice = "", until = 0.0
    func announce(_ message:String) {
        notice = message
        until = ProcessInfo.processInfo.systemUptime + 1.5
    }
    var next = 0.0, title = "Loading presets…"
    var sceneWeb:Bool {scene == 3}
    let silent = Data(repeating:128,count:1024).base64EncodedString()
    var checked = 0
    func choose(_ index:Int) {
        list.current = (index + 100)%100
        scene = 3
        next = ProcessInfo.processInfo.systemUptime + Double(list.seconds)
    }
    func updateWeb(_ now:Double) {
        web.isHidden = !sceneWeb || dark
        guard sceneWeb && !dark && !waiting && !web.isLoading else {return}
        if list.cycling && now >= next {choose(list.advance())}
        let pcm = now-audio.received < 0.2 ? audio.packet : silent
        waiting = true
        let js = "frame(\(preset),'\(pcm)',\(demo),\(gain),\(pulse),\(light),\(palette))"
        for output in show.views {output.play(js)}
        let requested = preset
        web.evaluateJavaScript(js) { [weak self] result,error in
            guard let self = self else {return}
            self.waiting = false
            guard self.preset == requested else {return}
            self.title = result as? String ?? "Preset unavailable • Try → or 1–3"
            if CommandLine.arguments.contains("--webtest") {
                if let e = error as NSError? {print(e.userInfo); exit(2)}
                print(self.title)
                self.checked += 1
                if self.checked == 100 {exit(0)}
                self.choose(self.preset+1)
            }
        }
    }
    var scene = 3, palette = 0, light = 0.5, help = true, dark = false, demo = false
    var t = 0.0, pulse = 0.0, level = 0.0, gain = 1.5
    var lastTime = ProcessInfo.processInfo.systemUptime
    override var acceptsFirstResponder: Bool {true}
    func tick(){
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(0.1, now-lastTime); lastTime = now
        let beat = audio.beat
        beat.energy *= exp(-dt*2)
        let target = demo ? exp(-now.truncatingRemainder(dividingBy:0.5)*6) : beat.hit
        pulse = max(pulse*exp(-dt*7.5),target)
        beat.hit = 0
        level += ((demo ? 0.42 : beat.energy)-level)*min(1,dt*16)
        t += dt*(0.44+level*0.65+pulse*3.6)
        for output in show.views {output.update(self)}
        updateWeb(now)
        needsDisplay = true
    }
    override func keyDown(with e:NSEvent){
        if e.keyCode == 123 || e.keyCode == 124 {
            choose(list.step(e.keyCode == 123 ? -1 : 1)); return
        }
        if e.modifierFlags.contains(.command) && e.charactersIgnoringModifiers?.lowercased() == "w" {
            if show.active {show.stop()} else {window?.performClose(nil)}
            return
        }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case ",",".":
            let message = list.adjust(e.charactersIgnoringModifiers == "," ? -1 : 1)
            next = ProcessInfo.processInfo.systemUptime + Double(list.seconds)
            announce(message)
        case "s":
            guard sceneWeb else {announce("Press 4 for MilkDrop presets"); return}
            let message = list.toggleStar()
            choose(list.current)
            announce(message)
        case "v":
            let message = list.toggleMode()
            choose(list.current)
            announce(message)
        case "r": choose(list.random())
        case "p": choose(preset); list.cycling.toggle()
        case "4": choose(preset)
        case "a":
            guard !e.isARepeat else {return}
            demo = false; help = true
            if audio.running {audio.stop()} else {audio.start()}
        case "d": if audio.running {audio.stop()}; demo.toggle()
        case "h","?": help.toggle()
        case " ": dark.toggle()
        case "w":
            if !e.isARepeat {show.toggle(e.modifierFlags.contains(.shift) ? .dualDesktop : .singleDesktop)}
        case "m": if !e.isARepeat {show.toggle()}
        case "f": if show.active {show.stop()} else {window?.toggleFullScreen(nil)}
        case "1","2","3": scene = Int(e.charactersIgnoringModifiers!)! - 1
        case "c": palette = (palette+1)%4
        case "+","=": light = min(1,light+0.1)
        case "-": light = max(0.1,light-0.1)
        case "[","]":
            gain = max(0.5,min(4,gain+(e.charactersIgnoringModifiers == "]" ? 0.1 : -0.1)))
            let value = gain
            audio.queue.async {self.audio.beat.sensitivity = value}
        case "q": NSApp.terminate(nil)
        case "\u{1b}": if show.active {show.stop()} else if window?.styleMask.contains(.fullScreen) == true {window?.toggleFullScreen(nil)}
        default: super.keyDown(with:e)
        }
    }
    override func draw(_ dirtyRect:NSRect){
        if dark || !sceneWeb { NSColor.black.setFill(); bounds.fill() }
        else { NSGraphicsContext.current?.cgContext.clear(bounds) }
        if dark {return}
        if !sceneWeb { render(NSGraphicsContext.current!.cgContext,bounds.width,bounds.height,scene,palette,t,pulse*min(1.28,0.39+gain*0.38),level,light) }
        if ProcessInfo.processInfo.systemUptime < until {
            let y = bounds.height-66
            NSColor.black.withAlphaComponent(0.86).setFill()
            NSBezierPath(roundedRect:NSRect(x:20,y:y,width:350,height:42),xRadius:10,yRadius:10).fill()
            (notice as NSString).draw(at:NSPoint(x:36,y:y+12),withAttributes:[.font:NSFont.boldSystemFont(ofSize:15),.foregroundColor:NSColor.cyan])
        }
        if help {
            let box = NSRect(x:20,y:20,width:min(650,bounds.width-40),height:240)
            NSColor.black.withAlphaComponent(0.84).setFill()
            NSBezierPath(roundedRect:box,xRadius:12,yRadius:12).fill()
            let mode = demo ? "Demo • 120 BPM" : audio.status
            let name = ["Tide","Bloom","Drift","MilkDrop"][scene]
            let lines = ["UNDERTOW    /    "+name+"     •     "+mode,
            sceneWeb ? (list.starred ? "★  " : "☆  ") + String(title.prefix(70)) : "4  Return to MilkDrop",
            "S  Save / remove     V  Shuffle favorites     •     " + (list.only ? "★ Favorites" : "All presets") + "     •     \(list.saved.count) saved",
            "← →  Presets     R  Random     P  Auto " + (list.cycling && sceneWeb ? "ON" : "OFF") + "     C  Color",
            ", / .  Shorter / longer     •     \(list.seconds)s per preset" + (list.cycling && sceneWeb ? "     •     Next in \(max(0,Int(ceil(next - ProcessInfo.processInfo.systemUptime))))s" : ""),
            "A  System audio      D  Demo      1–3  Scene      4  MilkDrop      F  Full screen",
            String(format:"− / +  Brightness  %.0f%%       [ / ]  Sensitivity  %.1f×       Space  Blackout",light*100,gain),
            "W  Borderless window     Shift-W  Two borderless displays",
            "M  All screens     Esc  Exit show     H  Controls     Q  Quit"]
            for (i,s) in lines.enumerated(){
                (s as NSString).draw(at:NSPoint(x:36,y:229-Double(i)*24),withAttributes:[.font:NSFont.systemFont(ofSize:14,weight:.medium),.foregroundColor:i == 0 ? NSColor.cyan : NSColor.white])
            }
            if pulse > 0.32 {
                ("● BEAT" as NSString).draw(at:NSPoint(x:575,y:37),withAttributes:[.foregroundColor:NSColor.cyan,.font:NSFont.boldSystemFont(ofSize:14)])
            }
            NSColor.cyan.setFill(); NSRect(x:36,y:28,width:580*level,height:2).fill()
        }
    }
}
if CommandLine.arguments.contains("--test") {
    for (hz,depth,gain) in [(70.0,3.0,1.5),(70,0.15,1.5),(70,0.15,4),(900,0.6,1.5),(5100,1.0,1.5),(61,0,4),(0,0,4)] {
        let beat = Beat()
        beat.sensitivity = gain
        var hits = [Int]()
        for i in 0..<450 {
            var samples = [Float]()
            for j in 0..<480 {
                let phase = Double(i*480+j)*hz*2*Double.pi/48000
                let amplitude = 0.06*(1 + (i>=50 && i%50<8 ? depth : 0))
                samples.append(Float(sin(phase)*amplitude))
            }
            let old = beat.last
            samples.withUnsafeBufferPointer {beat.accept($0)}
            if beat.last != old && i>=45 {hits.append(i)}
        }
        print(hz,depth,gain,hits)
    }
    let c = CGContext(data:nil,width:640,height:1080,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    for i in 0...2 {
        c.saveGState();c.translateBy(x:0,y:Double(2-i)*360)
        c.clip(to:CGRect(x:0,y:0,width:640,height:360))
        render(c,640,360,i,i,3.4,0.4,0.5,0.6)
        c.restoreGState()
    }
    try! NSBitmapImageRep(cgImage:c.makeImage()!).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"outputs/Scenes.png"))
    exit(0)
}
class Delegate:NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification:Notification) {stage.audio.stop()}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
}
let app = NSApplication.shared, delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
if let url = Bundle.main.url(forResource:"AppIcon",withExtension:"icns"),
   let icon = NSImage(contentsOf:url) {
    app.applicationIconImage = icon
}
let window = ShowWindow(contentRect:NSRect(x:0,y:0,width:960,height:570),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
let stage = Stage(frame:window.contentView!.bounds)
stage.show = Show(stage,window)
window.title = "Undertow"
window.minSize = NSSize(width:690,height:370)
let host = NSView(frame:stage.frame)
window.contentView = host
window.backgroundColor = .black
stage.web.frame = host.bounds
stage.autoresizingMask = [.width,.height]
stage.web.autoresizingMask = [.width,.height]
host.addSubview(stage.web)
stage.wantsLayer = true
host.addSubview(stage)
if let url = Bundle.main.url(forResource:"index",withExtension:"html") {
    stage.web.loadFileURL(url,allowingReadAccessTo:url.deletingLastPathComponent())
}
if CommandLine.arguments.contains("--webtest") { stage.demo = true }
window.collectionBehavior = .fullScreenPrimary
window.center()
window.makeKeyAndOrderFront(nil)
window.makeFirstResponder(stage)
app.activate(ignoringOtherApps:true)
let timer = Timer(timeInterval:1/30,repeats:true){_ in stage.tick()}
RunLoop.main.add(timer,forMode:.common)
app.run()
