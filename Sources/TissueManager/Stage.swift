import AppKit

/// Draws all motion. While anything moves, one overlay shows pictures of the windows over the wallpaper and the
/// GPU slides those; the real windows are put in place underneath, out of sight. So nothing waits on other apps,
/// a window and its border move as one, and sideways scrolling, workspace switches and the overview are the same
/// scene seen from a different spot.
final class Stage: NSObject {
    let screen: NSScreen
    /// What the Dock and the menu bar take from each side.
    private var dock: NSEdgeInsets
    /// Where tiled windows go.
    var area: CGRect { Stage.area(screen.frame.size, dock) }

    private static func area(_ size: CGSize, _ dock: NSEdgeInsets) -> CGRect {
        // The room at the top was chosen with one menu bar; another display, or showing a hidden one, can need more.
        let top = dock.top > Config.topGap ? dock.top + Config.gap : Config.topGap
        return CGRect(x: dock.left + Config.gap, y: top, width: size.width - dock.left - dock.right - 2 * Config.gap,
                      height: size.height - dock.bottom - top - Config.gap)
    }

    private static func dock(on screen: NSScreen) -> NSEdgeInsets {
        let all = screen.frame, free = screen.visibleFrame
        return NSEdgeInsets(top: all.maxY - free.maxY, left: free.minX - all.minX, bottom: free.minY - all.minY, right: all.maxX - free.maxX)
    }

    /// Makes room for the Dock as it is now. False if nothing changed.
    func fitAround(_ screen: NSScreen) -> Bool {
        let new = Stage.dock(on: screen)
        defer { dock = new }
        return !NSEdgeInsetsEqual(new, dock)
    }

    /// Set by the manager. Leaving means the pictures are at rest and about to fade.
    var onLeaving: () -> Void = {}
    var onHidden: () -> Void = {}
    var onPick: (WindowID?, Int) -> Void = { _, _ in }
    var onDrop: (WindowID, World.Drop) -> Void = { _, _ in }
    var onKey: (NSEvent) -> Void = { _ in }
    /// Real windows are still being placed, so the pictures have to stay.
    var holds = false

    private(set) var isUp = false
    private(set) var isLeaving = false
    private(set) var overviewOpen = false
    private var world = World()
    private var overview: Overview

    // What the camera is doing: which workspace, how far along each strip, how zoomed out.
    private var row = Spring(0)
    private var views = (0..<Config.workspaceCount).map { _ in Spring(0) }
    private var zoom = Spring(0)
    /// How far each strip is scrolled in the overview, in points on screen.
    private var pans = (0..<Config.workspaceCount).map { _ in Spring(0) }
    private var panned = 0
    /// Progress of the latest rearrangement of windows.
    private var morph = Spring(1)
    private var oldSlots: [Overview.Slot]
    private var tracking = false

    private let panel: StagePanel
    private let scene = StageView()
    private let trays: GlassTrays
    private let wallpaper = CALayer()
    /// The same wallpaper, blurred once and faded in with the overview; a live blur would cost the GPU every frame.
    private let haze = CALayer()
    private let marker = CALayer()
    private var rows: [Row] = []
    private var cards: [WindowID: Card] = [:]
    private var hovered: WindowID?
    private var drag: Drag?
    private var link: CADisplayLink?
    /// All motion runs on this. It stands still while something keeps us from drawing, so what follows a hitch is the
    /// next step of the movement and not a jump to wherever it would have been.
    private var clock: Double { CACurrentMediaTime() - lost }
    private var lost = 0.0
    private var drawn: Double?
    private var heldSince: CFTimeInterval?
    /// Counts fade-outs; bumping it calls off the one in progress.
    private var fades = 0
    private let camera = DispatchQueue(label: "stage.capture", qos: .userInteractive, attributes: .concurrent)
    private var idle: DispatchWorkItem?
    private var wallpaperTakenAt = -Double.infinity

    private struct Row {
        /// `frame` closes in from the whole screen to the tray, so a long strip is cut off at the tray's edge.
        let frame = CALayer(), layer = CALayer(), strip = CALayer(), floats = CALayer()
        let fade = EdgeFade()
    }

    private struct Drag {
        let card: Card
        let grab: CGPoint
        let start: CGPoint
        var lifted = false
        var pointer = CGPoint.zero
        var drop: World.Drop?
    }

    init(screen: NSScreen) {
        self.screen = screen
        let size = screen.frame.size
        dock = Stage.dock(on: screen)
        overview = Overview(world, area: Stage.area(size, dock))
        oldSlots = overview.slots
        trays = GlassTrays(size: size)
        panel = StagePanel(screen: screen)
        super.init()

        let root = NSView(frame: CGRect(origin: .zero, size: size))
        let back = NSView(frame: root.bounds)
        back.layer = wallpaper
        back.wantsLayer = true
        haze.frame = root.bounds
        haze.opacity = 0
        wallpaper.addSublayer(haze)
        scene.frame = root.bounds
        scene.stage = self
        for view in [back, trays, scene, trays.rail] { root.addSubview(view) }
        panel.contentView = root

        for _ in 0..<Config.workspaceCount {
            let r = Row()
            for l in [r.frame, r.layer, r.strip, r.floats] { l.anchorPoint = .zero }
            r.frame.addSublayer(r.layer)
            r.layer.addSublayer(r.strip)
            r.layer.addSublayer(r.floats)
            scene.canvas.addSublayer(r.frame)
            rows.append(r)
        }
        marker.cornerRadius = 2
        marker.isHidden = true
        scene.canvas.addSublayer(marker)
        trays.onPick = { [weak self] w in self?.onPick(nil, w) }
    }

    // MARK: Coming and going

    /// Takes fresh pictures of `ids` and of the wallpaper, then calls back on the main thread with all of them.
    func photograph(_ ids: Set<WindowID>, then done: @escaping ([WindowID: Snapshot]) -> Void) {
        idle?.cancel()
        let group = DispatchGroup(), lock = NSLock()
        var images: [WindowID: Snapshot] = [:]
        for id in ids {
            camera.async(group: group) {
                guard let image = self.picture(of: id, full: true) else { return }
                lock.withLock { images[id] = image }
            }
        }
        if CACurrentMediaTime() - wallpaperTakenAt > 30 {
            wallpaperTakenAt = CACurrentMediaTime()
            let blur = Config.now.overviewBlur
            // With an older picture to show meanwhile, nothing waits for the new one.
            camera.async(group: wallpaper.contents == nil ? group : nil) {
                let image = Stage.photographWallpaper(size: self.screen.frame.size, scale: self.screen.backingScaleFactor)
                DispatchQueue.main.async { withoutAnimation { self.wallpaper.contents = image } }
                // Only the overview shows the blurred one, so nothing waits for it.
                self.camera.async {
                    let blurred = image.flatMap { Stage.blur($0, strength: blur) }
                    DispatchQueue.main.async { withoutAnimation { self.haze.contents = blurred } }
                }
            }
        }
        group.notify(queue: .main) { done(images) }
    }

    /// The wallpaper with the desktop icons on top, flattened.
    private static func photographWallpaper(size: CGSize, scale: CGFloat) -> CGImage? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let desktop = CGWindowLevelForKey(.desktopIconWindow), main = CGRect(origin: .zero, size: size)
        // By process, because its name is translated.
        let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier
        let layers = list.reversed().filter {
            // Every display has a wallpaper of its own.
            guard let level = $0[kCGWindowLayer as String] as? Int32, level <= desktop,
                  let bounds = $0[kCGWindowBounds as String] as? NSDictionary, CGRect(dictionaryRepresentation: bounds) == main else { return false }
            return $0[kCGWindowName as String] as? String == "Wallpaper" || $0[kCGWindowOwnerPID as String] as? pid_t == finder
        }
        let images = layers.compactMap { ($0[kCGWindowNumber as String] as? WindowID).flatMap { SkyLight.capture($0) } }
        guard images.count > 1 else { return images.first }
        let pixels = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        guard let context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: images[0].colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return images[0] }
        images.forEach { context.draw($0, in: pixels) }
        return context.makeImage()
    }

    /// A heavy blur has no fine detail left, so an eighth of the size looks the same at 1/64 of the memory.
    private static func blur(_ image: CGImage, strength: Double) -> CGImage? {
        // Shrunk before Core Image sees it: it keeps a full-size copy of whatever it is given, long after we're done.
        guard strength > 0, let little = image.halved()?.halved()?.halved() else { return nil }
        let small = CIImage(cgImage: little)
        let soft = small.clampedToExtent().applyingGaussianBlur(sigma: 14 * strength)
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(soft, from: small.extent.integral)
    }

    /// Puts the pictures up exactly where the windows are now.
    func show(_ world: World, floats: [WindowID: CGRect], sizes: [WindowID: CGSize], images: [WindowID: Snapshot]) {
        isUp = true
        self.world = world
        row.jump(to: Double(world.active))
        for w in views.indices { views[w].jump(to: world.workspaces[w].viewX) }
        zoom.jump(to: 0)
        morph.jump(to: 1)
        overview = Overview(world, area: area)
        oldSlots = overview.slots
        for w in pans.indices { pans[w].jump(to: overview.pan(showing: world.workspaces[w].focused, in: w, from: 0, centred: true)) }
        withoutAnimation {
            sync(floats: floats, sizes: sizes)
            for (id, image) in images { cards[id]?.show(image, full: true) }
            render(at: clock)
        }
        panel.orderFrontRegardless()
        run()
    }

    /// Fills in pictures that weren't needed when the stage went up, each as soon as it is ready.
    func addPictures(of ids: Set<WindowID>, full: Bool) {
        for id in ids {
            camera.async { [weak self] in
                guard let self, let image = self.picture(of: id, full: full) else { return }
                DispatchQueue.main.async { withoutAnimation { self.cards[id]?.show(image, full: full) } }
            }
        }
    }

    /// Runs on the capture queue.
    private func picture(of id: WindowID, full: Bool) -> Snapshot? {
        guard let image = SkyLight.capture(id, fullResolution: full) else { return nil }
        let scale = screen.backingScaleFactor
        return Snapshot(image, scale: full ? scale : scale / 2)
    }

    func hasPicture(of id: WindowID, full: Bool) -> Bool {
        guard let card = cards[id] else { return false }
        return full ? card.picture == .full : card.picture != .none
    }

    /// Has the wallpaper photographed and blurred afresh next time.
    func refreshWallpaper() { wallpaperTakenAt = -Double.infinity }

    /// Takes the stage down for good, when the display it was made for changes.
    func discard() {
        link?.invalidate()
        panel.orderOut(nil)
    }

    private func hide() {
        fades += 1
        let mine = fades
        link?.invalidate()
        link = nil
        isLeaving = true
        onLeaving()
        // The picture and the window beneath match, so this only softens the difference in their shadows.
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.07
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.fades == mine else { return }
            self.panel.orderOut(nil)
            self.isUp = false
            self.isLeaving = false
            withoutAnimation {
                self.cards.values.forEach { $0.layer.removeFromSuperlayer() }
                self.cards = [:]
            }
            self.onHidden()
            self.letGoWhenIdle()
        })
    }

    /// The wallpaper is the biggest thing kept between swipes. After a quiet minute it goes, and the next swipe takes
    /// a new one.
    func letGoWhenIdle() {
        idle?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isUp else { return }
            withoutAnimation {
                self.wallpaper.contents = nil
                self.haze.contents = nil
            }
            self.refreshWallpaper()
        }
        idle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work)
    }

    // MARK: Following the layout

    /// The finger's speed as it let go, handed to whichever spring takes over from it.
    enum Fling { case row(Double), view(Double), zoom(Double) }

    /// Heads for a new layout from wherever things are now.
    func follow(_ next: World, floats: [WindowID: CGRect], sizes: [WindowID: CGSize], overviewOpen open: Bool, fling: Fling? = nil) {
        let now = clock
        var speed: (row: Double?, view: Double?, zoom: Double?)
        switch fling {
        case let .row(v): speed.row = v
        case let .view(v): speed.view = v
        case let .zoom(v): speed.zoom = v
        case nil: break
        }
        tracking = false
        withoutAnimation {
            let p = morph.value(at: now)
            oldSlots = slots(at: p)
            let before = world
            world = next
            overview = Overview(next, area: area)
            for card in cards.values { card.from = card.spot }
            sync(floats: floats, sizes: sizes)
            keepDragValid()
            let rearranged = cards.values.contains { $0.from != $0.to } || oldSlots != overview.slots
            if rearranged { morph.jump(to: 0); morph.go(to: 1, at: now) } else { morph.jump(to: 1) }

            let zoomed = zoom.value(at: now) > 0.98
            // Workspaces repeat every five, so going past the last workspace keeps moving the same way.
            let n = Double(Config.workspaceCount), here = row.value(at: now)
            let target = Double(next.active) + (Config.wrapsWorkspaces ? ((here - Double(next.active)) / n).rounded(.toNearestOrEven) * n : 0)
            // Fully zoomed out, the camera's resting place is out of sight and can just be set.
            if zoomed { row.jump(to: Double(next.active)) } else { row.go(to: target, at: now, fling: speed.row) }
            for w in views.indices {
                let x = next.workspaces[w].viewX
                // The one sliding out keeps scrolling as it goes.
                if zoomed || (w != next.active && w != before.active) { views[w].jump(to: x) } else { views[w].go(to: x, at: now, fling: speed.view) }
            }
            for w in pans.indices {
                let focused = next.workspaces[w].focused
                let moved = focused != before.workspaces[w].focused
                pans[w].go(to: overview.pan(showing: moved ? focused : nil, in: w, from: pans[w].target), at: now)
            }
            zoom.go(to: open ? 1 : 0, at: now, fling: speed.zoom)
            overviewOpen = open
            if !open { dropDrag() }
        }
        panel.accepts(input: open)
        run()
    }

    /// Finger-driven positions, applied on the next frame.
    func track(viewX: CGFloat) {
        // One swipe goes one column, so it stops there instead of being pulled back afterwards.
        let reach = world.swipeReach(area: area)
        views[world.active].jump(to: min(max(viewX, reach.lowerBound), reach.upperBound))
        track()
    }
    func track(row value: Double) {
        row.jump(to: Config.wrapsWorkspaces ? value : min(max(value, 0), Double(Config.workspaceCount - 1)))
        track()
    }
    func track(zoom value: Double) { zoom.jump(to: min(max(value, 0), 1)); track() }

    // MARK: Scrolling the overview

    /// Scrolls the strip under the pointer.
    func scroll(by points: CGFloat, at p: CGPoint) {
        guard overviewOpen, let w = overview.workspace(at: p) else { return }
        pans[w].jump(to: min(max(pans[w].value(at: clock) + points, 0), overview.maxPan(w)))
        run()
    }

    /// Takes hold of the strip under the pointer for a finger swipe, and says how far along it is.
    func beginPan() -> CGFloat {
        let mouse = NSEvent.mouseLocation
        panned = overview.workspace(at: CGPoint(x: mouse.x - screen.frame.minX, y: screen.frame.maxY - mouse.y)) ?? world.active
        return pans[panned].value(at: clock)
    }

    func track(pan: CGFloat) {
        pans[panned].jump(to: min(max(pan, 0), overview.maxPan(panned)))
        run()
    }

    func endPan(at pan: CGFloat, fling: Double) {
        pans[panned].go(to: min(max(pan, 0), overview.maxPan(panned)), at: clock, fling: fling)
        run()
    }

    /// Holding a window near the end of a tray scrolls that way.
    private func scrollWhileDragging(over seconds: Double) {
        guard let d = drag, d.lifted, let w = overview.workspace(at: d.pointer) else { return }
        // -1...1 across the zones at either end, 0 between them.
        let tray = overview.slots[w].tray, zone: CGFloat = 90, top: CGFloat = 1400, x = d.pointer.x
        let push = max(0, (x - tray.maxX) / zone + 1) + min(0, (x - tray.minX) / zone - 1)
        guard push != 0 else { return }
        pans[w].jump(to: min(max(pans[w].target + Double(min(max(push, -1), 1) * top) * seconds, 0), Double(overview.maxPan(w))))
        aim()
    }

    private func track() {
        tracking = true
        run()
    }

    /// How far the camera is from the workspace it is heading for, in workspaces.
    var rowOffset: Double {
        let off = row.value(at: clock) - Double(world.active), n = Double(Config.workspaceCount)
        return Config.wrapsWorkspaces ? off - (off / n).rounded() * n : off
    }
    var viewX: CGFloat { views[world.active].value(at: clock) }
    var zoomLevel: Double { zoom.value(at: clock) }

    /// Makes the cards match the world: one per window, in the right row, heading for the right frame.
    private func sync(floats: [WindowID: CGRect], sizes: [WindowID: CGSize]) {
        var alive: Set<WindowID> = []
        for w in world.workspaces.indices {
            let strip = world.stripFrames(w, area: area)
            // Focusing a tile brings the real one in front of any floating window it overlaps.
            let front = world.workspaces[w].focused.flatMap { strip[$0] }?.offsetBy(dx: area.minX - world.workspaces[w].viewX, dy: area.minY)
            let covered = front.map { f in world.workspaces[w].floating.contains { floats[$0]?.intersects(f) == true } } ?? false
            rows[w].floats.zPosition = covered ? -1 : 0
            for id in world.workspaces[w].windows {
                let floating = strip[id] == nil
                guard var frame = strip[id] ?? floats[id] else { continue }
                if !floating, let size = sizes[id] { frame.size = size }
                alive.insert(id)
                let spot = Card.Spot(rest: frame, overview: overview.frames[id] ?? frame)
                let card = cards[id] ?? Card(id: id, spot: spot)
                cards[id] = card
                card.to = spot
                let parent = floating ? rows[w].floats : rows[w].strip
                if card.layer.superlayer !== parent, drag?.card !== card { parent.addSublayer(card.layer) }
            }
        }
        for (id, card) in cards where !alive.contains(id) {
            card.layer.removeFromSuperlayer()
            cards[id] = nil
        }
    }

    // MARK: Drawing

    private func run() {
        guard link == nil, isUp else { return }
        fades += 1
        isLeaving = false
        heldSince = nil
        drawn = nil
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0
            panel.animator().alphaValue = 1
        }
        let l = scene.displayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        // Draw for the moment the frame will be seen, not the moment it is prepared.
        let frame = l.targetTimestamp - l.timestamp, gap = drawn.map { l.targetTimestamp - $0 } ?? 0
        if gap > frame * 2.5 { lost += gap - frame }
        drawn = l.targetTimestamp
        let now = l.targetTimestamp - lost
        withoutAnimation {
            scrollWhileDragging(over: min(l.targetTimestamp - l.timestamp, 1.0 / 60))
            render(at: now)
        }
        guard !tracking, drag?.lifted != true, settled(at: now) else { heldSince = nil; return }
        if overviewOpen {
            l.invalidate()
            link = nil
        } else {
            // An app that never answers can't keep the stage up for longer than this.
            let since = heldSince ?? now
            heldSince = since
            if !holds || now - since > 0.6 { hide() }
        }
    }

    private func settled(at t: Double) -> Bool {
        row.settled(at: t, within: 0.0003) && zoom.settled(at: t, within: 0.0005) && morph.settled(at: t, within: 0.001)
            && views[world.active].settled(at: t, within: 0.25) && pans.allSatisfy { $0.settled(at: t, within: 0.25) }
    }

    private func slots(at p: Double) -> [Overview.Slot] {
        zip(oldSlots, overview.slots).map { a, b in
            Overview.Slot(tray: a.tray.mixed(with: b.tray, p),
                          origin: CGPoint(x: mix(a.origin.x, b.origin.x, p), y: mix(a.origin.y, b.origin.y, p)),
                          scale: mix(a.scale, b.scale, p))
        }
    }

    private func render(at t: Double) {
        let near = zoom.value(at: t), z = near < 0.0005 ? 0 : near, p = morph.value(at: t)
        let pitch = screen.frame.height + Config.gap, n = Double(Config.workspaceCount)
        // Past the last workspace the camera is a whole round away from the row it shows.
        let round = row.value(at: t), at = round - ((round - Double(world.active)) / n).rounded() * n
        let slots = slots(at: p)
        for (w, r) in rows.enumerated() {
            var d = Double(w) - at
            if z == 0 { d -= (d / n).rounded() * n }
            let visible = z > 0 || abs(d) < 1
            r.frame.isHidden = !visible
            guard visible else { continue }
            let slot = slots[w], scale = mix(1, slot.scale, z), viewX = views[w].value(at: t)
            // The layer's origin is the strip's top-left corner.
            let outline = CGRect(x: 0, y: d * pitch, width: screen.frame.width, height: screen.frame.height).mixed(with: slot.tray, z)
            r.frame.masksToBounds = z > 0
            r.frame.cornerRadius = GlassTrays.corner * z
            r.frame.bounds.size = outline.size
            r.frame.position = outline.origin
            let scrolled = pans[w].value(at: t), limit = overview.maxPan(w)
            // Only a strip with more to show fades, and only at the ends that have more.
            if z > 0, limit > 0 {
                r.fade.fit(outline.size, left: min(scrolled / EdgeFade.width, 1) * z, right: min((limit - scrolled) / EdgeFade.width, 1) * z)
                r.frame.mask = r.fade
            } else if r.frame.mask != nil {
                r.frame.mask = nil
            }
            r.layer.position = CGPoint(x: mix(area.minX, slot.origin.x, z) - outline.minX, y: mix(area.minY + d * pitch, slot.origin.y, z) - outline.minY)
            r.layer.transform = CATransform3DMakeScale(scale, scale, 1)
            let pan = pans[w].value(at: t) / slot.scale * z
            r.strip.position.x = -viewX * (1 - z) - pan
            r.floats.position = CGPoint(x: -area.minX + viewX * z - pan, y: -area.minY)
            for id in world.workspaces[w].windows { draw(cards[id], in: w, progress: p, zoom: z, scale: scale) }
        }
        haze.opacity = Float(z)
        trays.place(slots, zoom: z, active: world.active)
        if let drag, drag.lifted { drag.card.outline(Config.hoverColor, opacity: 1, scale: dragScale(drag)) }
    }

    private func draw(_ card: Card?, in w: Int, progress: Double, zoom: Double, scale: CGFloat) {
        guard let card, !(drag?.lifted == true && drag?.card === card) else { return }
        card.place(progress: progress, zoom: zoom)
        let focused = world.workspaces[w].focused == card.id && (zoom == 0 || w == world.active)
        if hovered == card.id, overviewOpen {
            card.outline(Config.hoverColor, opacity: 1, scale: scale)
        } else if focused {
            card.outline(nil, opacity: Config.now.showsBorder ? 1 : zoom, scale: scale)
        } else {
            card.outline(Config.idleBorderColor, opacity: zoom, scale: scale)
        }
    }

    // MARK: Mouse in the overview

    private func workspace(of card: Card) -> Int { world.workspace(of: card.id) ?? world.active }
    private func dragScale(_ d: Drag) -> CGFloat { overview.slots[workspace(of: d.card)].scale }

    /// A point on screen in a workspace's strip.
    private func inStrip(_ p: CGPoint, of w: Int) -> CGPoint {
        let slot = overview.slots[w]
        return CGPoint(x: (p.x - slot.origin.x + pans[w].target) / slot.scale, y: (p.y - slot.origin.y) / slot.scale)
    }

    private func card(at p: CGPoint) -> Card? {
        for w in world.workspaces.indices where overview.slots[w].tray.contains(p) {
            let local = inStrip(p, of: w)
            let floatShift = CGPoint(x: area.minX - world.workspaces[w].viewX, y: area.minY)
            // Floating windows are drawn on top, the newest last.
            for id in world.workspaces[w].floating.reversed() {
                if let c = cards[id], c.to.overview.contains(CGPoint(x: local.x + floatShift.x, y: local.y + floatShift.y)) { return c }
            }
            return world.workspaces[w].columns.flatMap(\.windows).lazy.compactMap { self.cards[$0] }.first { $0.to.overview.contains(local) }
        }
        return nil
    }

    func mouseMoved(to p: CGPoint) {
        guard overviewOpen, drag == nil else { return }
        let id = card(at: p)?.id
        guard id != hovered else { return }
        hovered = id
        withoutAnimation { render(at: clock) }
    }

    func mouseDown(at p: CGPoint) {
        guard overviewOpen, let card = card(at: p) else { return }
        let origin = scene.canvas.convert(card.layer.position, from: card.layer.superlayer)
        drag = Drag(card: card, grab: CGPoint(x: p.x - origin.x, y: p.y - origin.y), start: p)
    }

    func mouseDragged(to p: CGPoint) {
        guard var d = drag else { return }
        withoutAnimation {
            if !d.lifted {
                guard hypot(p.x - d.start.x, p.y - d.start.y) > 4 else { return }
                d.lifted = true
                hovered = nil
                let scale = dragScale(d)
                scene.canvas.addSublayer(d.card.layer)
                d.card.layer.transform = CATransform3DMakeScale(scale, scale, 1)
                d.card.layer.opacity = 0.92
            }
            d.card.layer.position = CGPoint(x: p.x - d.grab.x, y: p.y - d.grab.y)
            d.pointer = p
            drag = d
            aim()
            render(at: clock)
        }
        run()
    }

    /// The layout changed under a drag: its window may be gone, or its landing spot somewhere else.
    private func keepDragValid() {
        guard let d = drag else { return }
        if cards[d.card.id] !== d.card {
            marker.isHidden = true
            drag = nil
        } else if d.lifted {
            aim()
        }
    }

    /// Works out where the dragged window would land, and marks it.
    private func aim() {
        guard let p = drag?.pointer else { return }
        let scrolled = pans.map { CGFloat($0.target) }
        let landing = overview.drop(at: p, world: world, area: area, pans: scrolled)
        drag?.drop = landing?.drop
        marker.isHidden = landing == nil
        guard let landing else { return }
        marker.frame = landing.marker
        marker.backgroundColor = Config.hoverColor
    }

    func mouseUp(at p: CGPoint) {
        guard let d = drag else {
            if overviewOpen { onPick(nil, overview.workspace(at: p) ?? world.active) }
            return
        }
        guard d.lifted else {
            drag = nil
            onPick(d.card.id, workspace(of: d.card))
            return
        }
        var next = world
        if let drop = d.drop { next.move(d.card.id, to: drop, area: area) }
        withoutAnimation {
            marker.isHidden = true
            settle(d.card, in: next)
            drag = nil
        }
        if let drop = d.drop { onDrop(d.card.id, drop) }
    }

    /// Closing the overview in the middle of a drag puts the window back.
    private func dropDrag() {
        hovered = nil
        guard let d = drag else { return }
        marker.isHidden = true
        if d.lifted { settle(d.card, in: world) }
        drag = nil
    }

    /// Hands a dragged card back to its row without a visual jump: same spot on screen, in the new row's units.
    private func settle(_ card: Card, in next: World) {
        let w = next.workspace(of: card.id) ?? world.active, floats = next.workspaces[w].floating.contains(card.id)
        let old = dragScale(Drag(card: card, grab: .zero, start: .zero)), slot = overview.slots[w]
        let on = card.layer.position
        var origin = inStrip(on, of: w)
        if floats { origin = CGPoint(x: origin.x + area.minX - next.workspaces[w].viewX, y: origin.y + area.minY) }
        let ratio = old / slot.scale
        card.layer.transform = CATransform3DIdentity
        card.layer.opacity = 1
        (floats ? rows[w].floats : rows[w].strip).addSublayer(card.layer)
        let here = CGRect(origin: origin, size: CGSize(width: card.frame.width * ratio, height: card.frame.height * ratio))
        card.from = Card.Spot(rest: here, overview: here)
        card.to = card.from
        card.place(progress: 1, zoom: 1)
    }

    func keyDown(_ event: NSEvent) { onKey(event) }
}

/// A borderless overlay just above ordinary windows, and below the bar and the terminal.
private final class StagePanel: NSPanel {
    private var takesKeys = false

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Reported as see-through so apps beneath aren't told they are hidden and stop drawing.
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { takesKeys }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    /// Cmd-Q here means some window, never us.
    override func performKeyEquivalent(with event: NSEvent) -> Bool { event.modifierFlags.contains(.command) }

    /// Only the overview takes the mouse and keyboard; during a swipe clicks go straight through.
    func accepts(input: Bool) {
        guard input != takesKeys else { return }
        takesKeys = input
        ignoresMouseEvents = !input
        if input { makeKey() } else { resignKey() }
    }
}

/// Holds the layers and passes input on. Top-left origin, like the window server.
private final class StageView: NSView {
    weak var stage: Stage?
    let canvas = CALayer()

    init() {
        super.init(frame: .zero)
        layer = CALayer()
        wantsLayer = true
        canvas.isGeometryFlipped = true
        layer?.addSublayer(canvas)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        withoutAnimation { canvas.frame = bounds }
    }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func point(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }
    override func mouseMoved(with e: NSEvent) { stage?.mouseMoved(to: point(e)) }
    override func mouseDown(with e: NSEvent) { stage?.mouseDown(at: point(e)) }
    override func mouseDragged(with e: NSEvent) { stage?.mouseDragged(to: point(e)) }
    override func mouseUp(with e: NSEvent) { stage?.mouseUp(at: point(e)) }
    override func keyDown(with e: NSEvent) { stage?.keyDown(e) }
    override func scrollWheel(with e: NSEvent) {
        // Up and down scroll along the strip too: there is nowhere else to go.
        let delta = abs(e.scrollingDeltaX) >= abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
        stage?.scroll(by: -delta * (e.hasPreciseScrollingDeltas ? 1.4 : 40), at: point(e))
    }
}

/// Softens the ends of a scrolled strip. Kept thin: over a longer stretch, a dark window on light glass turns to fog.
private final class EdgeFade: CAGradientLayer {
    static let width: CGFloat = 20
    /// Eased, because a straight ramp still shows where it starts.
    private static let ramp: [CGFloat] = [0, 0.1, 0.35, 0.68, 0.92, 1]

    override init() {
        super.init()
        anchorPoint = .zero
        startPoint = CGPoint(x: 0, y: 0.5)
        endPoint = CGPoint(x: 1, y: 0.5)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// `left` and `right` run from 0, no fade, to 1.
    func fit(_ size: CGSize, left: CGFloat, right: CGFloat) {
        bounds.size = size
        let share = min(EdgeFade.width / max(size.width, 1), 0.5), last = CGFloat(EdgeFade.ramp.count - 1)
        let steps = EdgeFade.ramp.indices.map { CGFloat($0) / last * share }
        locations = (steps + steps.reversed().map { 1 - $0 }).map { NSNumber(value: Double($0)) }
        colors = EdgeFade.ramp.map { CGColor(gray: 0, alpha: 1 - left * (1 - $0)) } + EdgeFade.ramp.reversed().map { CGColor(gray: 0, alpha: 1 - right * (1 - $0)) }
    }
}
