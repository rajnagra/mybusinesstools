import Foundation
import MultipeerConnectivity
import Observation

/// A nearby room for up to 8 phones, with one phone as host.
///
/// The host advertises; guests browse, see the host's game and ask to join.
/// Every guest talks only to the host (a star), and the host runs the game.
/// Works over Bluetooth and peer-to-peer Wi-Fi with no internet or network.
///
/// Reusable by any game: give it a `gameID` and exchange your own Codable
/// messages as `Data`.
@MainActor
@Observable
final class PartyConnection: NSObject {
    static let serviceType = "mbt-chat"
    /// MultipeerConnectivity's limit, including the host.
    static let maxPlayers = 8

    enum Role { case host, guest }

    enum Status: Equatable {
        case idle
        /// Host: waiting for guests to join.
        case hosting
        /// Guest: looking for games.
        case browsing
        case joining(String)
        /// Guest: connected to the host.
        case joined(String)
        /// Guest: the host went away.
        case hostLost(String)
        case failed(String)
    }

    let gameID: String
    let myName: String
    private(set) var role: Role = .host
    private(set) var status: Status = .idle
    /// Host: guests currently connected, in the order they joined.
    private(set) var guests: [MCPeerID] = []
    /// Guest: hosts of this game found nearby.
    private(set) var hosts: [MCPeerID] = []
    /// Guest: why the last join attempt failed, if it did.
    private(set) var joinError: String?

    /// Host: stop letting new guests in (e.g. once the game starts).
    var isLocked = false {
        didSet { if isLocked { advertiser?.stopAdvertisingPeer() } }
    }

    /// Data from a peer (the host hears from guests; guests hear from the host).
    @ObservationIgnored var onData: ((Data, MCPeerID) -> Void)?
    /// Host: a guest connected or left.
    @ObservationIgnored var onGuestsChanged: (() -> Void)?
    /// Host: a guest left (called before `onGuestsChanged`).
    @ObservationIgnored var onGuestLeft: ((MCPeerID) -> Void)?

    @ObservationIgnored private let me: MCPeerID
    @ObservationIgnored private var session: MCSession?
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private var browser: MCNearbyServiceBrowser?
    @ObservationIgnored private var hostPeer: MCPeerID?

    init(gameID: String, name: String) {
        self.gameID = gameID
        self.myName = String(name.prefix(30))
        me = MCPeerID(displayName: myName)
        super.init()
    }

    // MARK: - Host

    func host() {
        stop()
        role = .host
        isLocked = false
        guests = []
        let session = makeSession()
        let advertiser = MCNearbyServiceAdvertiser(peer: me, discoveryInfo: ["game": gameID],
                                                   serviceType: Self.serviceType)
        advertiser.delegate = self
        self.session = session
        self.advertiser = advertiser
        status = .hosting
        advertiser.startAdvertisingPeer()
    }

    // MARK: - Guest

    func browse() {
        stop()
        role = .guest
        hosts = []
        let browser = MCNearbyServiceBrowser(peer: me, serviceType: Self.serviceType)
        browser.delegate = self
        self.browser = browser
        status = .browsing
        browser.startBrowsingForPeers()
    }

    func join(_ host: MCPeerID) {
        guard role == .guest, let browser else { return }
        session?.disconnect()
        let session = makeSession()
        self.session = session
        hostPeer = host
        joinError = nil
        status = .joining(host.displayName)
        browser.invitePeer(host, to: session, withContext: nil, timeout: 20)
    }

    func stop() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session?.disconnect()
        advertiser = nil
        browser = nil
        session = nil
        hostPeer = nil
        status = .idle
    }

    // MARK: - Sending

    func sendToHost(_ data: Data) {
        guard let session, let hostPeer, session.connectedPeers.contains(hostPeer) else { return }
        try? session.send(data, toPeers: [hostPeer], with: .reliable)
    }

    func send(_ data: Data, to peer: MCPeerID) {
        guard let session, session.connectedPeers.contains(peer) else { return }
        try? session.send(data, toPeers: [peer], with: .reliable)
    }

    func sendToAllGuests(_ data: Data) {
        guard let session else { return }
        let targets = guests.filter(session.connectedPeers.contains)
        guard !targets.isEmpty else { return }
        try? session.send(data, toPeers: targets, with: .reliable)
    }

    // MARK: - Internals

    private func makeSession() -> MCSession {
        let session = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        return session
    }

    fileprivate func peerChanged(_ peer: MCPeerID, _ state: MCSessionState, in changed: MCSession) {
        guard changed === session else { return }
        switch role {
        case .host:
            switch state {
            case .connected:
                guard !guests.contains(peer) else { return }
                guests.append(peer)
                onGuestsChanged?()
            case .notConnected:
                guard guests.contains(peer) else { return }
                guests.removeAll { $0 == peer }
                onGuestLeft?(peer)
                onGuestsChanged?()
            default:
                break
            }
        case .guest:
            // Guests may see each other in the session too; only the host matters.
            guard peer == hostPeer else { return }
            switch state {
            case .connected:
                status = .joined(peer.displayName)
                browser?.stopBrowsingForPeers()
            case .notConnected:
                switch status {
                case .joined(let name):
                    status = .hostLost(name)
                case .joining(let name):
                    joinError = "\(name)'s room is full or closed."
                    hostPeer = nil
                    status = .browsing
                default:
                    break
                }
            default:
                break
            }
        }
    }

    fileprivate func received(_ data: Data, from peer: MCPeerID, in session: MCSession) {
        guard session === self.session else { return }
        if role == .guest, peer != hostPeer { return }
        if role == .host, !guests.contains(peer) { return }
        onData?(data, peer)
    }

    fileprivate func invited(by peer: MCPeerID, handler: (Bool, MCSession?) -> Void) {
        guard role == .host, status == .hosting, !isLocked, let session,
              guests.count < Self.maxPlayers - 1 else {
            handler(false, nil)
            return
        }
        handler(true, session)
    }

    fileprivate func found(_ peer: MCPeerID, info: [String: String]?) {
        guard info?["game"] == gameID, !hosts.contains(peer) else { return }
        hosts.append(peer)
    }

    fileprivate func lost(_ peer: MCPeerID) {
        hosts.removeAll { $0 == peer }
    }

    fileprivate func failed(_ error: Error) {
        status = .failed(error.localizedDescription)
    }
}

extension PartyConnection: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in self.peerChanged(peerID, state, in: session) }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in self.received(data, from: peerID, in: session) }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension PartyConnection: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                                withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        Task { @MainActor in self.invited(by: peerID, handler: invitationHandler) }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        Task { @MainActor in self.failed(error) }
    }
}

extension PartyConnection: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in self.found(peerID, info: info) }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor in self.lost(peerID) }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        Task { @MainActor in self.failed(error) }
    }
}
