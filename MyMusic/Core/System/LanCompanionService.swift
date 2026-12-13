import Foundation
import MultipeerConnectivity
import UIKit

extension Notification.Name {
    static let myMusicLanCommand = Notification.Name("MyMusicLanCommand")
    static let myMusicLanFile = Notification.Name("MyMusicLanFile")
}

struct LanPeerInfo: Identifiable, Hashable {
    var id: String
    var name: String
    var peer: MCPeerID

    static func == (lhs: LanPeerInfo, rhs: LanPeerInfo) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// 同一 Wi-Fi 下的设备互控：播放控制、当前曲目状态、设置同步请求与文件传输。
/// 没有 tvOS 端，所以“TV 点歌”在 iOS 侧表现为同网设备面板 + 二维码房间码。
final class LanCompanionService: NSObject, ObservableObject {
    static let shared = LanCompanionService()
    static let serviceType = "mymusic-panel"

    @Published private(set) var roomCode = ""
    @Published private(set) var peers: [LanPeerInfo] = []
    @Published private(set) var hosting = false
    @Published private(set) var browsing = false
    @Published private(set) var connected = false
    @Published private(set) var log: [String] = []

    private let localPeer = MCPeerID(displayName: UIDevice.current.name)
    private lazy var session = MCSession(peer: localPeer, securityIdentity: nil,
                                         encryptionPreference: .required)
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var currentRoom = ""

    override private init() {
        super.init()
        session.delegate = self
    }

    func host(room: String) {
        stop()
        let code = normalized(room)
        guard !code.isEmpty else { return }
        currentRoom = code
        roomCode = code
        hosting = true
        let advertiser = MCNearbyServiceAdvertiser(peer: localPeer,
                                                   discoveryInfo: ["room": code],
                                                   serviceType: Self.serviceType)
        advertiser.delegate = self
        self.advertiser = advertiser
        advertiser.startAdvertisingPeer()
        append("正在创建房间 \(code)")
    }

    func join(room: String) {
        stop()
        let code = normalized(room)
        guard !code.isEmpty else { return }
        currentRoom = code
        roomCode = code
        browsing = true
        let browser = MCNearbyServiceBrowser(peer: localPeer, serviceType: Self.serviceType)
        browser.delegate = self
        self.browser = browser
        browser.startBrowsingForPeers()
        append("正在查找房间 \(code)")
    }

    func stop() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        advertiser = nil
        browser = nil
        session.disconnect()
        hosting = false
        browsing = false
        connected = false
        peers = []
        currentRoom = ""
        roomCode = ""
    }

    var roomPayload: String {
        "mymusic://room?code=\(roomCode)"
    }

    func send(command: String, payload: [String: String] = [:]) {
        guard !session.connectedPeers.isEmpty else {
            append("没有已连接设备")
            return
        }
        var message: [String: Any] = ["type": "command", "command": command, "payload": payload]
        message["sender"] = localPeer.displayName
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        do {
            try session.send(data, toPeers: session.connectedPeers, with: .reliable)
            append("发送 \(command)")
        } catch {
            append("发送失败：\(error.localizedDescription)")
        }
    }

    func sendFile(_ url: URL) {
        guard let peer = session.connectedPeers.first else {
            append("没有已连接设备")
            return
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        session.sendResource(at: url, withName: url.lastPathComponent, toPeer: peer) { [weak self] error in
            DispatchQueue.main.async {
                self?.append(error == nil ? "文件已发送：\(url.lastPathComponent)"
                             : "文件发送失败：\(error!.localizedDescription)")
            }
        }
    }

    private func normalized(_ value: String) -> String {
        let digits = value.uppercased().filter { $0.isLetter || $0.isNumber }
        return String(digits.prefix(8))
    }

    private func updatePeers() {
        let list = session.connectedPeers.enumerated().map { index, peer in
            LanPeerInfo(id: "\(peer.displayName)-\(index)", name: peer.displayName, peer: peer)
        }
        if Thread.isMainThread {
            peers = list
            connected = !list.isEmpty
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.peers = list
                self?.connected = !list.isEmpty
            }
        }
    }

    private func append(_ text: String) {
        let line = "\(Date().formatted(date: .omitted, time: .shortened)) \(text)"
        if Thread.isMainThread {
            log.insert(line, at: 0)
            if log.count > 40 { log.removeLast(log.count - 40) }
        } else {
            DispatchQueue.main.async { [weak self] in self?.append(text) }
        }
    }

    private func handle(data: Data, from peer: MCPeerID) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return }
        if type == "command", let command = object["command"] as? String {
            let payload = object["payload"] as? [String: String] ?? [:]
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .myMusicLanCommand, object: nil,
                                                userInfo: ["command": command, "payload": payload,
                                                           "sender": peer.displayName])
            }
            append("收到 \(peer.displayName) 的 \(command)")
        }
    }
}

extension LanCompanionService: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser,
                    didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?,
                    invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        invitationHandler(true, session)
        append("接受 \(peerID.displayName) 加入")
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser,
                    didNotStartAdvertisingPeer error: Error) {
        append("广播失败：\(error.localizedDescription)")
    }
}

extension LanCompanionService: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
                 withDiscoveryInfo info: [String: String]?) {
        let room = info?["room"] ?? ""
        guard room == currentRoom else { return }
        append("发现 \(peerID.displayName)，邀请加入")
        browser.invitePeer(peerID, to: session, withContext: nil, timeout: 12)
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        append("查找失败：\(error.localizedDescription)")
    }
}

extension LanCompanionService: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID,
                 didChange state: MCSessionState) {
        switch state {
        case .connected: append("\(peerID.displayName) 已连接")
        case .connecting: append("\(peerID.displayName) 连接中")
        case .notConnected: append("\(peerID.displayName) 已断开")
        @unknown default: break
        }
        updatePeers()
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        handle(data: data, from: peerID)
    }

    func session(_ session: MCSession, didReceive stream: InputStream,
                 withName streamName: String, fromPeer peerID: MCPeerID) {}

    func session(_ session: MCSession,
                 didStartReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, with progress: Progress) {
        append("开始接收 \(resourceName)")
    }

    func session(_ session: MCSession,
                 didFinishReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        guard let localURL else {
            if let error { append("接收失败：\(error.localizedDescription)") }
            return
        }
        let target = LocalLibrary.downloadsDirectory.appendingPathComponent(resourceName)
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.copyItem(at: localURL, to: target)
            append("已接收文件：\(resourceName)")
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .myMusicLanFile, object: nil,
                                                userInfo: ["path": target.path,
                                                           "sender": peerID.displayName])
            }
        } catch {
            append("保存文件失败：\(error.localizedDescription)")
        }
    }
}
