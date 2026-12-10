import SwiftUI
import Combine
import AVFoundation
import PoljeNieukCore

struct DeviceChoice: Identifiable, Hashable {
    let id: String      // device UID ("" = automatic, "none" = no input)
    let name: String
}

struct PendingCable: Equatable {
    var node: UUID
    var port: Int
    var fromOutput: Bool
    var point: CGPoint   // screen point (canvas view coordinates)
}

@MainActor
public final class AppModel: ObservableObject {
    /// The patch. A change tells every SwiftUI view — except during a drag on the canvas (a setting row, a
    /// display), when only the canvas hears about it, and the rest once the drag ends: SwiftUI re-checking the
    /// whole window on every step of a drag was most of what dragging cost.
    public var patch: Patch {
        willSet {
            if quietEdits > 0 { quietChanged.send(); quietPending = true } else { objectWillChange.send() }
        }
        didSet {
            if patch.cables != oldValue.cables { BoxLayout.rebuildUsage(patch) }
            if !restoringHistory { scheduleCheckpoint() }
        }
    }
    /// Patch changes made during a drag (see `patch`): the canvas follows these.
    let quietChanged = PassthroughSubject<Void, Never>()
    private var quietEdits = 0
    private var quietPending = false
    /// Run edits that only the canvas needs to see right away.
    func quietly(_ body: () -> Void) { quietEdits += 1; body(); quietEdits -= 1 }
    /// The drag ended: everything else catches up.
    func flushQuiet() { if quietPending { quietPending = false; objectWillChange.send() } }

    /// Undo / redo (whole-patch snapshots, one step per settled edit).
    @Published private(set) var history = UndoHistory(committed: Patch())
    private var restoringHistory = false
    private var checkpointWork: DispatchWorkItem?
    @Published var selectedNodes: Set<UUID> = []
    @Published var selectedCable: UUID?
    @Published var pendingCable: PendingCable?
    @Published var finderAt: CGPoint? {          // canvas point where the object box is being typed
        didSet { if finderAt == nil { replaceTarget = nil } }
    }
    /// Long-pressed box: the module list is open to replace it.
    @Published var replaceTarget: UUID?

    /// Long-press a box's title: open the module list to swap it for another module.
    func beginReplace(_ id: UUID) {
        guard let n = patch.nodes.first(where: { $0.id == id }) else { return }
        finderAt = CGPoint(x: n.x, y: n.y + 24)
        replaceTarget = id
    }

    func replaceNode(_ id: UUID, with kind: String) {
        guard let r = patch.replacing(id, with: kind) else { return }
        patch = r.patch
        selectedNodes = [r.newID]
        selectedCable = nil
        topologyChanged()
    }
    /// Pan and zoom live in their own object: only the canvas listens to it, so moving around doesn't make
    /// every box rebuild itself 120 times a second (it used to, and panning a big patch took over a core).
    let viewport = Viewport(
        offset: CGSize(width: UserDefaults.standard.object(forKey: "viewOffsetX") as? Double ?? 30,
                       height: UserDefaults.standard.object(forKey: "viewOffsetY") as? Double ?? 30),
        scale: min(max(UserDefaults.standard.object(forKey: "viewScale") as? Double ?? 1, 0.12), 2))
    var viewOffset: CGSize {
        get { viewport.offset }
        set { viewport.offset = newValue; scheduleViewSave(); followPins() }
    }
    var viewScale: CGFloat {
        get { viewport.scale }
        set { viewport.scale = newValue; scheduleViewSave(); followPins() }
    }

    // MARK: Boxes locked to the screen

    /// The boxes a box menu acts on: every selected box when the right-clicked one is part of the selection.
    func menuTargets(_ id: UUID) -> [UUID] {
        selectedNodes.contains(id) && selectedNodes.count > 1 ? patch.nodes.map(\.id).filter { selectedNodes.contains($0) } : [id]
    }
    /// Box menu on one box or the selection: one undo step.
    func setHighlight(_ ids: [UUID], _ hex: String?) {
        checkpoint()
        for id in ids { if let i = patch.index(of: id) { patch.nodes[i].highlight = hex } }
        checkpoint(); scheduleAutosave()
    }
    func setLocked(_ ids: [UUID], _ on: Bool) {
        checkpoint()
        for id in ids {
            guard let i = patch.index(of: id) else { continue }
            if on { let s = toScreen(CGPoint(x: patch.nodes[i].x, y: patch.nodes[i].y)); patch.nodes[i].pin = [Double(s.x), Double(s.y)] }
            else { patch.nodes[i].pin = nil }
        }
        checkpoint(); scheduleAutosave()
    }
    func setHidden(_ ids: [UUID], cablesIn: Bool? = nil, cablesOut: Bool? = nil) {
        checkpoint()
        for id in ids {
            guard let i = patch.index(of: id) else { continue }
            if let v = cablesIn { patch.nodes[i].hideIn = v ? true : nil }
            if let v = cablesOut { patch.nodes[i].hideOut = v ? true : nil }
        }
        checkpoint(); scheduleAutosave()
    }

    /// Lock a box where it is on screen (or let it move with the canvas again). One undo step.
    func toggleLock(_ id: UUID) {
        guard let i = patch.index(of: id) else { return }
        checkpoint()
        if patch.nodes[i].pin == nil {
            let s = toScreen(CGPoint(x: patch.nodes[i].x, y: patch.nodes[i].y))
            patch.nodes[i].pin = [Double(s.x), Double(s.y)]
        } else {
            patch.nodes[i].pin = nil
        }
        checkpoint()
        scheduleAutosave()
    }
    /// Pan / zoom: put the locked boxes back where they're locked on screen. Not an undo step.
    func followPins() {
        guard patch.nodes.contains(where: { $0.pin != nil }) else { return }
        let o = viewOffset, s = Double(viewScale)
        func place(_ p: inout Patch) {
            for i in p.nodes.indices {
                guard let pin = p.nodes[i].pin, pin.count == 2 else { continue }
                p.nodes[i].x = (pin[0] - o.width) / s
                p.nodes[i].y = (pin[1] - o.height) / s
            }
        }
        place(&patch)
        history.adjustCommitted(place)
    }
    /// A locked box was moved (dragged, tidied …): it's locked where it is now.
    func refreshPins() {
        for i in patch.nodes.indices where patch.nodes[i].pin != nil {
            let s = toScreen(CGPoint(x: patch.nodes[i].x, y: patch.nodes[i].y))
            patch.nodes[i].pin = [Double(s.x), Double(s.y)]
        }
    }
    func toggleHideIn(_ id: UUID) {
        guard let i = patch.index(of: id) else { return }
        checkpoint(); patch.nodes[i].hideIn = patch.nodes[i].hideIn == true ? nil : true; checkpoint(); scheduleAutosave()
    }
    func toggleHideOut(_ id: UUID) {
        guard let i = patch.index(of: id) else { return }
        checkpoint(); patch.nodes[i].hideOut = patch.nodes[i].hideOut == true ? nil : true; checkpoint(); scheduleAutosave()
    }
    /// The zoom the boxes' own layer was last drawn at (see NodesHost): while you pinch, that layer is just
    /// stretched; once you stop it redraws sharp at the new zoom.
    let hostedZoom = HostedZoom()
    /// Where the canvas view's top-left corner is in window coordinates (set by the canvas).
    var canvasGlobalOrigin: CGPoint = .zero
    /// A window-coordinate point (drags inside the boxes' own views are measured there) → canvas-view coordinates.
    func fromGlobal(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - canvasGlobalOrigin.x, y: p.y - canvasGlobalOrigin.y) }
    /// Is there a box, note or group backdrop at this canvas point? (Elsewhere touches fall through to the canvas.)
    func hasContent(at c: CGPoint) -> Bool {
        let m: CGFloat = 14                        // ports stick out over the box edges
        for n in patch.nodes {
            let h: CGFloat
            if n.kind == "text" { h = BoxLayout.textSize(n).height }
            else if let spec = ModuleRegistry.spec(n.kind) { h = BoxLayout.height(n, spec, hw) } else { continue }
            if CGRect(x: n.x - m, y: n.y - m, width: BoxLayout.width(n) + 2 * m, height: h + 2 * m).contains(c) { return true }
        }
        return groups.contains { groupRect($0)?.contains(c) ?? false }
    }
    /// Bumped once panning / zooming pauses, so boxes re-check whether they're on screen.
    @Published private(set) var viewportSettled = 0
    private var settleWork: DispatchWorkItem?
    private var viewSaveWork: DispatchWorkItem?
    /// Zoom and position are remembered between launches.
    private func scheduleViewSave() {
        viewSaveWork?.cancel()
        let s = Double(viewScale), x = Double(viewOffset.width), y = Double(viewOffset.height)
        let w = DispatchWorkItem {
            let d = UserDefaults.standard
            d.set(s, forKey: "viewScale"); d.set(x, forKey: "viewOffsetX"); d.set(y, forKey: "viewOffsetY")
        }
        viewSaveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
        settleWork?.cancel()
        let settle = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.viewportSettled &+= 1
                if self.hostedZoom.scale != self.viewScale { self.hostedZoom.scale = self.viewScale }
                if self.hostedZoom.offset != self.viewOffset { self.hostedZoom.offset = self.viewOffset }
            }
        }
        settleWork = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: settle)
    }

    /// Zoom by `factor` keeping the canvas point under `anchor` (view coordinates) still.
    func zoom(by factor: CGFloat, around anchor: CGPoint) {
        let old = viewScale
        let new = min(max(old * factor, 0.12), 2.0)
        guard new != old else { return }
        let cx = (anchor.x - viewOffset.width) / old, cy = (anchor.y - viewOffset.height) / old
        viewScale = new
        viewOffset = CGSize(width: anchor.x - cx * new, height: anchor.y - cy * new)
    }
    /// True while a pinch is in progress, so box drags / slider drags under the fingers are ignored.
    var isZooming = false
    @Published var viewSize: CGSize = .zero

    /// view ▸ Select type: every box of the ticked sections (instruments, utilities …) gets a frame in that
    /// section's colour. Independent of a box's own highlight (both frames show). Remembered between launches.
    @Published var typeHighlights: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "typeHighlights") ?? []) {
        didSet { UserDefaults.standard.set(Array(typeHighlights), forKey: "typeHighlights") }
    }
    func toggleTypeHighlight(_ category: String) {
        if typeHighlights.contains(category) { typeHighlights.remove(category) } else { typeHighlights.insert(category) }
    }
    static let categoryColours: [String: String] = [
        "I/O": "#8d8d8d", "Clock": "#ffc53d", "Sequencing": "#0090ff", "Loop & Grain": "#12a594", "Instruments": "#e5484d",
        "Effects": "#8e4ec6", "Dynamics": "#f76b15", "Modulation": "#30a46c", "Utility": "#e93d82"]
    /// The section frame a box gets right now ("#rrggbb"), if its section is ticked.
    func typeColour(_ n: PatchNode) -> String? {
        guard !typeHighlights.isEmpty, let c = ModuleRegistry.spec(n.kind)?.category, typeHighlights.contains(c) else { return nil }
        return Self.categoryColours[c]
    }

    @Published var isRunning = false {
        didSet { if isRunning != oldValue { Ticker.shared.setActive(isRunning) } }
    }
    /// The whole app's CPU use (all threads, share of one core): drawing included, unlike `cpuLoad`.
    /// (not @Published: the top bar's live text reads it on its tick — publishing it rebuilt the whole window)
    private(set) var appCPU: Float = 0
    private var lastUsage: (cpu: Double, wall: Double)?

    private func sampleAppCPU() {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        let cpu = Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6
            + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
        let wall = ProcessInfo.processInfo.systemUptime
        if let last = lastUsage, wall - last.wall > 0.1 {
            let v = Float((cpu - last.cpu) / (wall - last.wall))
            appCPU = appCPU == 0 ? v : appCPU * 0.6 + v * 0.4
        }
        lastUsage = (cpu, wall)
    }
    /// Transport (▶ ❚❚ ■ on the clock box): the beat runs, holds, or rewinds to the start.
    @Published private(set) var transport: GraphHost.Transport = .play
    func setTransport(_ t: GraphHost.Transport) {
        transport = t
        host.transport(t)
    }
    @Published var audioStatus = "audio off"
    @Published var audioError: String?
    @Published var hw: HardwareCounts
    @Published var inputChoices: [DeviceChoice] = []
    @Published var outputChoices: [DeviceChoice] = []
    @Published var inputUID: String?
    /// Help mode (the ? button): pointing at things explains them in a panel.
    @Published var helpMode = false { didSet { if !helpMode { helpTopics = [] } } }
    /// What's under the pointer, innermost last (a parameter inside a box, say).
    @Published private(set) var helpTopics: [HelpTopic] = []
    func hoverHelp(_ t: HelpTopic, inside: Bool) {
        helpTopics.removeAll { $0.id == t.id }
        if inside { helpTopics.append(t) }
    }

    /// Bumped when a custom colour changes, so every view redraws with it.
    @Published private(set) var colourVersion = 0
    /// A colour, the contrast or the phosphor changed: redraw in it — at most every 80 ms while one is being dragged
    /// (redrawing every box for every step of a drag took more than a whole core).
    func coloursChanged() {
        guard !colourPending else { return }
        colourPending = true
        let wait = max(0, 0.08 - (CACurrentMediaTime() - lastColourChange))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            self.colourPending = false
            self.lastColourChange = CACurrentMediaTime()
            self.colourVersion &+= 1
        }
    }
    private var colourPending = false
    private var lastColourChange: CFTimeInterval = 0
    /// The colours panel (palette button) is open.
    @Published var showColours = false {
        didSet {
            #if os(macOS)
            // the system colour window goes when the panel is closed (not when the panel is redrawn for a new colour)
            if !showColours && oldValue { NSColorPanel.shared.close() }
            #endif
        }
    }
    /// View ▸ Hide cables: the patch cords aren't drawn (and can't be picked); patching still shows the one you drag.
    /// view ▸ Patch map: a small overview of the whole patch in the corner (click / drag it to go there).
    @Published var showMap = UserDefaults.standard.bool(forKey: "showMap") {
        didSet { UserDefaults.standard.set(showMap, forKey: "showMap") }
    }
    @Published var hideCables = UserDefaults.standard.bool(forKey: "hideCables") {
        didSet {
            UserDefaults.standard.set(hideCables, forKey: "hideCables")
            if hideCables { selectedCable = nil }
        }
    }

    /// Light / dark colour scheme for the whole app (remembered).
    @Published var lightScheme: Bool = Theme.light {
        didSet { Theme.light = lightScheme; CustomColours.schemeChanged(); UserDefaults.standard.set(lightScheme, forKey: "lightScheme"); coloursChanged() }
    }
    /// hud's phosphor colour, 0xRRGGBB (view ▸ Skin, or the colours panel) (remembered).
    @Published var hudPhosphor: UInt32 = Theme.phosphor {
        didSet {
            guard hudPhosphor != oldValue else { return }
            Theme.phosphor = hudPhosphor; CustomColours.schemeChanged(); UserDefaults.standard.set(Int(hudPhosphor), forKey: "hudPhosphorRGB"); coloursChanged()
        }
    }
    /// The contrast of text, bars and lines (colours panel), 0…1, 0.5 as designed (remembered).
    @Published var ink: Double = Theme.ink {
        didSet {
            guard ink != oldValue else { return }
            Theme.ink = ink; CustomColours.schemeChanged(); UserDefaults.standard.set(ink, forKey: "ink"); coloursChanged()
        }
    }
    /// The skin (view ▸ Skin): 0 classic, 1 terminal, 2 hud (remembered).
    @Published var skin: Int = Theme.skin {
        didSet { Theme.skin = skin; CustomColours.schemeChanged(); UserDefaults.standard.set(skin, forKey: "skin"); coloursChanged() }
    }
    @Published var outputUID: String?
    @Published var inputName = "—"
    @Published var outputName = "—"
    // MARK: File browser
    @Published var showFiles = false
    @Published var browserFolders: [URL] = []
    @Published var addingFolder = false

    private func restoreFolders() {
        let datas = UserDefaults.standard.array(forKey: "browserFolders") as? [Data] ?? []
        var urls: [URL] = []
        for d in datas {
            var stale = false
            #if os(macOS)
            let opts: URL.BookmarkResolutionOptions = [.withSecurityScope]
            #else
            let opts: URL.BookmarkResolutionOptions = []
            #endif
            if let u = try? URL(resolvingBookmarkData: d, options: opts, relativeTo: nil, bookmarkDataIsStale: &stale) {
                _ = u.startAccessingSecurityScopedResource()   // keep access for the session
                urls.append(u)
            }
        }
        browserFolders = urls
    }

    func addFolder(_ url: URL) {
        _ = url.startAccessingSecurityScopedResource()
        #if os(macOS)
        let opts: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
        let opts: URL.BookmarkCreationOptions = []
        #endif
        guard let data = try? url.bookmarkData(options: opts, includingResourceValuesForKeys: nil, relativeTo: nil) else {
            audioError = "Couldn't keep access to that folder."
            return
        }
        var datas = UserDefaults.standard.array(forKey: "browserFolders") as? [Data] ?? []
        datas.append(data)
        UserDefaults.standard.set(datas, forKey: "browserFolders")
        if !browserFolders.contains(url) { browserFolders.append(url) }
    }

    func removeFolder(_ url: URL) {
        guard let i = browserFolders.firstIndex(of: url) else { return }
        browserFolders.remove(at: i)
        var datas = UserDefaults.standard.array(forKey: "browserFolders") as? [Data] ?? []
        if i < datas.count { datas.remove(at: i) }
        UserDefaults.standard.set(datas, forKey: "browserFolders")
    }

    /// Module waiting for an audio file from the file picker.
    @Published var audioImportTarget: UUID? {
        didSet { if let t = audioImportTarget { importDestination = t } }
    }
    private var importDestination: UUID?

    let host = GraphHost()
    let io: AudioIO
    private var autosaveWork: DispatchWorkItem?
    private var bufferTimer: Timer?
    private var seenVersion: [ObjectIdentifier: Int] = [:]
    private var analyzeWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []

    public init() {
        io = AudioIO(host: host)
        let d = UserDefaults.standard
        hw = HardwareCounts(inputs: d.object(forKey: "hwInputs") as? Int ?? 12,
                            outputs: d.object(forKey: "hwOutputs") as? Int ?? 8)
        inputUID = d.string(forKey: "inputUID")
        outputUID = d.string(forKey: "outputUID")
        patch = PatchStore.loadAutosave() ?? DefaultPatch.make()
        patch = ControlLink.reconciled(patch)
        history = UndoHistory(committed: patch)
        BoxLayout.rebuildUsage(patch)
        followClockInputs()                     // just notes which clock inlets are patched
        host.load(patch)
        restoreFolders()
        restoreBuffers()
        restoreFile()
        bufferTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchBuffers() }
        }
        hostedZoom.scale = viewport.scale
        hostedZoom.offset = viewport.offset
        Ticker.shared.setActive(false)          // displays tick slowly until audio is on
        let cpuTimer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleAppCPU() }
        }
        RunLoop.main.add(cpuTimer, forMode: .common)
        #if os(iOS)
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            let reason = AVAudioSession.RouteChangeReason(rawValue: raw)
            // only plugging / unplugging: .override and the like come from our own start setting the route
            guard reason == .newDeviceAvailable || reason == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated { self?.scheduleRouteCheck() }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
            if AVAudioSession.InterruptionType(rawValue: raw) == .ended {
                MainActor.assumeIsolated { self?.restartAudio() }
            }
        })
        #endif
        #if os(macOS)
        io.onDevicesChanged = { [weak self] in
            MainActor.assumeIsolated { self?.devicesChanged() }
        }
        io.onActiveDeviceChanged = { [weak self] in
            MainActor.assumeIsolated { self?.scheduleRestartCheck() }
        }
        #else
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartAudio() }
        })
        #endif
    }

    // MARK: Audio

    private var restartCheck: DispatchWorkItem?
    #if os(iOS)
    /// The route audio last started on (AudioIO.routeSignature).
    private var startedRoute = ""
    private var routeCheck: DispatchWorkItem?
    /// An interface arriving or leaving sends several notices while the system switches over: wait for it to
    /// settle, then restart once — and only if what's connected really changed.
    private func scheduleRouteCheck() {
        routeCheck?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.wantsAudio else { return }
                if self.io.isStarting { self.scheduleRouteCheck(); return }
                if AudioIO.routeSignature() != self.startedRoute || !self.isRunning { self.restartAudio() }
            }
        }
        routeCheck = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }
    #endif
    private var lastDeviceUIDs: [String] = []

    #if os(macOS)
    private func devicesChanged() {
        io.listDevices { [weak self] all in
            MainActor.assumeIsolated {
                guard let self else { return }
                let uids = all.map(\.uid).sorted()
                guard uids != self.lastDeviceUIDs else { return }   // ignore our own aggregate appearing/disappearing
                self.lastDeviceUIDs = uids
                self.refreshDevices()
                self.scheduleRestartCheck()
            }
        }
    }
    #endif

    /// Debounced: restart the engine if a device in use vanished, changed rate, or a preferred one came back.
    private func scheduleRestartCheck() {
        restartCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isRunning || self.wantsAudio, !self.io.isStarting else { return }
                #if os(macOS)
                self.io.checkNeedsRestart { needs in
                    MainActor.assumeIsolated { if needs && self.wantsAudio && !self.io.isStarting { self.restartAudio() } }
                }
                #endif
            }
        }
        restartCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func refreshDevices() {
        #if os(macOS)
        io.listDevices { [weak self] all in       // read in the background: the device list can stall too
            MainActor.assumeIsolated {
                guard let self else { return }
                self.inputChoices = [DeviceChoice(id: "none", name: "off"), DeviceChoice(id: "", name: "automatic (disting NT if connected)")]
                    + all.filter { $0.inputChannels > 0 }.map { DeviceChoice(id: $0.uid, name: "\($0.name)  (\($0.inputChannels) ch)") }
                self.outputChoices = [DeviceChoice(id: "off", name: "off (patch keeps running, silent)"), DeviceChoice(id: "", name: "default")]
                    + all.filter { $0.outputChannels > 0 }.map { DeviceChoice(id: $0.uid, name: "\($0.name)  (\($0.outputChannels) ch)") }
            }
        }
        #else
        inputChoices = [DeviceChoice(id: "none", name: "off"), DeviceChoice(id: "", name: "automatic")]
            + AudioIO.availableInputs().map { DeviceChoice(id: $0.uid, name: $0.name) }
        outputChoices = [DeviceChoice(id: "off", name: "off (patch keeps running, silent)"),
                         DeviceChoice(id: "", name: "connected device"),
                         DeviceChoice(id: "speaker", name: "iPad speakers")]
        #endif
    }

    func selectInput(_ uid: String) {
        inputUID = uid.isEmpty ? nil : uid
        UserDefaults.standard.set(inputUID, forKey: "inputUID")
        restartAudio()
    }

    func selectOutput(_ uid: String) {
        outputUID = uid.isEmpty ? nil : uid
        UserDefaults.standard.set(outputUID, forKey: "outputUID")
        restartAudio()
    }

    func startAudio() {
        refreshDevices()
        MIDIHub.shared.start()
        ArrangeNode.onTakes = { [weak self] node, takes in self?.addTakes(node, takes) }
        AVAudioApplication.requestRecordPermission { granted in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if !granted { self.audioError = "Microphone/audio input permission is off — inputs will be silent." }
                    self.restartAudio()
                }
            }
        }
    }

    /// Whether the user wants audio on (so a hot-plugged device brings it back).
    private var wantsAudio = false

    /// Keeps macOS App Nap from throttling audio and displays while the engine runs.
    private var activity: NSObjectProtocol?

    private func holdActivity(_ on: Bool) {
        if on, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical],
                                                             reason: "Processing live audio")
        } else if !on, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
    }

    func stopAudio() {
        holdActivity(false)
        wantsAudio = false
        io.stop()                          // returns at once; the device is released in the background
        host.clearReadouts()
        isRunning = false
        audioStatus = "audio off"
    }

    private var slowStartNote: DispatchWorkItem?

    func restartAudio() {
        wantsAudio = true
        io.inputUID = inputUID
        io.muteOutput = outputUID == "off"
        #if os(macOS)
        io.outputUID = outputUID == "off" ? nil : outputUID      // off still clocks from the default output
        #else
        io.outputToSpeaker = outputUID == "speaker"
        #endif
        // The device work happens in the background (macOS / iPadOS audio can stall for seconds, e.g. while
        // an interface is plugged in or out); the window keeps working and says what it's waiting for.
        isRunning = false
        audioStatus = "starting audio…"
        slowStartNote?.cancel()
        let note = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.io.isStarting else { return }
                self.audioStatus = "waiting for the system audio…"
            }
        }
        slowStartNote = note
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: note)
        io.start(prepare: { [weak self] sr in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.host.setSampleRate(sr)
                self.host.prepareForStart()
            }
        }, done: { [weak self] error in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.slowStartNote?.cancel()
                if let error {
                    self.isRunning = false
                    self.audioStatus = "audio off"
                    self.audioError = error.localizedDescription
                    return
                }
                self.isRunning = true
                #if os(iOS)
                self.startedRoute = AudioIO.routeSignature()
                #endif
                self.holdActivity(true)
                self.audioError = nil
                self.inputName = self.io.inputName
                self.outputName = self.io.outputName
                let counts = HardwareCounts(inputs: self.io.inputChannels, outputs: self.io.outputChannels)
                if counts != self.hw {
                    self.hw = counts
                    UserDefaults.standard.set(counts.inputs, forKey: "hwInputs")
                    UserDefaults.standard.set(counts.outputs, forKey: "hwOutputs")
                }
                let khz = self.io.sampleRate / 1000
                self.audioStatus = "\(khz.formatted(.number.precision(.fractionLength(0...1))))k · "
                    + "\(self.io.bufferFrames) · \(self.io.latencyMs.formatted(.number.precision(.fractionLength(1))))ms"
                self.refreshDevices()
            }
        })
    }

    var cpuLoad: Float { io.cpuLoad }
    var cpuPeak: Float { io.cpuPeak }
    var bpm: Double { host.clockBPM }
    var externalClock: Bool { host.externalClock }

    // MARK: Tempo (top bar)

    /// The clock box that sets the tempo, if any.
    private var clockNode: PatchNode? { patch.nodes.first { $0.kind == "clock" } }
    /// The tempo can be set from the top bar unless a clock is following the modular.
    var tempoEditable: Bool {
        guard let c = clockNode else { return true }
        return (c.params["source"] ?? 0) > 0.5            // internal
    }
    /// The tempo that's set (not the measured one).
    var setTempo: Double {
        if let c = clockNode { return Double(c.params["bpm"] ?? 120) }
        return patch.tempo ?? 120
    }
    func setTempo(_ bpm: Double) {
        let b = min(max(bpm.isFinite ? bpm : 120, 20), 300)
        if let c = clockNode, let spec = ModuleRegistry.spec("clock"), let i = spec.paramIndex("bpm") {
            setParam(c.id, i, Float(b))
        } else {
            patch.tempo = b
            host.defaultBPM = b
            scheduleAutosave()
        }
    }

    // MARK: Coordinates

    func toCanvas(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - viewOffset.width) / viewScale, y: (p.y - viewOffset.height) / viewScale)
    }

    func toScreen(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x * viewScale + viewOffset.width, y: p.y * viewScale + viewOffset.height)
    }

    var viewCenterInCanvas: CGPoint {
        toCanvas(CGPoint(x: viewSize.width / 2 - 90, y: viewSize.height / 3))
    }

    // MARK: Editing

    func node(_ id: UUID) -> DSPNode? { host.node(id) }

    func addNode(kind: String, at p: CGPoint) {
        guard ModuleRegistry.spec(kind) != nil else { return }
        let n = PatchNode(kind: kind, x: p.x.rounded(), y: p.y.rounded())
        patch.nodes.append(n)
        selectedNodes = [n.id]
        selectedCable = nil
        topologyChanged()
    }

    /// Copy a box (settings, collapsed/bypass state, and any recorded audio) — no cables.
    /// It appears just below-right of the original, on top of everything, selected.
    func duplicate(_ id: UUID) {
        guard let src = patch.nodes.first(where: { $0.id == id }) else { return }
        var copy = src
        copy.id = UUID()
        copy.x = src.x + 24
        copy.y = src.y + 24
        patch.nodes.append(copy)
        topologyChanged()
        if let a = host.node(id) as? SampleBufferNode, let b = host.node(copy.id) as? SampleBufferNode {
            let audio = a.snapshot()
            if !audio.isEmpty { b.load(audio) }
        }
        copyRackPads(from: id, to: copy.id)
        select(copy.id)
    }

    func removeSelection() {
        if let c = selectedCable {
            patch.cables.removeAll { $0.id == c }
            selectedCable = nil
            topologyChanged()
            return
        }
        guard !selectedNodes.isEmpty else { return }
        let ids = selectedNodes
        patch.nodes.removeAll { ids.contains($0.id) }
        patch.cables.removeAll { ids.contains($0.fromNode) || ids.contains($0.toNode) }
        if let gs = patch.groups {
            patch.groups = gs.map { g -> PatchGroup in var g = g; g.members.removeAll { ids.contains($0) }; return g }
                .filter { $0.members.count >= 2 }
        }
        selectedNodes = []
        topologyChanged()
    }

    func removeNode(_ id: UUID) {
        try? FileManager.default.removeItem(at: sampleURL(id))
        selectedNodes = [id]
        selectedCable = nil
        removeSelection()
    }

    func removeCable(_ id: UUID) {
        patch.cables.removeAll { $0.id == id }
        if selectedCable == id { selectedCable = nil }
        topologyChanged()
    }

    func select(_ id: UUID) {
        selectedNodes = [id]
        selectedCable = nil
    }

    // MARK: Multi-selection (select tool, ⇧-click, marquee)

    /// Select tool on: dragging empty canvas draws a selection box, tapping a box title adds / removes it.
    @Published var selectMode = false

    func toggleSelected(_ id: UUID) {
        if selectedNodes.contains(id) { selectedNodes.remove(id) } else { selectedNodes.insert(id) }
        selectedCable = nil
    }

    /// Select every box that overlaps `rect` (canvas coordinates).
    func select(in rect: CGRect, adding: Bool) {
        let hits = patch.nodes.filter { n in
            guard let spec = ModuleRegistry.spec(n.kind) else { return false }
            let r = CGRect(x: n.x, y: n.y, width: BoxLayout.width(n), height: BoxLayout.height(n, spec, hw))
            return r.intersects(rect)
        }.map(\.id)
        selectedNodes = adding ? selectedNodes.union(hits) : Set(hits)
        selectedCable = nil
    }

    /// Duplicate the selected boxes together with the cables between them; the copies become the selection.
    func duplicateSelection() {
        let ids = selectedNodes
        guard !ids.isEmpty else { return }
        var map: [UUID: UUID] = [:]
        var copies: [PatchNode] = []
        for n in patch.nodes where ids.contains(n.id) {
            var c = n
            c.id = UUID()
            c.x = n.x + 30; c.y = n.y + 30
            map[n.id] = c.id
            copies.append(c)
        }
        patch.nodes.append(contentsOf: copies)
        for c in patch.cables where ids.contains(c.fromNode) && ids.contains(c.toNode) {
            patch.cables.append(PatchCable(fromNode: map[c.fromNode]!, fromPort: c.fromPort, toNode: map[c.toNode]!, toPort: c.toPort))
        }
        topologyChanged()
        for (old, new) in map {
            if let a = host.node(old) as? SampleBufferNode, let b = host.node(new) as? SampleBufferNode {
                let audio = a.snapshot()
                if !audio.isEmpty { b.load(audio) }
            }
            copyRackPads(from: old, to: new)
        }
        selectedNodes = Set(map.values)
    }

    // MARK: Groups

    var groups: [PatchGroup] { patch.groups ?? [] }

    /// Group the selected boxes (taking them out of any other group).
    func groupSelection() {
        let ids = patch.nodes.map(\.id).filter { selectedNodes.contains($0) }
        guard ids.count >= 2 else { return }
        var gs = groups.map { g -> PatchGroup in var g = g; g.members.removeAll { ids.contains($0) }; return g }
        gs.removeAll { $0.members.count < 2 }
        var k = gs.count + 1
        while gs.contains(where: { $0.name == "group \(k)" }) { k += 1 }
        gs.append(PatchGroup(name: "group \(k)", members: ids))
        patch.groups = gs
        scheduleAutosave()
    }

    /// The groups the selection touches.
    var selectedGroups: [PatchGroup] { groups.filter { $0.members.contains { selectedNodes.contains($0) } } }

    func ungroupSelection() {
        let hit = Set(selectedGroups.map(\.id))
        guard !hit.isEmpty else { return }
        patch.groups = groups.filter { !hit.contains($0.id) }
        scheduleAutosave()
    }

    func selectGroup(_ g: PatchGroup) {
        selectedNodes = Set(g.members)
        selectedCable = nil
    }

    func renameGroup(_ id: UUID, _ name: String) {
        guard var gs = patch.groups, let i = gs.firstIndex(where: { $0.id == id }) else { return }
        gs[i].name = name.isEmpty ? gs[i].name : name
        patch.groups = gs
        scheduleAutosave()
    }

    /// The backdrop rectangle of a group (canvas coordinates): its boxes plus a margin, with room for the name.
    func groupRect(_ g: PatchGroup) -> CGRect? {
        var r: CGRect?
        for id in g.members {
            guard let n = patch.nodes.first(where: { $0.id == id }), let spec = ModuleRegistry.spec(n.kind) else { continue }
            let b = CGRect(x: n.x, y: n.y, width: BoxLayout.width(n), height: BoxLayout.height(n, spec, hw))
            r = r.map { $0.union(b) } ?? b
        }
        return r.map { CGRect(x: $0.minX - 14, y: $0.minY - 30, width: $0.width + 28, height: $0.height + 44) }
    }

    /// Switch the selected boxes off — or, if they're all off already, back on.
    func bypassSelection() {
        let ids = patch.nodes.filter { selectedNodes.contains($0.id) && (ModuleRegistry.spec($0.kind)?.bypass ?? .none) != .none }
        guard !ids.isEmpty else { return }
        let allOff = ids.allSatisfy(\.bypassed)
        for n in ids where n.bypassed == allOff { toggleBypass(n.id) }
    }

    /// Move every selected box along with the one being dragged.
    private var groupDragStart: [UUID: CGPoint] = [:]
    func beginGroupDrag() {
        groupDragStart = Dictionary(uniqueKeysWithValues: patch.nodes.filter { selectedNodes.contains($0.id) }.map { ($0.id, CGPoint(x: $0.x, y: $0.y)) })
    }
    func groupDrag(by d: CGSize) { dragMove(Set(groupDragStart.keys), by: d) }
    func endGroupDrag() { endDragMove(); groupDragStart = [:] }

    /// While boxes are dragged only this changes — the patch is written once, when they're let go.
    /// (Writing the patch on every pointer move made every box on screen rebuild itself each time.)
    let dragState = DragState()
    /// Where each box can be grabbed (box coordinates, unzoomed) — see DragZone.
    var dragZones: [UUID: [Int: CGRect]] = [:]
    /// The canvas is moving a box straight from the pointer: the boxes' own drag gestures stand aside.
    var nativeDrag = false
    private var nativeGroup = false, nativeID: UUID?

    /// The canvas's own box drags (from DragZones). `point` is in canvas-view coordinates.
    func nativeDragBegan(_ id: UUID) {
        nativeID = id
        nativeGroup = selectedNodes.contains(id) && selectedNodes.count > 1
        // selecting re-renders the box (its × button appears): done when it's let go, so the first movement
        // shows straight away instead of after that
        if nativeGroup { beginGroupDrag() }
    }
    func nativeDragMoved(by screen: CGSize, at point: CGPoint) {
        guard let id = nativeID else { return }
        let d = CGSize(width: screen.width / viewScale, height: screen.height / viewScale)
        if nativeGroup { groupDrag(by: d) } else {
            dragMove([id], by: d)
            updateInsertCandidate(for: id, at: point)
        }
    }
    func nativeDragEnded() {
        guard let id = nativeID else { return }
        nativeID = nil
        if nativeGroup { endGroupDrag() } else { endDragMove(); finishInsert(id); select(id) }
        nativeGroup = false
        scheduleAutosave()
    }
    func dragMove(_ ids: Set<UUID>, by d: CGSize) {
        if dragState.ids != ids { dragState.ids = ids }
        dragState.delta = d
        dragState.moved?()
    }
    func endDragMove() {
        let d = dragState.delta, ids = dragState.ids
        guard !ids.isEmpty else { return }
        var p = patch
        for i in p.nodes.indices where ids.contains(p.nodes[i].id) {
            p.nodes[i].x = max(-2000, (p.nodes[i].x + d.width).rounded())
            p.nodes[i].y = max(-2000, (p.nodes[i].y + d.height).rounded())
        }
        patch = p
        refreshPins()
        dragState.ids = []
        dragState.delta = .zero
    }

    func clearSelection() {
        selectedNodes = []
        selectedCable = nil
    }

    func moveNode(_ id: UUID, to p: CGPoint) {
        guard let i = patch.index(of: id) else { return }
        patch.nodes[i].x = max(-2000, p.x.rounded())
        patch.nodes[i].y = max(-2000, p.y.rounded())
    }

    /// Resize a box (canvas points). nil restores the module's default size.
    func resizeNode(_ id: UUID, width: CGFloat?, display: CGFloat?) {
        guard let i = patch.index(of: id) else { return }
        let n = patch.nodes[i]
        patch.nodes[i].w = width.map { Double(max($0, BoxLayout.defaultWidth(n)).rounded()) }
        patch.nodes[i].dh = display.map { Double(max($0, BoxLayout.defaultReadoutHeight(n)).rounded()) }
    }

    func toggleBypass(_ id: UUID) {
        guard let i = patch.index(of: id) else { return }
        patch.nodes[i].bypassed.toggle()
        let on = !patch.nodes[i].bypassed
        if on, let spec = ModuleRegistry.spec(patch.nodes[i].kind), spec.bypass == .through,
           !(host.node(id) is SampleBufferNode) {
            // switching an effect back on: start with empty buffers, not whatever it held when switched off
            host.renew(id, in: patch)
            restoreBuffers()
        } else {
            host.node(id)?.bypassed = patch.nodes[i].bypassed
        }
        scheduleAutosave()
    }

    // MARK: Drop a box onto a cable

    /// Cable(s) a dragged box would be inserted into (highlighted while dragging).
    @Published var insertCandidates: Set<UUID> = []

    private func bezierPoint(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        cablePoint(a, b, t, scale: viewScale)     // same shape as the drawn cables (screen space)
    }

    private func cableScreenEnds(_ c: PatchCable) -> (CGPoint, CGPoint)? {
        guard let ai = patch.index(of: c.fromNode), let bi = patch.index(of: c.toNode) else { return nil }
        let a = patch.nodes[ai], b = patch.nodes[bi]
        guard let sa = ModuleRegistry.spec(a.kind), let sb = ModuleRegistry.spec(b.kind),
              let dest = BoxLayout.destination(b, sb, hw, port: c.toPort) else { return nil }
        return (toScreen(BoxLayout.outlet(a, sa, hw, c.fromPort)), toScreen(dest))
    }

    /// While dragging box `id`, find an audio cable under the pointer it could be inserted into.
    func updateInsertCandidate(for id: UUID, at screen: CGPoint) {
        guard let n = patch.nodes.first(where: { $0.id == id }), let spec = ModuleRegistry.spec(n.kind),
              !spec.inputs.isEmpty, !spec.outputs.isEmpty,
              !patch.cables.contains(where: { $0.fromNode == id || $0.toNode == id }) else {
            if !insertCandidates.isEmpty { insertCandidates = [] }
            return
        }
        var best: (PatchCable, CGFloat)?
        for c in patch.cables where c.toPort < kParamPortBase {
            guard let (a, b) = cableScreenEnds(c) else { continue }
            for k in 0...32 {
                let q = bezierPoint(a, b, CGFloat(k) / 32)
                let d = hypot(q.x - screen.x, q.y - screen.y)
                if d < 26 && d < (best?.1 ?? .infinity) { best = (c, d) }
            }
        }
        guard let (c, _) = best else { if !insertCandidates.isEmpty { insertCandidates = [] }; return }
        // a stereo pair between the same two boxes goes through together
        let pair = patch.cables.filter { $0.fromNode == c.fromNode && $0.toNode == c.toNode && $0.toPort < kParamPortBase }
        let ids = Set(pair.map(\.id))
        if ids != insertCandidates { insertCandidates = ids }
    }

    /// Box `id` was dropped: wire it in between the highlighted cable(s).
    func finishInsert(_ id: UUID) {
        defer { insertCandidates = [] }
        guard !insertCandidates.isEmpty, let n = patch.nodes.first(where: { $0.id == id }),
              let spec = ModuleRegistry.spec(n.kind) else { return }
        let old = patch.cables.filter { insertCandidates.contains($0.id) }.sorted { $0.toPort < $1.toPort }
        guard !old.isEmpty else { return }
        // L / R — or A / B (scope): the second side of a stereo pair goes through the second channel
        let lIn = spec.inputs.firstIndex(of: "L") ?? 0
        let rIn = spec.inputs.firstIndex(of: "R") ?? spec.inputs.firstIndex(of: "B")
        let lOut = spec.outputs.firstIndex { $0.hasSuffix("L") } ?? 0
        let rOut = spec.outputs.firstIndex { $0.hasSuffix("R") } ?? spec.outputs.firstIndex(of: "B")
        func isRight(_ c: PatchCable, _ k: Int) -> Bool {
            if let a = patch.nodes.first(where: { $0.id == c.fromNode }), let sa = ModuleRegistry.spec(a.kind),
               c.fromPort < sa.outputs.count, sa.outputs[c.fromPort].hasSuffix("R") { return true }
            if let b = patch.nodes.first(where: { $0.id == c.toNode }), let sb = ModuleRegistry.spec(b.kind),
               c.toPort < sb.inputs.count, sb.inputs[c.toPort] == "R" { return true }
            return old.count > 1 && k > 0      // e.g. out 1 / 2: the second one is the right side
        }
        patch.cables.removeAll { insertCandidates.contains($0.id) }
        var made = Set<String>()
        for (k, c) in old.enumerated() {
            let right = isRight(c, k)
            let inP = right ? (rIn ?? lIn) : lIn
            let outP = right ? (rOut ?? lOut) : lOut
            let inKey = "\(c.fromNode)-\(c.fromPort)-\(inP)"
            if !made.contains(inKey) {
                patch.cables.append(PatchCable(fromNode: c.fromNode, fromPort: c.fromPort, toNode: id, toPort: inP))
                made.insert(inKey)
            }
            patch.cables.append(PatchCable(fromNode: id, fromPort: outP, toNode: c.toNode, toPort: c.toPort))
        }
        topologyChanged()
    }

    // MARK: Layout helpers

    var allCollapsed: Bool { !patch.nodes.isEmpty && patch.nodes.allSatisfy { $0.collapsed } }

    /// Collapse every box, or expand them all if they're all collapsed already.
    func toggleCollapseAll() {
        let target = !allCollapsed
        for i in patch.nodes.indices { patch.nodes[i].collapsed = target }
        scheduleAutosave()
    }

    private var layoutTimer: Timer?

    /// Tidy: signal flow left → right, chains kept in order and lined up, controllers in a row on top,
    /// unpatched boxes underneath, notes travel with their box (TidyLayout). Glides into place.
    func tidy() {
        isZooming = false
        guard !patch.nodes.isEmpty else { return }
        animateLayout(to: TidyLayout.layout(patch, hw))
        viewOffset = CGSize(width: 20, height: 20)
    }

    private func animateLayout(to target: [UUID: CGPoint]) {
        layoutTimer?.invalidate()
        let start = Dictionary(uniqueKeysWithValues: patch.nodes.map { ($0.id, CGPoint(x: $0.x, y: $0.y)) })
        let steps = 18
        var step = 0
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                step += 1
                let u = Double(step) / Double(steps)
                let e = 1 - pow(1 - u, 3)              // ease out
                for i in self.patch.nodes.indices {
                    let id = self.patch.nodes[i].id
                    guard let a = start[id], let b = target[id] else { continue }
                    self.patch.nodes[i].x = a.x + (b.x - a.x) * e
                    self.patch.nodes[i].y = a.y + (b.y - a.y) * e
                }
                if step >= steps { timer.invalidate(); self.scheduleAutosave() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        layoutTimer = t
    }

    func toggleCollapsed(_ id: UUID) {
        guard let i = patch.index(of: id) else { return }
        patch.nodes[i].collapsed.toggle()
        scheduleAutosave()
    }

    func setParam(_ id: UUID, _ index: Int, _ value: Float, linked: Bool = true) {
        guard let i = patch.index(of: id), let spec = ModuleRegistry.spec(patch.nodes[i].kind),
              index < spec.params.count else { return }
        let key = spec.params[index].key
        // dragging a choice row sends the same value many times — only real changes do anything
        // (each change redraws the patch, so this matters on a big one)
        if !spec.params[index].isTrigger, (patch.nodes[i].params[key] ?? spec.params[index].def) == value { return }
        defer { if linked { syncLinked(id, spec, index, value) } }
        if spec.kind == "chord", let mi = spec.paramIndex("mode") {
            // picking a chord type means "free"; a degree / size / scale means "in key" — so the change is heard
            let wants: Float? = key == "type" ? 1 : (["degree", "size", "scale"].contains(key) ? 0 : nil)
            if let w = wants, (patch.nodes[i].params["mode"] ?? spec.params[mi].def) != w {
                patch.nodes[i].params["mode"] = w
                host.node(id)?.base[mi] = w
            }
        }
        if spec.kind == "seq", key == "len", let seq = host.node(id) as? SeqNode {
            // growing past the old length: the new steps start as copies of the pattern (16 → 32 plays it twice)
            let old = SeqNode.length(patch.nodes[i].params[key] ?? spec.params[index].def), new = SeqNode.length(value)
            if new > old {
                for k in old..<new { seq.pitches[k] = seq.pitches[k % old]; seq.gates[k] = seq.gates[k % old] }
                patch.nodes[i].data["pitch"] = (0..<SeqNode.steps).map { seq.pitches[$0] }
                patch.nodes[i].data["gate"] = (0..<SeqNode.steps).map { seq.gates[$0] }
            }
        }
        if key == "div", Self.patternKinds.contains(spec.kind) {
            rescalePattern(id, spec, from: patch.nodes[i].params[key] ?? spec.params[index].def, to: value)
        }
        if autoRecording.contains(id) && !spec.params[index].isTrigger {
            recordAutomation(id, index, value, previous: patch.nodes[i].params[key] ?? spec.params[index].def)
        }
        let before = patch.nodes[i].params[key] ?? spec.params[index].def
        patch.nodes[i].params[key] = value
        host.node(id)?.base[index] = value
        followSync(i, id, spec, key)
        if FiveBraidsLayout.kinds.contains(spec.kind) { spreadVoices(id, i, spec, index, from: before, to: value) }
        switch (spec.kind, key) {
        case ("sampler", "sens"):
            scheduleAnalysis(id)
        case ("peq", "bands"):
            // spread the active bands across the spectrum when switching 3 / 5 / 8
            let n = ParametricEQ.bandCount(value)
            for (b, f) in ParametricEQ.defaultFrequencies(n).enumerated() {
                let fi = ParametricEQ.freqIndex(b), qi = ParametricEQ.qIndex(b)
                let q: Float = (b == 0 || b == n - 1) ? 0.7 : 1
                patch.nodes[i].params[spec.params[fi].key] = f
                patch.nodes[i].params[spec.params[qi].key] = q
                host.node(id)?.base[fi] = f
                host.node(id)?.base[qi] = q
            }
        default: break
        }
        scheduleAutosave()
    }

    /// five braids with "all voices" on: one voice's setting moves the same setting of the other four by as much
    /// (so the chord and the pan spread keep their shape).
    private var spreadingVoices = false
    private func spreadVoices(_ id: UUID, _ i: Int, _ spec: ModuleSpec, _ index: Int, from: Float, to: Float) {
        typealias L = FiveBraidsLayout
        guard !spreadingVoices, L.allIndex < spec.params.count,
              (patch.nodes[i].params["all"] ?? 0) > 0.5, let (v, s) = L.voiceSetting(index) else { return }
        spreadingVoices = true
        defer { spreadingVoices = false }
        let ps = spec.params[index]
        let d = ps.normalized(to) - ps.normalized(from)
        for k in 0..<L.voices where k != v {
            let j = L.base(k) + s, pj = spec.params[j]
            let now = patch.nodes[i].params[pj.key] ?? pj.def
            setParam(id, j, pj.value(fromNormalized: min(max(pj.normalized(now) + d, 0), 1)))
        }
    }

    // MARK: Automation (hold the header's record icon and move things: the box's changes loop for 4 bars)

    /// Boxes whose automation record button is held (or latched).
    @Published private(set) var autoRecording: Set<UUID> = []
    /// Per recording box: parameter → last lane slot written.
    private var autoTouched: [UUID: [Int: Int]] = [:]
    private var autoTimer: Timer?

    func hasAutomation(_ node: PatchNode) -> Bool { node.data.keys.contains { $0.hasPrefix("auto.") } }

    func isAutomated(_ node: PatchNode, _ index: Int, _ spec: ModuleSpec) -> Bool {
        index < spec.params.count && node.data[DSPNode.autoKey(spec.params[index].key)] != nil
    }

    /// Only boxes with something to automate get the icons.
    func canAutomate(_ spec: ModuleSpec) -> Bool {
        spec.kind != "out" && spec.kind != "in" && spec.params.contains { !$0.isTrigger }   // not on the hardware boxes
    }

    func startAutoRecord(_ id: UUID) {
        guard !autoRecording.contains(id), host.node(id) != nil else { return }
        autoRecording.insert(id)
        (host.node(id) as? KeysNode)?.recordingKeys = true      // keys: the notes you play are recorded too
        autoTouched[id] = [:]
        if autoTimer == nil {
            let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.autoTick() }
            }
            RunLoop.main.add(t, forMode: .common)
            autoTimer = t
        }
    }

    /// Release: the touched lanes go into the patch (one undo step) and start playing back.
    func stopAutoRecord(_ id: UUID) {
        guard autoRecording.contains(id) else { return }
        autoTick()
        autoRecording.remove(id)
        let touched = autoTouched.removeValue(forKey: id) ?? [:]
        if autoRecording.isEmpty { autoTimer?.invalidate(); autoTimer = nil }
        guard let n = host.node(id), let i = patch.index(of: id) else { return }
        if let k = n as? KeysNode {
            k.recordingKeys = false
            if k.recordedKeys {
                k.recordedKeys = false
                patch.nodes[i].data[KeysNode.laneKey] = Array(UnsafeBufferPointer(start: k.keyLane, count: DSPNode.autoSlots))
                scheduleAutosave()
            }
        }
        for p in touched.keys {
            let lane = Array(UnsafeBufferPointer(start: n.autoLane + p * DSPNode.autoSlots, count: DSPNode.autoSlots))
            patch.nodes[i].data[DSPNode.autoKey(n.spec.params[p].key)] = lane
            n.autoHold[p] = false
        }
        if !touched.isEmpty { scheduleAutosave() }
    }

    /// Reset: every lane of the box goes; parameters stay where they are now.
    func clearAutomation(_ id: UUID) {
        guard let i = patch.index(of: id) else { return }
        if autoRecording.contains(id) { stopAutoRecord(id) }
        let n = host.node(id)
        // leave each parameter at the value it is playing right now
        if let n, let spec = ModuleRegistry.spec(patch.nodes[i].kind) {
            for (k, p) in spec.params.enumerated() where n.autoOn[k] && !p.isTrigger {
                let v = n.params[k]
                if v.isFinite { patch.nodes[i].params[p.key] = v; n.base[k] = v }
            }
        }
        patch.nodes[i].data = patch.nodes[i].data.filter { !$0.key.hasPrefix("auto.") }
        n?.loadAutomation(patch.nodes[i].data)
        if let n { for (key, start) in n.defaultData where key.hasPrefix("auto.") { n.setData(key, start) } }   // keys notes
        scheduleAutosave()
    }

    private func recordAutomation(_ id: UUID, _ index: Int, _ value: Float, previous: Float) {
        guard let n = host.node(id) else { return }
        let slot = min(Int(n.autoPosition), DSPNode.autoSlots - 1)
        let lane = n.autoLane + index * DSPNode.autoSlots
        if autoTouched[id]?[index] == nil {
            // first touch: a new lane starts out holding the value the parameter had
            if !n.autoOn[index] {
                lane.update(repeating: previous, count: DSPNode.autoSlots)
                n.autoOn[index] = true
                n.autoCount += 1
            }
            n.autoHold[index] = true
            autoTouched[id, default: [:]][index] = slot
        }
        lane[slot] = value
    }

    /// While recording: every touched parameter keeps writing its current value as the loop moves on.
    private func autoTick() {
        for id in autoRecording {
            guard let n = host.node(id), let touched = autoTouched[id] else { continue }
            let cur = min(Int(n.autoPosition), DSPNode.autoSlots - 1)
            for (p, last) in touched {
                let lane = n.autoLane + p * DSPNode.autoSlots
                let v = n.base[p]
                var k = last, guardCount = 0
                while k != cur && guardCount < DSPNode.autoSlots {
                    k = (k + 1) % DSPNode.autoSlots
                    lane[k] = v
                    guardCount += 1
                }
                lane[cur] = v
                autoTouched[id]?[p] = cur
            }
        }
    }

    /// Drum rolls / piano roll: the eraser in the title bar. While it's on, a press or drag on the grid clears
    /// every note / hit it passes over (not saved with the patch).
    @Published private(set) var erasing: Set<UUID> = []
    func toggleEraser(_ id: UUID) { if erasing.contains(id) { erasing.remove(id) } else { erasing.insert(id) } }

    /// Drum rolls / piano roll: the clear (bin) button in the title bar. Undo brings the pattern back.
    static let patternKinds: Set<String> = ["rack", "drumsynth", "drums", "roll"]
    func clearPattern(_ id: UUID) {
        guard let n = patch.nodes.first(where: { $0.id == id }) else { return }
        switch n.kind {
        case "rack": setData(id, "hits", [Float](repeating: 0, count: RackLayout.pads * RackLayout.steps))
        case "drumsynth": setData(id, "hits", [Float](repeating: 0, count: DrumSynthLayout.voices * DrumSynthLayout.steps))
        case "drums": setData(id, "hits", [Float](repeating: 0, count: DrumsNode.steps * DrumsNode.lanes))
        case "roll": setData(id, "grid", [Float](repeating: 0, count: RollNode.steps * RollNode.rows))
        default: break
        }
    }

    /// A slide across the division row starts from one snapshot, so passing 1/16T on the way from
    /// 1/16 to 1/32 doesn't smear the pattern.
    private var rescaleBase: [UUID: (div: Float, values: [Float], len: Int)] = [:]
    private var rescaleEnd: [UUID: DispatchWorkItem] = [:]

    /// A drum / piano roll's division changed: keep the pattern in time (length and steps follow).
    private func rescalePattern(_ id: UUID, _ spec: ModuleSpec, from old: Float, to new: Float) {
        guard let n = host.node(id), let i = patch.index(of: id), let li = spec.paramIndex("len") else { return }
        let (key, lanes, empty, ptr): (String, Int, Float, UnsafeMutablePointer<Float>)
        switch n {
        case let r as RackNode: (key, lanes, empty, ptr) = ("hits", RackLayout.pads, 0, r.hits)
        case let d as DrumSynthNode: (key, lanes, empty, ptr) = ("hits", DrumSynthLayout.voices, 0, d.hits)
        case let d as DrumsNode: (key, lanes, empty, ptr) = ("hits", DrumsNode.lanes, 0, d.hits)
        case let r as RollNode: (key, lanes, empty, ptr) = ("grid", RollNode.rows, 0, r.grid)
        default: return
        }
        let steps = StepPattern.steps
        if rescaleBase[id] == nil {
            let len = Int((patch.nodes[i].params["len"] ?? spec.params[li].def).rounded())
            rescaleBase[id] = (old, Array(UnsafeBufferPointer(start: ptr, count: lanes * steps)), len)
        }
        guard let base = rescaleBase[id] else { return }
        let r = PatternRescale.rescale(base.values, lanes: lanes, steps: steps, length: base.len,
                                       fromDivision: base.div, toDivision: new, empty: empty)
        setData(id, key, r.values, step: false)
        patch.nodes[i].params["len"] = Float(r.length)
        n.base[li] = Float(r.length)
        rescaleEnd[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.rescaleBase[id] = nil } }
        rescaleEnd[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    /// The coloured frame around a box (nil = none). One undo step.
    static let highlightColours: [String] = ["#5aa9ff", "#ff5f5f", "#ffc030"]
    /// A dropdown opened from the canvas (a parameter's choices, the audio menu, a rack pad …): drawn by the
    /// canvas like the module list, at `at` (canvas-view point).
    struct PanelMenu: Identifiable { let id = UUID(); var items: [MenuItem]; var at: CGPoint }
    @Published var panelMenu: PanelMenu?
    /// The canvas's file drop, for displays that drag files (rec's list): hover / drop at a canvas-view point.
    var fileDropHover: ((CGPoint?, [URL]) -> Bool)?
    var fileDrop: (([URL], CGPoint) -> Bool)?
    /// A file being dragged inside the app (rec's list): its name follows the pointer.
    struct DragLabel: Equatable { var text: String; var at: CGPoint }
    @Published var dragLabel: DragLabel?
    /// Mac: a selection box being drawn with the right mouse button (canvas-view coordinates).
    @Published var rightMarquee: CGRect?
    /// The top bar menu that's open ("in", "out", "view", "file").
    @Published var barMenu: String?
    /// The box menu (right-click / long-press a title bar): which box, and where (canvas-view point).
    struct BoxMenu: Equatable { var id: UUID; var at: CGPoint }
    @Published var boxMenu: BoxMenu?
    func setHighlight(_ id: UUID, _ hex: String?) {
        guard let i = patch.index(of: id), patch.nodes[i].highlight != hex else { return }
        checkpoint()
        patch.nodes[i].highlight = hex
        checkpoint()
        scheduleAutosave()
    }

    /// text boxes
    func setText(_ id: UUID, _ text: String) {
        guard let i = patch.index(of: id) else { return }
        patch.nodes[i].text = text.isEmpty ? nil : text
        scheduleAutosave()
    }

    /// Boxes with sync / division / a free time or rate (delay, lfo, tremolo …): moving the division
    /// switches sync on, moving the free time / rate switches it off — no separate trip to the sync row.
    static let freeTimingKeys: Set<String> = ["time", "rate"]
    private func followSync(_ i: Int, _ id: UUID, _ spec: ModuleSpec, _ key: String) {
        guard let si = spec.paramIndex("sync"), spec.paramIndex("div") != nil,
              key == "div" || (Self.freeTimingKeys.contains(key) && Self.freeTimingKeys.contains(where: { spec.paramIndex($0) != nil }))
        else { return }
        let want: Float = key == "div" ? 1 : 0
        guard patch.nodes[i].params["sync"] ?? spec.params[si].def != want else { return }
        patch.nodes[i].params["sync"] = want
        host.node(id)?.base[si] = want
    }

    /// Save a module's pattern/step array (and hand it to the running module).
    /// Pattern edits (a tap or a painted stroke on a roll, the bin) arrive once, when the finger lifts, so
    /// each is its own undo step straight away — quick taps don't merge. A knob still settling is committed
    /// first, as its own step. `step: false` (sliding the division) leaves it to the usual pause instead.
    func setData(_ id: UUID, _ key: String, _ values: [Float], step: Bool = true) {
        setData(id, [key: values], step: step)
    }

    /// Several arrays from one edit (seq pitch + gate): one undo step.
    func setData(_ id: UUID, _ entries: [String: [Float]], step: Bool = true) {
        guard let i = patch.index(of: id) else { return }
        if step && !restoringHistory { checkpoint() }
        for (key, values) in entries {
            patch.nodes[i].data[key] = values
            host.node(id)?.setData(key, values)
        }
        if step && !restoringHistory { checkpoint() }
        scheduleAutosave()
    }

    func value(_ node: PatchNode, _ index: Int, _ spec: ModuleSpec) -> Float {
        node.params[spec.params[index].key] ?? spec.params[index].def
    }

    func fire(_ id: UUID, _ index: Int) {
        host.node(id)?.base[index] = 1
    }

    /// A box's trigger button clicked. five braids: its 1–5 switch the voice off / on (on again plays it).
    func pressTrigger(_ id: UUID, _ index: Int) {
        if let n = patch.nodes.first(where: { $0.id == id }), FiveBraidsLayout.kinds.contains(n.kind), let spec = ModuleRegistry.spec(n.kind) {
            let k = index - FiveBraidsLayout.trigIndex(0), oi = FiveBraidsLayout.onIndex(k)
            guard k >= 0, k < FiveBraidsLayout.voices, oi < spec.params.count else { fire(id, index); return }
            let on = value(n, oi, spec) > 0.5
            setParam(id, oi, on ? 0 : 1)
            if !on { fire(id, index) }
            scheduleAutosave()
            return
        }
        fire(id, index)
    }

    /// Whether a trigger button shows lit / unlit (five braids' voice switches); nil: an ordinary trigger.
    func triggerLit(_ node: PatchNode, _ spec: ModuleSpec, _ index: Int) -> Bool? {
        guard FiveBraidsLayout.kinds.contains(node.kind) else { return nil }
        let oi = FiveBraidsLayout.onIndex(index - FiveBraidsLayout.trigIndex(0))
        return oi < spec.params.count ? value(node, oi, spec) > 0.5 : nil
    }

    /// A parameter shows the modulation marker only for real modulation — a slider / knob patched into it
    /// is the same control as its own row, so the row itself moves instead.
    /// A fingerprint of what box `id` shows besides its own settings: its cables, selection, audio on / off.
    func boxRev(_ id: UUID) -> Int {
        var h = Hasher()
        for c in patch.cables where c.fromNode == id || c.toNode == id { h.combine(c) }
        h.combine(selectedNodes.contains(id)); h.combine(isRunning); h.combine(hw.inputs); h.combine(hw.outputs)
        return h.finalize()
    }

    func isModulated(_ id: UUID, _ param: Int) -> Bool {
        patch.cables.contains { c in
            c.toNode == id && c.toPort == kParamPortBase + param && !isControlNode(c.fromNode)
        }
    }

    private func isControlNode(_ id: UUID) -> Bool { ControlLink.isControl(patch, id) }

    /// slider / knob and the parameters they're patched into are locked together, both ways
    /// (rules in ControlLink, which the self-test checks).
    private func syncLinked(_ id: UUID, _ spec: ModuleSpec, _ index: Int, _ value: Float) {
        for u in ControlLink.updates(patch, changed: id, index: index, value: value) {
            setParam(u.node, u.index, u.value, linked: false)
        }
    }

    func isPortConnected(_ id: UUID, port: Int, output: Bool) -> Bool {
        output ? patch.cables.contains { $0.fromNode == id && $0.fromPort == port }
               : patch.cables.contains { $0.toNode == id && $0.toPort == port }
    }

    // MARK: Cables

    // MARK: fm voices and sysex banks

    /// fm: the voices to choose from — a loaded sysex bank (kept with the patch), else the 32 built-in ones.
    func fmVoices(_ id: UUID) -> (bank: String, voices: [(name: String, vced: [UInt8])]) {
        if let n = patch.nodes.first(where: { $0.id == id }), let b = n.data["bank"], b.count >= 155, b.count % 155 == 0 {
            let voices = stride(from: 0, to: b.count, by: 155).map { i -> (String, [UInt8]) in
                let v = b[i..<(i + 155)].map { UInt8(min(max($0.isFinite ? $0 : 0, 0), 127)) }
                return (FMVoice.name(v), v)
            }
            return (Self.text(n.data["bankName"]) ?? "bank", voices.map { (name: $0.0, vced: $0.1) })
        }
        return ("built-in", FMPresets.all.map { (name: $0.name, vced: $0.vced) })
    }
    /// fm: the voice playing now (its name).
    func fmVoiceName(_ n: PatchNode) -> String { Self.text(n.data["name"]) ?? FMPresets.all[0].name }
    static func text(_ v: [Float]?) -> String? {
        guard let v, !v.isEmpty else { return nil }
        return String(v.compactMap { $0.isFinite && $0 >= 32 && $0 < 127 ? Character(UnicodeScalar(UInt8($0))) : nil })
    }
    static func codes(_ s: String) -> [Float] { s.utf8.prefix(40).map { Float($0) } }
    /// fm: play voice `k` of its bank (every parameter but the selected operator and the level). One undo step.
    func loadFMVoice(_ id: UUID, _ k: Int) {
        let list = fmVoices(id).voices
        guard let i = patch.index(of: id), k >= 0, k < list.count, let spec = ModuleRegistry.spec("fm") else { return }
        checkpoint()
        let p = FMVoice.toParams(list[k].vced)
        for (j, ps) in spec.params.enumerated() where j != FMLayout.sel && j != FMLayout.level {
            patch.nodes[i].params[ps.key] = p[j]
            host.node(id)?.base[j] = p[j]
        }
        patch.nodes[i].data["name"] = Self.codes(list[k].name.isEmpty ? "voice \(k + 1)" : list[k].name)
        patch.nodes[i].data["voice"] = [Float(k)]
        checkpoint()
        scheduleAutosave()
    }
    /// fm: load a DX7 sysex file (a 32-voice bank, or one voice) into the box and play its first voice.
    @Published var sysexImportTarget: UUID?
    func loadSysex(from url: URL) {
        defer { sysexImportTarget = nil }
        guard let id = sysexImportTarget, let i = patch.index(of: id) else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: url) else { audioError = "Couldn't read that file."; return }
        let voices = FMVoice.parseSysex([UInt8](d))
        guard !voices.isEmpty else { audioError = "That isn't a DX7 sysex file (a 32-voice bank or a single voice)."; return }
        checkpoint()
        patch.nodes[i].data["bank"] = voices.flatMap { $0.map(Float.init) }
        patch.nodes[i].data["bankName"] = Self.codes(url.deletingPathExtension().lastPathComponent)
        loadFMVoice(id, 0)
    }
    /// fm: back to the 32 built-in voices.
    func resetFMBank(_ id: UUID) {
        guard let i = patch.index(of: id) else { return }
        checkpoint()
        patch.nodes[i].data["bank"] = nil; patch.nodes[i].data["bankName"] = nil
        loadFMVoice(id, 0)
    }

    /// samplerack / drumsynth: what a pad (voice) outlet carries — the sample's or the voice's name.
    func outletName(_ n: PatchNode, _ port: Int) -> String? {
        guard BoxLayout.hasLaneOutlets(n.kind), port >= 2 else { return nil }
        let k = port - 2
        if let r = host.node(n.id) as? RackNode, k < r.padNames.count { return r.padNames[k] }
        if let d = host.node(n.id) as? DrumSynthNode { return DrumSynthView(node: d, model: self, patchNode: n).name(k) }
        return nil
    }

    /// roll: the scroll wheel over its grid moves through the octaves. True when a roll took it.
    private var rollScrollRest: CGFloat = 0
    func scrollRoll(at c: CGPoint, by delta: CGFloat, precise: Bool) -> Bool {
        guard let i = topBox(at: c), patch.nodes[i].kind == "roll", let spec = ModuleRegistry.spec("roll"),
              let li = spec.paramIndex("low") else { return false }
        let n = patch.nodes[i]
        let geo = BoxGeo(n, spec, hw, selected: false, model: self)
        guard let d = geo.display, d.contains(CGPoint(x: c.x - n.x, y: c.y - n.y)) else { return false }
        // a wheel notch = one row; a trackpad scrolls smoothly (about 12 points per row)
        rollScrollRest += precise ? delta / 12 : (delta > 0 ? 1 : (delta < 0 ? -1 : 0))
        let rows = Int(rollScrollRest.rounded(.towardZero))
        guard rows != 0 else { return true }
        rollScrollRest -= CGFloat(rows)
        let low = Int((n.params["low"] ?? spec.params[li].def).rounded())
        let new = min(max(low + rows, RollNode.lowest), RollNode.lowest + RollNode.rows - RollNode.shown)
        if new != low { setParam(n.id, li, Float(new)) }
        return true
    }

    /// The box on top at a canvas point (boxes later in the patch are drawn over earlier ones), as its index.
    func topBox(at p: CGPoint) -> Int? {
        patch.nodes.indices.last { i in
            let n = patch.nodes[i]
            guard let spec = ModuleRegistry.spec(n.kind) else { return false }
            return CGRect(x: n.x, y: n.y, width: BoxLayout.width(n), height: BoxLayout.height(n, spec, hw)).contains(p)
        }
    }

    func finishCable(at screen: CGPoint) {
        defer { pendingCable = nil }
        guard let pc = pendingCable else { return }
        let p = toCanvas(screen)
        let radius = 24 / viewScale
        var best: (node: UUID, port: Int, d: CGFloat)?
        func consider(_ id: UUID, _ port: Int, _ q: CGPoint?) {
            guard let q else { return }
            let d = hypot(q.x - p.x, q.y - p.y)
            if d < radius && d < (best?.d ?? .infinity) { best = (id, port, d) }
        }
        // only the box on top answers where boxes overlap
        let top = topBox(at: p)
        for (k, n) in patch.nodes.enumerated() where n.id != pc.node && (top == nil || k >= top!) {
            guard let spec = ModuleRegistry.spec(n.kind) else { continue }
            let ports = BoxLayout.ports(n, spec, hw)
            if n.collapsed {
                // collapsed boxes only accept drops on the ports they still show
                if pc.fromOutput {
                    for k in BoxLayout.collapsedLeft(n, spec) { consider(n.id, k, BoxLayout.destination(n, spec, hw, port: k)) }
                } else {
                    for k in BoxLayout.collapsedRight(n, spec) { consider(n.id, k, BoxLayout.outlet(n, spec, hw, k)) }
                }
                continue
            }
            if pc.fromOutput {
                for k in ports.ins.indices { consider(n.id, k, BoxLayout.inlet(n, spec, hw, k)) }
                if !n.collapsed {
                    for k in BoxLayout.rowParams(spec, n) {
                        consider(n.id, kParamPortBase + k, BoxLayout.paramInlet(n, spec, hw, k))
                    }
                }
            } else {
                for k in ports.outs.indices { consider(n.id, k, BoxLayout.outlet(n, spec, hw, k)) }
            }
        }
        guard let b = best else { return }
        if pc.fromOutput {
            connect(from: pc.node, pc.port, to: b.node, b.port)
        } else {
            connect(from: b.node, b.port, to: pc.node, pc.port)
        }
    }

    func connect(from a: UUID, _ ap: Int, to b: UUID, _ bp: Int) {
        var bp = bp
        // knob / slider "multi": dropped on a mixer, control k moves channel k's level (all of them at once)
        if ap == ControlsLayout.multiOutlet, let ai = patch.index(of: a), ["knob", "slider"].contains(patch.nodes[ai].kind) {
            guard let mi = patch.index(of: b), ["mix", "smix"].contains(patch.nodes[mi].kind),
                  let mspec = ModuleRegistry.spec(patch.nodes[mi].kind) else { return }
            let n = min(ControlsLayout.count(patch.nodes[ai].params["count"] ?? 2), MixerLayout.maxChannels)
            let have = MixerLayout.channels(patch.nodes[mi].params["chans"] ?? 1)
            if have < n, let c = MixerLayout.channelChoices.firstIndex(where: { $0 >= n }), let ci = mspec.paramIndex("chans") {
                setParam(b, ci, Float(c))
            }
            for k in 0..<n {
                if let li = mspec.paramIndex("g\(k + 1)") { connect(from: a, k, to: b, kParamPortBase + li) }
            }
            return
        }
        // arrange's "multi" outlet: dropped on a mixer, every track goes into its own channel (L and R both
        // into it, at half level so a centred track keeps its loudness); anywhere else it makes no cable
        if ap == ArrangeLayout.multiOutlet, patch.nodes.first(where: { $0.id == a })?.kind == "arrange" {
            guard let ai = patch.index(of: a), let mi = patch.index(of: b), ["mix", "smix"].contains(patch.nodes[mi].kind) else { return }
            let stereo = patch.nodes[mi].kind == "smix"
            let n = min(ArrangeLayout.count(patch.nodes[ai].params["tracks"]), MixerLayout.maxChannels)
            let choice = MixerLayout.channelChoices.firstIndex { $0 >= n } ?? MixerLayout.channelChoices.count - 1
            patch.nodes[mi].params["chans"] = Float(max(choice, Int((patch.nodes[mi].params["chans"] ?? 1).rounded())))
            for k in 0..<n {
                for side in 0..<2 {
                    // stereo mix: L to the channel's L, R to its R; mix: both into its one inlet
                    let from = ArrangeLayout.firstTrackOutlet + 2 * k + side, to = stereo ? 2 * k + side : k
                    if !patch.cables.contains(where: { $0.fromNode == a && $0.fromPort == from && $0.toNode == b && $0.toPort == to }) {
                        patch.cables.append(PatchCable(fromNode: a, fromPort: from, toNode: b, toPort: to))
                    }
                }
                if !stereo {
                    patch.nodes[mi].params["g\(k + 1)"] = 0.5
                    host.node(b)?.base[ModuleRegistry.spec("mix")?.paramIndex("g\(k + 1)") ?? 0] = 0.5
                }
            }
            topologyChanged()
            return
        }
        // a fader / knob dropped on a mixer's channel inlet means "this controls that channel":
        // it links to the channel's level (a steady voltage into an audio inlet would do nothing audible)
        if isControlNode(a), bp < kParamPortBase, bp < MixerLayout.maxChannels,
           patch.nodes.first(where: { $0.id == b })?.kind == "mix",
           let level = ModuleRegistry.spec("mix")?.paramIndex("g\(bp + 1)") {
            bp = kParamPortBase + level
        }
        guard !patch.cables.contains(where: { $0.fromNode == a && $0.fromPort == ap && $0.toNode == b && $0.toPort == bp })
        else { return }
        patch.cables.append(PatchCable(fromNode: a, fromPort: ap, toNode: b, toPort: bp))
        // patching a fader / knob into a parameter: it picks up where the parameter is, so nothing jumps
        if isControlNode(a), bp >= kParamPortBase,
           let t = patch.nodes.first(where: { $0.id == b }), let ts = ModuleRegistry.spec(t.kind) {
            let pi = bp - kParamPortBase
            if pi < ts.params.count && !ts.params[pi].isTrigger {
                setParam(a, ControlsLayout.valueIndex(ap), ts.params[pi].normalized(value(t, pi, ts)), linked: false)
            }
        }
        topologyChanged()
    }

    // MARK: Patch files

    /// New: a fresh copy of your default patch (its audio comes along), or the built-in starter.
    func newPatch() { load(newPatchContents()) }

    func newPatchContents() -> Patch {
        guard let saved = PatchStore.loadUserDefault() else { return DefaultPatch.builtIn() }
        let (p, map) = saved.withFreshIDs()
        let fm = FileManager.default, src = PatchStore.defaultAudioDirectory, dst = Self.samplesDirectory
        for (old, new) in map {
            for (a, b) in audioFileNames(old).map({ ($0, $0.replacingOccurrences(of: old.uuidString, with: new.uuidString)) }) {
                let from = src.appendingPathComponent(a), to = dst.appendingPathComponent(b)
                guard fm.fileExists(atPath: from.path) else { continue }
                try? fm.removeItem(at: to)
                try? fm.copyItem(at: from, to: to)
            }
        }
        return p
    }

    @Published private(set) var hasUserDefault = PatchStore.hasUserDefault

    /// more → Set as default: New starts from this patch from now on (audio included).
    func setAsDefault() {
        flushBuffersToDisk()
        let fm = FileManager.default, dir = PatchStore.defaultAudioDirectory
        for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: f) }
        for n in patch.nodes {
            for name in audioFileNames(n.id) {
                let from = Self.samplesDirectory.appendingPathComponent(name)
                guard fm.fileExists(atPath: from.path) else { continue }
                try? fm.copyItem(at: from, to: dir.appendingPathComponent(name))
            }
        }
        if let data = try? PatchStore.encode(patch) { try? data.write(to: PatchStore.defaultURL, options: .atomic) }
        hasUserDefault = PatchStore.hasUserDefault
    }

    /// more → Reset default: New goes back to the built-in starter.
    func resetDefault() {
        let fm = FileManager.default
        try? fm.removeItem(at: PatchStore.defaultURL)
        try? fm.removeItem(at: PatchStore.defaultAudioDirectory)
        hasUserDefault = PatchStore.hasUserDefault
    }

    /// The audio files a box can own (buffer, rack pads and their names).
    private func audioFileNames(_ id: UUID) -> [String] {
        ["\(id.uuidString).caf"] + (0..<RackLayout.pads).flatMap { ["\(id.uuidString)-pad\($0).caf", "\(id.uuidString)-pad\($0).txt"] }
    }

    // MARK: The patch's own file (file → Save)

    /// The file this patch was opened from / last saved to; nil while it's untitled. Kept across launches.
    @Published private(set) var fileName: String?
    private var fileURL: URL?
    /// The patch as it was last opened or saved (nil: work that was never saved, e.g. unsaved at the last quit).
    private var savedPatch: Patch?

    var hasUnsavedChanges: Bool { savedPatch.map { $0 != patch } ?? true }

    private func restoreFile() {
        let d = UserDefaults.standard
        if let b = d.data(forKey: "patchFile") {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: b, bookmarkDataIsStale: &stale) { setFile(url) }
        }
        savedPatch = d.bool(forKey: "patchUnsaved") ? nil : patch
    }

    private func setFile(_ url: URL?) {
        fileURL = url
        fileName = url?.deletingPathExtension().lastPathComponent
        let d = UserDefaults.standard
        if let url {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let b = try? url.bookmarkData() { d.set(b, forKey: "patchFile") }
        } else {
            d.removeObject(forKey: "patchFile")
        }
    }

    private func markSaved() {
        savedPatch = patch
        UserDefaults.standard.set(false, forKey: "patchUnsaved")
    }

    /// file → New…: a fresh, untitled patch.
    func startUntitled(_ p: Patch) {
        load(p)
        // back to where a new patch's boxes are: zoom 1, the top-left corner (as view → Reset view)
        viewScale = 1
        viewOffset = CGSize(width: 30, height: 30)
        setFile(nil)
        markSaved()
    }

    /// file → Open…
    func open(_ url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let p = try? JSONDecoder().decode(Patch.self, from: data) else {
            audioError = "Couldn't read that patch file."
            return false
        }
        load(p.migrated())
        setFile(url)
        markSaved()
        return true
    }

    /// file → Save: writes over the patch's own file. False when it has none yet (or it can't be written):
    /// then it's Save As.
    func save() -> Bool {
        guard let url = fileURL else { return false }
        storeAllPluginStates()
        guard let data = try? PatchStore.encode(patch) else { return false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do { try data.write(to: url, options: .atomic) } catch {
            do { try data.write(to: url) } catch { return false }      // some places (iPad's Files) refuse the swap
        }
        markSaved()
        return true
    }

    /// After Save As: that file is the patch's own now.
    func savedAs(_ url: URL) {
        setFile(url)
        markSaved()
    }

    func load(_ p: Patch) {
        patch = p
        clearSelection()
        topologyChanged()
        followPins()
    }

    // MARK: Undo / redo

    var canUndo: Bool { history.canUndo || patch != history.committed }
    var canRedo: Bool { history.canRedo && patch == history.committed }

    /// Commit the current patch as an undo step once edits pause (a whole drag = one step).
    private func scheduleCheckpoint() {
        checkpointWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.checkpoint() } }
        checkpointWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Settle the edit so far into one undo step (for edits made outside the usual setters).
    func checkpointNow() { checkpoint() }

    private func checkpoint() {
        checkpointWork?.cancel()
        checkpointWork = nil
        history.commit(patch)
    }

    func undo() {
        checkpoint()                                  // an edit still settling counts as the step to undo
        guard let p = history.undo() else { return }
        restore(p)
    }

    func redo() {
        checkpoint()
        guard let p = history.redo() else { return }
        restore(p)
    }

    private func restore(_ p: Patch) {
        restoringHistory = true
        defer { restoringHistory = false }
        patch = p
        selectedNodes = selectedNodes.filter { id in p.nodes.contains { $0.id == id } }
        selectedCable = nil
        pendingCable = nil
        topologyChanged()
        history.reset(to: patch, keepHistory: true)  // linked controls may normalise it: not a new step
        followPins()
    }

    /// clock: whether its clock inlet had a cable last time we looked.
    private var clockInletPatched: [UUID: Bool] = [:]

    /// Patching into a clock's clock inlet switches it to external; taking the cable out, back to internal.
    private func followClockInputs() {
        var seen: [UUID: Bool] = [:]
        for i in patch.nodes.indices where patch.nodes[i].kind == "clock" {
            let id = patch.nodes[i].id
            let patched = patch.cables.contains { $0.toNode == id && $0.toPort == 0 }
            if !restoringHistory, let was = clockInletPatched[id], was != patched {
                patch.nodes[i].params["source"] = patched ? 0 : 1
            }
            seen[id] = patched
        }
        clockInletPatched = seen
    }

    /// A box's view setting (arrange's track scroll): saved with the patch, but not an undo step.
    func setViewParam(_ id: UUID, _ key: String, _ v: Float) {
        guard let i = patch.index(of: id), patch.nodes[i].params[key] != v else { return }
        let was = restoringHistory
        restoringHistory = true
        patch.nodes[i].params[key] = v
        restoringHistory = was
        scheduleAutosave()
    }

    /// One undo step that changes a box and the cables (arrange inserting / removing a track).
    func editNodeAndCables(_ id: UUID, _ body: (inout PatchNode, inout [PatchCable]) -> Void) {
        guard let i = patch.index(of: id) else { return }
        if !restoringHistory { checkpoint() }
        var n = patch.nodes[i], c = patch.cables
        body(&n, &c)
        patch.nodes[i] = n
        patch.cables = c
        topologyChanged()
        if !restoringHistory { checkpoint() }
    }

    private func topologyChanged() {
        followClockInputs()
        patch = ControlLink.reconciled(patch)      // linked rows show what the faders / knobs set
        host.load(patch)
        restoreBuffers()
        scheduleAutosave()
    }

    // MARK: Audio buffers (looper / sampler / stretch)

    static var samplesDirectory: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("polje nieuk/Samples", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private func sampleURL(_ id: UUID) -> URL { Self.samplesDirectory.appendingPathComponent("\(id.uuidString).caf") }

    /// Give freshly created buffer modules back the audio they had last time.
    private func restoreBuffers() {
        restoreRacks()
        for n in patch.nodes {
            guard let dsp = host.node(n.id), let b = dsp as? SampleBufferNode,
                  seenVersion[ObjectIdentifier(dsp)] == nil else { continue }
            seenVersion[ObjectIdentifier(dsp)] = b.contentVersion
            let url = sampleURL(n.id)
            guard FileManager.default.fileExists(atPath: url.path),
                  let audio = try? AudioFiles.read(url, sampleRate: host.sampleRate, maxSeconds: Double(b.bufferCapacity) / host.sampleRate) else { continue }
            b.load(audio)
            (dsp as? SamplerNode)?.analyze()
            seenVersion[ObjectIdentifier(dsp)] = b.contentVersion
        }
    }

    /// Polled 4× a second: after a recording/overdub/load finishes, re-slice and save to disk.
    /// Write every buffer's audio now (not on the next poll), e.g. before Set as default copies the files.
    private func flushBuffersToDisk() {
        for n in patch.nodes {
            guard let dsp = host.node(n.id), let b = dsp as? SampleBufferNode, !b.waveRecording else { continue }
            let audio = b.snapshot(), url = sampleURL(n.id)
            if audio.isEmpty { try? FileManager.default.removeItem(at: url) }
            else { try? AudioFiles.write(audio, sampleRate: host.sampleRate, to: url) }
            seenVersion[ObjectIdentifier(dsp)] = b.contentVersion
        }
    }

    private func watchBuffers() {
        let sr = host.sampleRate
        for n in patch.nodes {
            guard let dsp = host.node(n.id), let b = dsp as? SampleBufferNode, !b.waveRecording else { continue }
            let key = ObjectIdentifier(dsp)
            guard seenVersion[key] != b.contentVersion else { continue }
            seenVersion[key] = b.contentVersion
            (dsp as? SamplerNode)?.analyze()
            let audio = b.snapshot(), url = sampleURL(n.id)
            DispatchQueue.global(qos: .utility).async {
                if audio.isEmpty { try? FileManager.default.removeItem(at: url) }
                else { try? AudioFiles.write(audio, sampleRate: sr, to: url) }
            }
        }
    }

    func loadAudio(from url: URL) {
        guard let id = importDestination else { return }
        audioImportTarget = nil
        loadAudio(url, into: id)
    }

    /// Loads an audio file into a looper / sampler / stretch (file picker, browser drag, or Finder drop).
    @discardableResult
    // MARK: rack pads

    /// Where a rack's pad sample (and its name) is kept.
    private func padURL(_ id: UUID, _ k: Int) -> URL { Self.samplesDirectory.appendingPathComponent("\(id.uuidString)-pad\(k).caf") }
    private func padNameURL(_ id: UUID, _ k: Int) -> URL { Self.samplesDirectory.appendingPathComponent("\(id.uuidString)-pad\(k).txt") }
    private var restoredRacks: Set<ObjectIdentifier> = []

    /// Load audio files into rack pads, from pad `k` on (several files fill the next pads). Reading, resampling
    /// and saving the copy happen in the background; the drop returns at once (it used to freeze the app until the
    /// file was decoded).
    @discardableResult
    func loadPads(_ id: UUID, from k: Int, _ urls: [URL]) -> Bool {
        guard host.node(id) is RackNode, !urls.isEmpty, k >= 0, k < RackLayout.pads else { return false }
        let jobs = Array(urls.prefix(RackLayout.pads - k).enumerated().map { (k + $0.offset, $0.element) })
        let sr = host.sampleRate
        let padFiles = jobs.map { (padURL(id, $0.0), padNameURL(id, $0.0)) }
        loadingPads[id, default: []].formUnion(jobs.map(\.0))
        DispatchQueue.global(qos: .userInitiated).async {
            for (n, (pad, url)) in jobs.enumerated() {
                let scoped = url.startAccessingSecurityScopedResource()
                let result = Result { try AudioFiles.read(url, sampleRate: sr, maxSeconds: 20) }
                if scoped { url.stopAccessingSecurityScopedResource() }
                let name = url.deletingPathExtension().lastPathComponent
                if case .success(let audio) = result, !audio.isEmpty {
                    try? AudioFiles.write(audio, sampleRate: sr, to: padFiles[n].0)
                    try? name.write(to: padFiles[n].1, atomically: true, encoding: .utf8)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.loadingPads[id]?.remove(pad)
                    switch result {
                    case .success(let audio) where !audio.isEmpty:
                        (self.host.node(id) as? RackNode)?.load(pad: pad, audio, name: name)
                        self.audioError = nil
                        if n == 0, let spec = ModuleRegistry.spec("rack"), let i = spec.paramIndex("sel") { self.setParam(id, i, Float(pad)) }
                    case .success:
                        self.audioError = "\(url.lastPathComponent) has no audio."
                    case .failure(let e):
                        self.audioError = "Couldn't read \(url.lastPathComponent): \(e.localizedDescription)"
                    }
                    self.objectWillChange.send()
                }
            }
        }
        return true
    }
    @discardableResult
    func loadPad(_ id: UUID, _ k: Int, from url: URL) -> Bool { loadPads(id, from: k, [url]) }
    /// rack pads whose sample is being read (the pad shows "loading…").
    @Published var loadingPads: [UUID: Set<Int>] = [:]

    /// Back to the built-in sound on pad `k`.
    func resetPad(_ id: UUID, _ k: Int) {
        guard let rack = host.node(id) as? RackNode else { return }
        rack.resetPad(k)
        try? FileManager.default.removeItem(at: padURL(id, k))
        try? FileManager.default.removeItem(at: padNameURL(id, k))
        objectWillChange.send()
    }

    /// Load each rack's saved pad samples once (when its engine node is created).
    private func restoreRacks() {
        for n in patch.nodes where n.kind == "rack" {
            guard let rack = host.node(n.id) as? RackNode, !restoredRacks.contains(ObjectIdentifier(rack)) else { continue }
            restoredRacks.insert(ObjectIdentifier(rack))
            for k in 0..<RackLayout.pads {
                let url = padURL(n.id, k)
                guard FileManager.default.fileExists(atPath: url.path),
                      let audio = try? AudioFiles.read(url, sampleRate: host.sampleRate, maxSeconds: 20) else { continue }
                let name = (try? String(contentsOf: padNameURL(n.id, k), encoding: .utf8)) ?? "sample"
                rack.load(pad: k, audio, name: name)
            }
        }
    }

    /// A copied rack gets the same pad samples.
    private func copyRackPads(from a: UUID, to b: UUID) {
        guard host.node(a) is RackNode, let rb = host.node(b) as? RackNode else { return }
        for k in 0..<RackLayout.pads {
            let src = padURL(a, k)
            guard FileManager.default.fileExists(atPath: src.path) else { continue }
            try? FileManager.default.copyItem(at: src, to: padURL(b, k))
            try? FileManager.default.copyItem(at: padNameURL(a, k), to: padNameURL(b, k))
            if let audio = try? AudioFiles.read(src, sampleRate: host.sampleRate, maxSeconds: 20) {
                rb.load(pad: k, audio, name: (try? String(contentsOf: padNameURL(a, k), encoding: .utf8)) ?? "sample")
            }
        }
    }

    func loadAudio(_ url: URL, into id: UUID) -> Bool {
        guard let b = host.node(id) as? SampleBufferNode else { return false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let audio = try AudioFiles.read(url, sampleRate: host.sampleRate,
                                            maxSeconds: Double(b.bufferCapacity) / host.sampleRate)
            guard !audio.isEmpty else { audioError = "That file has no audio."; return false }
            b.load(audio)
            audioError = nil
            return true
        } catch {
            audioError = "Couldn't read \(url.lastPathComponent): \(error.localizedDescription)"
            return false
        }
    }

    /// Click a file in the browser: load it into the selected looper / sampler / stretch.
    func loadIntoSelection(_ url: URL) {
        if let rackID = selectedNodes.first(where: { host.node($0) is RackNode }),
           let n = patch.nodes.first(where: { $0.id == rackID }) {
            loadPad(rackID, Int((n.params["sel"] ?? 0).rounded()), from: url)
            return
        }
        guard let id = selectedNodes.first(where: { host.node($0) is SampleBufferNode }) else {
            audioError = "Select a looper, sampler, stretch or samplerack first — or drag the file onto one (or onto a samplerack pad)."
            return
        }
        loadAudio(url, into: id)
    }

    // MARK: Cable re-patching

    /// Grab the most recent cable plugged into an inlet: it comes off and follows the pointer from its source.
    func pickUpCable(into node: UUID, port: Int, at point: CGPoint) -> Bool {
        guard let c = patch.cables.last(where: { $0.toNode == node && $0.toPort == port }) else { return false }
        patch.cables.removeAll { $0.id == c.id }
        topologyChanged()
        pendingCable = PendingCable(node: c.fromNode, port: c.fromPort, fromOutput: true, point: point)
        return true
    }

    func copyBuffer(from src: UUID, to dst: UUID) {
        guard let a = host.node(src) as? SampleBufferNode, let b = host.node(dst) as? SampleBufferNode else { return }
        let audio = a.snapshot()
        guard !audio.isEmpty else { audioError = "That module has no audio yet."; return }
        b.load(audio.prefix(b.bufferCapacity))
    }

    /// iPad: the canvas takes files dragged out of the browser — (files, window point or nil, drop now?) → over a box
    /// that takes them. Set by the canvas view.
    var fileDropTarget: ((_ urls: [URL], _ window: CGPoint?, _ commit: Bool) -> Bool)?

    /// knob / slider: a control's own name (kept in the patch), nil when it has none
    func controlName(_ n: PatchNode, _ k: Int) -> String? {
        guard let t = Self.text(n.data["n\(k + 1)"]), !t.isEmpty else { return nil }
        return t
    }
    struct ControlRename: Identifiable { let id: UUID; let index: Int; var name: String }
    /// The control whose name is being typed (double-click its name line); RootView shows the field.
    @Published var renamingControl: ControlRename?
    func setControlName(_ id: UUID, _ k: Int, _ name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        setData(id, "n\(k + 1)", t.isEmpty ? [] : Self.codes(t))
        scheduleAutosave()
    }

    /// mix / smix: channel k's level and pan rows carry the name of what plays into it — the instrument at the
    /// start of the chain (followed back through effects): "wave", "wave pan"; the number when nothing's patched.
    func rowSpec(_ n: PatchNode, _ spec: ModuleSpec, _ i: Int) -> ParamSpec {
        var ps = spec.params[i]
        // five braids / plaits editing all voices: a row is that setting of every voice, so no voice number
        if FiveBraidsLayout.kinds.contains(n.kind), (n.params["all"] ?? 0) > 0.5, let (v, _) = FiveBraidsLayout.voiceSetting(i) {
            let prefix = "\(v + 1) "
            if ps.name.hasPrefix(prefix) { ps.name.removeFirst(prefix.count) }
            return ps
        }
        guard n.kind == "mix" || n.kind == "smix", i >= 1, i < MixerLayout.masterIndex else { return ps }
        let k = (i - 1) / 2
        let ports = n.kind == "smix" ? [2 * k, 2 * k + 1] : [k]
        guard let src = sourceName(into: n.id, ports: ports) else { return ps }
        ps.name = i % 2 == 1 ? src : src + " pan"           // the level row is just the name
        return ps
    }
    /// The name of the instrument (or whatever starts the chain) feeding these inlets.
    func sourceName(into id: UUID, ports: [Int]) -> String? {
        var seen: Set<UUID> = [id]
        var at = patch.cables.filter { $0.toNode == id && ports.contains($0.toPort) }.min { $0.toPort < $1.toPort }?.fromNode
        while let cur = at, !seen.contains(cur), let node = patch.nodes.first(where: { $0.id == cur }) {
            seen.insert(cur)
            let cat = ModuleRegistry.spec(node.kind)?.category ?? ""
            // effects and dynamics pass the sound on: look at what feeds their first audio inlet
            let passes = ["Effects", "Dynamics", "Loop & Grain", "Utility"].contains(cat) && !["mix", "smix", "arrange"].contains(node.kind)
            let next = patch.cables.filter { $0.toNode == cur && $0.toPort < kParamPortBase }.min { $0.toPort < $1.toPort }?.fromNode
            if !passes || next == nil { return label(for: node) }
            at = next
        }
        return nil
    }

    /// "looper 2" style names, for menus.
    func label(for n: PatchNode) -> String {
        let name = ModuleRegistry.spec(n.kind)?.name ?? n.kind
        let same = patch.nodes.filter { $0.kind == n.kind }
        guard same.count > 1, let i = same.firstIndex(where: { $0.id == n.id }) else { return name }
        return "\(name) \(i + 1)"
    }

    /// Tap on a sampler waveform: play the slice under the finger.
    func audition(_ id: UUID, at x: Double) {
        guard let s = host.node(id) as? SamplerNode else { return }
        s.auditionSlice = s.slice(at: x)
    }

    private func scheduleAnalysis(_ id: UUID) {
        analyzeWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { (self?.host.node(id) as? SamplerNode)?.analyze() }
        }
        analyzeWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
    }

    func scheduleAutosave() {
        // the snapshot (plugin states and all) is taken when it saves, a second after the last change —
        // not on every step of a drag
        autosaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let snapshot = self.withPluginStates(self.patch)
                UserDefaults.standard.set(self.hasUnsavedChanges, forKey: "patchUnsaved")
                DispatchQueue.global(qos: .utility).async { PatchStore.saveAutosave(snapshot) }
            }
        }
        autosaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}

/// Pan and zoom of the canvas (see AppModel.viewport).
@MainActor
/// Where the boxes' layer was last laid out (NodesHost): its zoom, which that layer redraws at, and its
/// pan offset, which places it. Between those moments pan / zoom only move it as a picture.
final class HostedZoom: ObservableObject {
    @Published var scale: CGFloat = 1
    @Published var offset: CGSize = .zero
    /// how far the layer reaches past the window on each side
    @Published var margin: CGFloat = 600
}

/// Boxes being dragged and how far (canvas points): only the dragged boxes and their cables follow it.
final class DragState: ObservableObject {
    @Published var ids: Set<UUID> = []
    @Published var delta: CGSize = .zero
    /// The boxes' container moves the dragged boxes right here, in the same step as the pointer event
    /// (going through a queued notification put them a frame or more behind the pointer).
    var moved: (() -> Void)?
    func offset(_ id: UUID) -> CGSize { ids.contains(id) ? delta : .zero }
}

final class Viewport: ObservableObject {
    @Published var offset: CGSize
    @Published var scale: CGFloat
    init(offset: CGSize, scale: CGFloat) { self.offset = offset; self.scale = scale }
}
