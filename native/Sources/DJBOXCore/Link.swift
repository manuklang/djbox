import Foundation
import Darwin

/// Ableton Link compatible peer (protocol v1) on BSD sockets – port of `main/link.mjs`.
///  - discovery: "_asdp_v\u{1}" Alive/Response/ByeBye on 224.76.78.75:20808 (every running IPv4 interface incl. loopback)
///  - payload: tmln (timeline), sess (session id), stst (start/stop), mep4 (measurement endpoint)
///  - measurement: "_link_v\u{1}" ping/pong → ghost-time offset (median)
///  - the oldest session wins; within a session the timeline with the larger beat origin wins.
/// Times are microseconds of the host clock (mach absolute time). Ghost time = host + intercept.
public final class LinkPeer {
    public struct Timeline: Equatable {
        public var bpm: Double
        public var beatOrigin: Double
        public var timeOrigin: Int64
        public func beats(atGhost g: Int64) -> Double { beatOrigin + Double(g - timeOrigin) / (60e6 / bpm) }
    }

    public static func nowMicros() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000) }

    static let mcastAddr = "224.76.78.75"
    static let mcastPort: UInt16 = 20808
    static let discoHeader: [UInt8] = [0x5f, 0x61, 0x73, 0x64, 0x70, 0x5f, 0x76, 0x01]
    static let linkHeader: [UInt8] = [0x5f, 0x6c, 0x69, 0x6e, 0x6b, 0x5f, 0x76, 0x01]
    static let alive: UInt8 = 1, response: UInt8 = 2, byebye: UInt8 = 3
    static let ping: UInt8 = 1, pong: UInt8 = 2
    static let ttl: UInt8 = 5
    static let sessionEps: Int64 = 500_000
    static func key(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    static let kTmln = key("tmln"), kSess = key("sess"), kStst = key("stst"), kMep4 = key("mep4")
    static let kHt = key("__ht"), kGt = key("__gt"), kPgt = key("_pgt")

    // MARK: - state (only touched on `queue`)

    private let queue = DispatchQueue(label: "djbox.link")
    public let nodeId: [UInt8]
    private var sessionIdStore: [UInt8]
    private var intercept: Int64
    private var timelineStore: Timeline

    private struct Peer { var id: [UInt8]; var sessionId: [UInt8]; var timeline: Timeline; var mep: (UInt32, UInt16)?; var seen: Date; var ttl: UInt8; var gw: Int }
    private struct Session { var id: [UInt8]; var timeline: Timeline; var intercept: Int64?; var measuring: Bool }
    private final class Gateway {
        let addr: in_addr
        let name: String
        var disco: Int32 = -1, meas: Int32 = -1
        var measPort: UInt16 = 0
        var sources: [DispatchSourceRead] = []
        var pending: [Int: ([UInt8]) -> Void] = [:]
        init(addr: in_addr, name: String) { self.addr = addr; self.name = name }
        var isLoopback: Bool { (UInt32(bigEndian: addr.s_addr) >> 24) == 127 }
    }
    private var peers: [[UInt8]: Peer] = [:]
    private var sessions: [[UInt8]: Session] = [:]
    private var gateways: [Gateway] = []
    private var mcastFd: Int32 = -1
    private var mcastSource: DispatchSourceRead?
    private var timer: DispatchSourceTimer?
    private var remeasureTimer: DispatchSourceTimer?
    private var gone: [[UInt8]: Date] = [:]
    private var runningStore = false
    private var nextHandler = 0

    /// Called on the Link queue whenever peers / tempo / session change.
    public var onChange: (() -> Void)?

    public init(bpm: Double = 120) {
        var id = [UInt8](repeating: 0, count: 8)
        arc4random_buf(&id, 8)
        nodeId = id
        sessionIdStore = id
        intercept = -LinkPeer.nowMicros()
        timelineStore = Timeline(bpm: min(999, max(20, bpm)), beatOrigin: 0, timeOrigin: 0)
    }

    deinit { if runningStore { closeAll() } }

    // MARK: - public, thread-safe API

    public var isRunning: Bool { queue.sync { runningStore } }
    public var bpm: Double { queue.sync { timelineStore.bpm } }
    public var sessionId: [UInt8] { queue.sync { sessionIdStore } }
    public var numPeers: Int { queue.sync { peerCount() } }
    public var timeline: Timeline { queue.sync { timelineStore } }

    /// Session beat at a host time (µs).
    public func beatAt(host: Int64 = LinkPeer.nowMicros()) -> Double {
        queue.sync { timelineStore.beats(atGhost: host + intercept) }
    }

    public func setTempo(_ bpmIn: Double, host: Int64 = LinkPeer.nowMicros()) {
        queue.sync {
            let bpm = min(999, max(20, bpmIn))
            guard abs(bpm - timelineStore.bpm) > 1e-6 else { return }
            let g = host + intercept
            let cur = timelineStore.beats(atGhost: g)
            let bo = max(cur, timelineStore.beatOrigin + 1e-6)
            timelineStore = Timeline(bpm: bpm, beatOrigin: bo, timeOrigin: g - Int64(((cur - bo) * (60e6 / bpm)).rounded()))
            broadcast()
            onChange?()
        }
    }

    /// Re-phases the session so that session beat `beat` falls on host time `host`.
    public func forceBeat(_ beat: Double, host: Int64 = LinkPeer.nowMicros()) {
        queue.sync {
            let g = host + intercept
            let bo = max(beat, timelineStore.beatOrigin + 1e-6)
            timelineStore = Timeline(bpm: timelineStore.bpm, beatOrigin: bo, timeOrigin: g - Int64(((beat - bo) * (60e6 / timelineStore.bpm)).rounded()))
            broadcast()
            onChange?()
        }
    }

    @discardableResult
    public func start() -> Bool {
        queue.sync {
            guard !runningStore else { return true }
            runningStore = true
            openSockets()
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 0.25, repeating: 0.25)
            t.setEventHandler { [weak self] in self?.broadcast(); self?.prune() }
            t.resume()
            timer = t
            let r = DispatchSource.makeTimerSource(queue: queue)
            r.schedule(deadline: .now() + 30, repeating: 30)
            r.setEventHandler { [weak self] in guard let self else { return }; self.measureSession(self.sessionIdStore, current: true) }
            r.resume()
            remeasureTimer = r
            broadcast()
            onChange?()
            return !gateways.isEmpty
        }
    }

    public func stop() {
        queue.sync {
            guard runningStore else { return }
            runningStore = false
            timer?.cancel(); timer = nil
            remeasureTimer?.cancel(); remeasureTimer = nil
            sendByeBye()
            usleep(25_000)
            sendByeBye()
            closeAll()
            peers.removeAll()
            sessions.removeAll()
            onChange?()
        }
    }

    // MARK: - sockets

    private static func inAddr(_ s: String) -> in_addr { var a = in_addr(); inet_pton(AF_INET, s, &a); return a }
    private static func addrString(_ a: in_addr) -> String {
        var a = a
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &a, &buf, socklen_t(INET_ADDRSTRLEN))
        return String(cString: buf)
    }

    private static func udpSocket(bind addr: in_addr, port: UInt16, reuse: Bool) -> Int32? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        var one: Int32 = 1
        if reuse {
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &one, socklen_t(MemoryLayout<Int32>.size))
        }
        var sa = sockaddr_in()
        sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        sa.sin_family = sa_family_t(AF_INET)
        sa.sin_port = port.bigEndian
        sa.sin_addr = addr
        let r = withUnsafePointer(to: &sa) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard r == 0 else { close(fd); return nil }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        return fd
    }

    private static func boundPort(_ fd: Int32) -> UInt16 {
        var sa = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &sa) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        return UInt16(bigEndian: sa.sin_port)
    }

    /// Every running IPv4 interface, including loopback (that is how Link apps on one computer find each other).
    private static func interfaces() -> [(String, in_addr)] {
        var out: [(String, in_addr)] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return [("lo0", inAddr("127.0.0.1"))] }
        defer { freeifaddrs(ifap) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let ifa = cur.pointee
            if let sa = ifa.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET), (Int32(ifa.ifa_flags) & IFF_UP) != 0 {
                let a = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                out.append((String(cString: ifa.ifa_name), a))
            }
            p = ifa.ifa_next
        }
        if !out.contains(where: { (UInt32(bigEndian: $0.1.s_addr) >> 24) == 127 }) { out.append(("lo0", inAddr("127.0.0.1"))) }
        return out
    }

    private func readSource(_ fd: Int32, _ handler: @escaping ([UInt8], sockaddr_in) -> Void) -> DispatchSourceRead {
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler {
            let cap = 2048
            var buf = [UInt8](repeating: 0, count: cap)
            while true {
                var from = sockaddr_in()
                var len = socklen_t(MemoryLayout<sockaddr_in>.size)
                let n = withUnsafeMutablePointer(to: &from) { fp in
                    fp.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, cap, 0, $0, &len) }
                }
                if n <= 0 { break }
                handler(Array(buf[0..<n]), from)
            }
        }
        src.resume()
        return src
    }

    private func openSockets() {
        let mcast = LinkPeer.inAddr(LinkPeer.mcastAddr)
        if let fd = LinkPeer.udpSocket(bind: in_addr(s_addr: 0), port: LinkPeer.mcastPort, reuse: true) {
            mcastFd = fd
            var loop: UInt8 = 1
            setsockopt(fd, IPPROTO_IP, IP_MULTICAST_LOOP, &loop, 1)
            for (_, a) in LinkPeer.interfaces() {
                var mreq = ip_mreq(imr_multiaddr: mcast, imr_interface: a)
                setsockopt(fd, IPPROTO_IP, IP_ADD_MEMBERSHIP, &mreq, socklen_t(MemoryLayout<ip_mreq>.size))
            }
            mcastSource = readSource(fd) { [weak self] msg, from in self?.onDiscovery(msg, from, gw: nil) }
        }
        for (name, a) in LinkPeer.interfaces() {
            let gw = Gateway(addr: a, name: name)
            guard let d = LinkPeer.udpSocket(bind: a, port: 0, reuse: true) else { continue }
            guard let m = LinkPeer.udpSocket(bind: a, port: 0, reuse: false) else { close(d); continue }
            var ifa = a
            setsockopt(d, IPPROTO_IP, IP_MULTICAST_IF, &ifa, socklen_t(MemoryLayout<in_addr>.size))
            var loop: UInt8 = 1, ttl: UInt8 = 2
            setsockopt(d, IPPROTO_IP, IP_MULTICAST_LOOP, &loop, 1)
            setsockopt(d, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, 1)
            gw.disco = d; gw.meas = m
            gw.measPort = LinkPeer.boundPort(m)
            let gi = gateways.count
            gateways.append(gw)
            gw.sources.append(readSource(d) { [weak self] msg, from in self?.onDiscovery(msg, from, gw: gi) })
            gw.sources.append(readSource(m) { [weak self] msg, from in self?.onMeasurement(msg, from, gw: gi) })
        }
    }

    private func closeAll() {
        mcastSource?.cancel(); mcastSource = nil
        if mcastFd >= 0 { close(mcastFd); mcastFd = -1 }
        for g in gateways {
            g.sources.forEach { $0.cancel() }
            if g.disco >= 0 { close(g.disco) }
            if g.meas >= 0 { close(g.meas) }
        }
        gateways.removeAll()
    }

    private func sendTo(_ fd: Int32, _ bytes: [UInt8], _ addr: in_addr, _ port: UInt16) {
        var sa = sockaddr_in()
        sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        sa.sin_family = sa_family_t(AF_INET)
        sa.sin_port = port.bigEndian
        sa.sin_addr = addr
        _ = withUnsafePointer(to: &sa) { sp in
            sp.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }

    // MARK: - encoding

    static func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)] }
    static func be64(_ v: Int64) -> [UInt8] { let u = UInt64(bitPattern: v); return stride(from: 56, through: 0, by: -8).map { UInt8(u >> UInt64($0) & 0xff) } }
    static func rd32(_ b: [UInt8], _ o: Int) -> UInt32 { UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3]) }
    static func rd64(_ b: [UInt8], _ o: Int = 0) -> Int64 { Int64(bitPattern: (0..<8).reduce(UInt64(0)) { $0 << 8 | UInt64(b[o + $1]) }) }
    static func entry(_ k: UInt32, _ v: [UInt8]) -> [UInt8] { be32(k) + be32(UInt32(v.count)) + v }

    static func parseEntries(_ b: [UInt8], _ start: Int) -> [UInt32: [UInt8]]? {
        var out: [UInt32: [UInt8]] = [:]
        var o = start
        while o + 8 <= b.count {
            let k = rd32(b, o), size = Int(rd32(b, o + 4))
            let v = o + 8
            guard v + size <= b.count else { return nil }
            out[k] = Array(b[v..<v + size])
            o = v + size
        }
        return out
    }

    static func encTimeline(_ t: Timeline) -> [UInt8] {
        be64(Int64((60e6 / t.bpm).rounded())) + be64(Int64((t.beatOrigin * 1e6).rounded())) + be64(t.timeOrigin)
    }
    static func decTimeline(_ b: [UInt8]?) -> Timeline? {
        guard let b, b.count >= 24 else { return nil }
        let mpb = rd64(b, 0)
        guard mpb > 0 else { return nil }
        return Timeline(bpm: 60e6 / Double(mpb), beatOrigin: Double(rd64(b, 8)) / 1e6, timeOrigin: rd64(b, 16))
    }

    private func payload(_ gw: Gateway) -> [UInt8] {
        let ip = LinkPeer.be32(UInt32(bigEndian: gw.addr.s_addr))
        let mep = ip + [UInt8(gw.measPort >> 8), UInt8(gw.measPort & 0xff)]
        let stst: [UInt8] = [0] + LinkPeer.be64(0) + LinkPeer.be64(0)
        return LinkPeer.entry(LinkPeer.kTmln, LinkPeer.encTimeline(timelineStore)) + LinkPeer.entry(LinkPeer.kSess, sessionIdStore)
            + LinkPeer.entry(LinkPeer.kStst, stst) + LinkPeer.entry(LinkPeer.kMep4, mep)
    }

    private func send(_ gw: Gateway, _ type: UInt8, _ addr: in_addr, _ port: UInt16) {
        var msg = LinkPeer.discoHeader + [type, type == LinkPeer.byebye ? 0 : LinkPeer.ttl, 0, 0] + nodeId
        if type != LinkPeer.byebye { msg += payload(gw) }
        sendTo(gw.disco, msg, addr, port)
    }

    private func broadcast() {
        guard runningStore else { return }
        let m = LinkPeer.inAddr(LinkPeer.mcastAddr)
        for gw in gateways { send(gw, LinkPeer.alive, m, LinkPeer.mcastPort) }
    }

    private func sendByeBye() {
        let m = LinkPeer.inAddr(LinkPeer.mcastAddr)
        for gw in gateways { send(gw, LinkPeer.byebye, m, LinkPeer.mcastPort) }
    }

    private func gatewayFor(_ a: in_addr) -> Int? {
        guard !gateways.isEmpty else { return nil }
        let ip = UInt32(bigEndian: a.s_addr)
        if ip >> 24 == 127 { return gateways.firstIndex { $0.isLoopback } ?? 0 }
        return gateways.firstIndex { UInt32(bigEndian: $0.addr.s_addr) >> 8 == ip >> 8 } ?? gateways.firstIndex { !$0.isLoopback } ?? 0
    }

    private func peerCount() -> Int { peers.values.filter { $0.sessionId == sessionIdStore }.count }

    // MARK: - discovery

    private func onDiscovery(_ msg: [UInt8], _ from: sockaddr_in, gw hint: Int?) {
        guard msg.count >= 20, Array(msg[0..<8]) == LinkPeer.discoHeader else { return }
        let type = msg[8], ttl = msg[9]
        let group = UInt16(msg[10]) << 8 | UInt16(msg[11])
        let ident = Array(msg[12..<20])
        guard group == 0, ident != nodeId, let gi = hint ?? gatewayFor(from.sin_addr) else { return }
        if type == LinkPeer.byebye {
            gone[ident] = Date()
            if peers.removeValue(forKey: ident) != nil { onChange?() }
            return
        }
        guard type == LinkPeer.alive || type == LinkPeer.response else { return }
        if let g = gone[ident] { if Date().timeIntervalSince(g) < 2 { return }; gone[ident] = nil }
        if type == LinkPeer.alive { send(gateways[gi], LinkPeer.response, from.sin_addr, UInt16(bigEndian: from.sin_port)) }
        guard let e = LinkPeer.parseEntries(msg, 20), let tl = LinkPeer.decTimeline(e[LinkPeer.kTmln]),
              let sess = e[LinkPeer.kSess], sess.count == 8 else { return }
        var mep: (UInt32, UInt16)?
        if let m = e[LinkPeer.kMep4], m.count == 6 { mep = (LinkPeer.rd32(m, 0), UInt16(m[4]) << 8 | UInt16(m[5])) }
        let old = peers[ident]
        peers[ident] = Peer(id: ident, sessionId: sess, timeline: tl, mep: mep, seen: Date(), ttl: ttl, gw: gi)
        sawSessionTimeline(sess, tl)
        // a new peer, or one that joined another session (e.g. ours): the peer count changes
        if old == nil || old?.sessionId != sess { onChange?() }
    }

    private func prune() {
        let now = Date()
        var changed = false
        for (id, p) in peers where now.timeIntervalSince(p.seen) > Double(max(1, p.ttl)) + 1 { peers[id] = nil; changed = true }
        let live = Set(peers.values.map(\.sessionId))
        for sid in sessions.keys where !live.contains(sid) { sessions[sid] = nil }
        if changed { onChange?() }
    }

    // MARK: - sessions + measurement

    private func sawSessionTimeline(_ sid: [UInt8], _ tl: Timeline) {
        if sid == sessionIdStore {
            if tl.beatOrigin > timelineStore.beatOrigin + 1e-7 { timelineStore = tl; onChange?() }
            return
        }
        if var s = sessions[sid] {
            if tl.beatOrigin > s.timeline.beatOrigin { s.timeline = tl; sessions[sid] = s }
        } else {
            sessions[sid] = Session(id: sid, timeline: tl, intercept: nil, measuring: false)
            measureSession(sid)
        }
    }

    private func measureSession(_ sid: [UInt8], current: Bool = false) {
        let cand = peers.values.filter { $0.sessionId == sid && $0.mep != nil }
        guard !cand.isEmpty else { return }
        let peer = cand.first { $0.id == sid } ?? cand[0]
        if !current {
            guard var s = sessions[sid], !s.measuring else { return }
            s.measuring = true
            sessions[sid] = s
        }
        measure(peer) { [weak self] offset in
            guard let self else { return }
            if !current, var s = self.sessions[sid] { s.measuring = false; self.sessions[sid] = s }
            guard let offset else { if !current { self.sessions[sid] = nil }; return }
            self.handleMeasurement(sid, offset)
        }
    }

    private func measure(_ peer: Peer, done: @escaping (Int64?) -> Void) {
        guard let (ip, port) = peer.mep, peer.gw < gateways.count else { done(nil); return }
        let gw = gateways[peer.gw]
        let to = in_addr(s_addr: ip.bigEndian)
        var data: [Double] = []
        var tries = 0
        var finished = false
        var work: DispatchWorkItem?
        let hid = nextHandler; nextHandler += 1
        func sendPing(_ extra: Int64? = nil) {
            var msg = LinkPeer.linkHeader + [LinkPeer.ping] + LinkPeer.entry(LinkPeer.kHt, LinkPeer.be64(LinkPeer.nowMicros()))
            if let extra { msg += LinkPeer.entry(LinkPeer.kPgt, LinkPeer.be64(extra)) }
            sendTo(gw.meas, msg, to, port)
        }
        func finish(_ r: Int64?) {
            guard !finished else { return }
            finished = true
            work?.cancel()
            gw.pending[hid] = nil
            done(r)
        }
        func arm() {
            work?.cancel()
            let w = DispatchWorkItem {
                if tries < 5 { tries += 1; sendPing(); arm() } else { finish(nil) }
            }
            work = w
            queue.asyncAfter(deadline: .now() + 0.05, execute: w)
        }
        gw.pending[hid] = { msg in
            guard let e = LinkPeer.parseEntries(msg, 9) else { return }
            guard let sess = e[LinkPeer.kSess], sess == peer.sessionId else { finish(nil); return }
            let host = LinkPeer.nowMicros()
            let gt = e[LinkPeer.kGt].map { LinkPeer.rd64($0) } ?? 0
            let pgt = e[LinkPeer.kPgt].map { LinkPeer.rd64($0) } ?? 0
            let ht = e[LinkPeer.kHt].map { LinkPeer.rd64($0) } ?? 0
            sendPing(gt)
            if gt != 0 && ht != 0 {
                data.append(Double(gt) - Double(host + ht) / 2)
                if pgt != 0 { data.append(Double(gt + pgt) / 2 - Double(ht)) }
            }
            if data.count > 100 {
                let s = data.sorted()
                let m = s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
                finish(Int64(m.rounded()))
            } else { arm() }
        }
        sendPing()
        arm()
    }

    private func handleMeasurement(_ sid: [UInt8], _ offset: Int64) {
        if sid == sessionIdStore { intercept = offset; onChange?(); return }
        guard var s = sessions[sid] else { return }
        s.intercept = offset
        let host = LinkPeer.nowMicros()
        let diff = (host + offset) - (host + intercept)
        if diff > LinkPeer.sessionEps || (abs(diff) < LinkPeer.sessionEps && sid.lexicographicallyPrecedes(sessionIdStore)) {
            // join the other (older) session
            let old = Session(id: sessionIdStore, timeline: timelineStore, intercept: intercept, measuring: false)
            sessionIdStore = sid
            intercept = offset
            timelineStore = s.timeline
            sessions[sid] = nil
            sessions[old.id] = old
            broadcast()
            onChange?()
        } else {
            sessions[sid] = s
        }
    }

    private func onMeasurement(_ msg: [UInt8], _ from: sockaddr_in, gw gi: Int) {
        guard msg.count >= 9, Array(msg[0..<8]) == LinkPeer.linkHeader, gi < gateways.count else { return }
        let gw = gateways[gi]
        if msg[8] == LinkPeer.ping {
            guard msg.count - 9 <= 32 else { return }
            let reply = LinkPeer.linkHeader + [LinkPeer.pong] + LinkPeer.entry(LinkPeer.kSess, sessionIdStore)
                + LinkPeer.entry(LinkPeer.kGt, LinkPeer.be64(LinkPeer.nowMicros() + intercept)) + Array(msg[9...])
            sendTo(gw.meas, reply, from.sin_addr, UInt16(bigEndian: from.sin_port))
        } else if msg[8] == LinkPeer.pong {
            for h in Array(gw.pending.values) { h(msg) }
        }
    }
}
