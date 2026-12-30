import Foundation
import Combine
import MultipeerConnectivity
import Network
import OmniDashCore

/// Dual-device synchronization layer prepared for future iPad / Android tablet dashboard expansion:
/// - Apple-to-Apple: `MultipeerConnectivity` (zero-IP peer-to-peer Wi-Fi Direct / BLE)
/// - Cross-platform: Local WebSocket server (`NWListener` on port 8765) streaming `TelemetryPacket` JSON
final class DualDeviceSyncManager: NSObject, ObservableObject {
    @Published var role: DeviceRole = .standalone {
        didSet { reconfigure() }
    }
    @Published private(set) var connectedPeerNames: [String] = []
    @Published private(set) var statusText: String = "單機模式（已預留雙機同步）"

    var onPacketReceived: ((TelemetryPacket) -> Void)?

    private let serviceType = "omnidash-sync"
    private let myPeerId = MCPeerID(displayName: "OmniDash-\(Int.random(in: 100...999))")
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var wsListener: NWListener?
    private var wsConnections: [NWConnection] = []
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    override init() {
        super.init()
    }

    func reconfigure() {
        stopAll()
        switch role {
        case .standalone:
            statusText = "單機模式（已預留雙機同步）"
        case .sensorHost:
            startHosting()
        case .displayClient:
            startBrowsing()
        }
    }

    func stopAll() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session?.disconnect()
        advertiser = nil
        browser = nil
        session = nil
        wsConnections.forEach { $0.cancel() }
        wsConnections.removeAll()
        wsListener?.cancel()
        wsListener = nil
        connectedPeerNames.removeAll()
    }

    func broadcast(_ packet: TelemetryPacket) {
        guard role == .sensorHost, let data = try? encoder.encode(packet) else { return }

        if let session, !session.connectedPeers.isEmpty {
            try? session.send(data, toPeers: session.connectedPeers, with: .unreliable)
        }

        if !wsConnections.isEmpty {
            let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
            let context = NWConnection.ContentContext(identifier: "telemetry", metadata: [metadata])
            for conn in wsConnections {
                conn.send(content: data, contentContext: context, isComplete: true, completion: .idempotent)
            }
        }
    }

    private func startHosting() {
        let sess = MCSession(peer: myPeerId, securityIdentity: nil, encryptionPreference: .required)
        sess.delegate = self
        self.session = sess

        let adv = MCNearbyServiceAdvertiser(peer: myPeerId, discoveryInfo: nil, serviceType: serviceType)
        adv.delegate = self
        adv.startAdvertisingPeer()
        self.advertiser = adv

        startLocalWebSocketServer(port: 8765)
        statusText = "感測端廣播中（Multipeer + WS :8765）"
    }

    private func startBrowsing() {
        let sess = MCSession(peer: myPeerId, securityIdentity: nil, encryptionPreference: .required)
        sess.delegate = self
        self.session = sess

        let br = MCNearbyServiceBrowser(peer: myPeerId, serviceType: serviceType)
        br.delegate = self
        br.startBrowsingForPeers()
        self.browser = br
        statusText = "正在搜尋擋風玻璃感測端手機..."
    }

    private func startLocalWebSocketServer(port: UInt16) {
        let params = NWParameters.tcp
        let wsOptions = NWProtocolWebSocket.Options()
        wsOptions.autoReplyPing = true
        params.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)

        guard let nwPort = NWEndpoint.Port(rawValue: port),
              let listener = try? NWListener(using: params, on: nwPort) else { return }
        listener.newConnectionHandler = { [weak self] conn in
            guard let self else { return }
            conn.start(queue: .main)
            self.wsConnections.append(conn)
            conn.stateUpdateHandler = { [weak self] state in
                if case .cancelled = state {
                    self?.wsConnections.removeAll { $0 === conn }
                } else if case .failed = state {
                    self?.wsConnections.removeAll { $0 === conn }
                }
            }
        }
        listener.start(queue: .main)
        self.wsListener = listener
    }
}

extension DualDeviceSyncManager: MCSessionDelegate, MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            self.connectedPeerNames = session.connectedPeers.map(\.displayName)
            if self.connectedPeerNames.isEmpty {
                self.statusText = self.role == .sensorHost ? "等待平板副螢幕連線..." : "正在搜尋感測端手機..."
            } else {
                self.statusText = "已連線：\(self.connectedPeerNames.joined(separator: ", "))"
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        if let packet = try? decoder.decode(TelemetryPacket.self, from: data) {
            DispatchQueue.main.async { self.onPacketReceived?(packet) }
        }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        invitationHandler(true, session)
    }

    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        guard let session else { return }
        browser.invitePeer(peerID, to: session, withContext: nil, timeout: 10)
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}
