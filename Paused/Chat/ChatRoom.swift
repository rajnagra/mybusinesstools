import CryptoKit
import Foundation
import MultipeerConnectivity
import Observation

struct ChatMember: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var isHost = false
}

struct ChatItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case message, system, file }

    let id: UUID
    let kind: Kind
    let senderID: String
    let senderName: String
    /// The message, or the file name for a file.
    let text: String
    let date: Date
    /// Emoji → IDs of people who reacted with it.
    var reactions: [String: [String]] = [:]
    var fileSize: Int?
}

/// Messages inside the encrypted channel.
enum ChatWire: Codable {
    // Host → guest
    case welcome(history: [ChatItem], members: [ChatMember])
    case members([ChatMember])
    /// A new message, or an existing one with updated reactions.
    case item(ChatItem)
    case file(ChatItem, Data)
    /// The host blocked this guest.
    case removed
    case wrongCode
    // Guest → host
    case join(id: String, name: String, code: String)
    case send(String)
    case react(itemID: UUID, emoji: String)
    case sendFile(name: String, data: Data)
}

/// People this phone has blocked, kept between rooms.
enum ChatBlockList {
    private static let key = "chat.blocked"

    static func load() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    static func save(_ blocked: [String: String]) {
        UserDefaults.standard.set(blocked, forKey: key)
    }

    /// A stable ID for this phone, so blocks still work in later rooms.
    static var deviceID: String {
        if let id = UserDefaults.standard.string(forKey: "chat.deviceID") { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: "chat.deviceID")
        return id
    }
}

/// A chat room for nearby phones. The host relays every message, so guests only ever talk to
/// the host. Each host–guest link has its own end-to-end encryption (`SecureChannel`), guests need
/// the host's room code to get in, and nothing is saved: the room is gone when it closes.
@MainActor
@Observable
final class ChatRoom {
    static let reactions = ["👍", "✅", "❤️", "😂", "❓"]
    static let maxLength = 1000
    static let historyLimit = 300
    static let maxFileSize = 8 * 1024 * 1024

    let connection: PartyConnection
    let myID = ChatBlockList.deviceID
    var isHost: Bool { connection.role == .host }
    /// Host: the 4-digit code guests must enter.
    let roomCode: String = {
        #if DEBUG
        // Testing aid: `-roomCode 1234` fixes the code.
        if let code = UserDefaults.standard.string(forKey: "roomCode") { return code }
        #endif
        return String(format: "%04d", Int.random(in: 0...9999))
    }()

    private(set) var items: [ChatItem] = []
    private(set) var members: [ChatMember] = []
    /// Muted for this room only.
    private(set) var muted: Set<String> = []
    /// Blocked on this phone (ID → name), kept between rooms.
    private(set) var blocked: [String: String] = ChatBlockList.load()
    /// People whose safety code this person has compared and confirmed.
    private(set) var verified: Set<String> = []
    /// File contents by item ID. Memory only.
    private(set) var files: [UUID: Data] = [:]
    /// Guest: the host let this phone in.
    private(set) var admitted = false
    /// Guest: why the last join didn't work.
    private(set) var joinProblem: String?
    /// The host removed this phone from the room.
    private(set) var wasRemoved = false
    /// Host: safety code for each guest (member ID → code).
    private(set) var guestCodes: [String: String] = [:]
    /// Guest: safety code for the link with the host.
    private(set) var hostCode: String?

    @ObservationIgnored private var enteredCode = ""
    @ObservationIgnored private var keys: [MCPeerID: Curve25519.KeyAgreement.PrivateKey] = [:]
    @ObservationIgnored private var channels: [MCPeerID: SecureChannel] = [:]
    @ObservationIgnored private var hostCommitment: Data?
    // Host only
    @ObservationIgnored private var peerIDs: [MCPeerID: String] = [:]
    @ObservationIgnored private var started: Set<MCPeerID> = []
    @ObservationIgnored private var rejected: Set<MCPeerID> = []
    @ObservationIgnored private var lastMessage: [String: Date] = [:]

    init(connection: PartyConnection) {
        self.connection = connection
        connection.onData = { [weak self] data, peer in self?.handle(data, from: peer) }
        if connection.role == .host {
            members = [ChatMember(id: myID, name: connection.myName, isHost: true)]
            items = [system("\(connection.myName) opened the room")]
            connection.onGuestsChanged = { [weak self] in self?.startHandshakes() }
            connection.onGuestLeft = { [weak self] peer in self?.guestLeft(peer) }
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "demoChat") { addDemoChat() }
            #endif
        }
    }

    #if DEBUG
    /// Testing aid: `-demoChat YES` fills a hosted room with a made-up conversation for screenshots.
    private func addDemoChat() {
        let start = Calendar.current.date(bySettingHour: 9, minute: 34, second: 0, of: .now) ?? .now
        func item(_ minute: Double, _ id: String, _ name: String, _ text: String, _ reactions: [String: [String]] = [:], file: Int? = nil) -> ChatItem {
            ChatItem(id: UUID(), kind: file == nil ? .message : .file, senderID: id, senderName: name, text: text,
                     date: start.addingTimeInterval(minute * 60), reactions: reactions, fileSize: file)
        }
        let me = connection.myName
        members += [ChatMember(id: "demo-priya", name: "Priya"), ChatMember(id: "demo-marcus", name: "Marcus")]
        items += [
            system("Priya joined"), system("Marcus joined"),
            item(0, "demo-priya", "Priya", "We're set up at the front table. Wi-Fi is down in the whole building."),
            item(1, myID, me, "No problem, this works without it."),
            item(2, "demo-marcus", "Marcus", "Can you send me the lease before we meet the landlord?"),
            item(3, myID, me, "Lease Agreement.pdf", ["👍": ["demo-marcus"]], file: 412_000),
            item(4, "demo-marcus", "Marcus", "Got it. Rent and parking look right."),
            item(5, "demo-priya", "Priya", "I'll ask about the renewal notice.", ["✅": [myID, "demo-marcus"]]),
            item(6, myID, me, "Great. See you both at 10."),
        ]
        for item in items where item.kind == .file { files[item.id] = Data(count: item.fileSize ?? 0) }
    }
    #endif

    // MARK: - What this phone sees

    var visibleItems: [ChatItem] {
        items.filter { $0.kind == .system || !isHidden($0.senderID) }
    }

    func isHidden(_ id: String) -> Bool { muted.contains(id) || blocked[id] != nil }

    func name(for id: String) -> String {
        members.first { $0.id == id }?.name ?? blocked[id] ?? "Someone"
    }

    /// The safety code to compare with this member, if this phone has a direct link to them.
    func safetyCode(for member: ChatMember) -> String? {
        isHost ? guestCodes[member.id] : (member.isHost ? hostCode : nil)
    }

    // MARK: - Actions

    /// Guest: ask to join a room with its code.
    func join(_ host: MCPeerID, code: String) {
        enteredCode = code
        joinProblem = nil
        resetLink()
        connection.join(host)
    }

    func send(_ text: String) {
        if isHost { post(text, from: myID) } else { toHost(.send(text)) }
    }

    func sendFile(name: String, data: Data) {
        guard data.count <= Self.maxFileSize else { return }
        if isHost { postFile(name, data, from: myID) } else { toHost(.sendFile(name: name, data: data)) }
    }

    func react(to item: ChatItem, with emoji: String) {
        if isHost { react(item.id, emoji, from: myID) } else { toHost(.react(itemID: item.id, emoji: emoji)) }
    }

    func toggleMute(_ id: String) {
        if muted.contains(id) { muted.remove(id) } else { muted.insert(id) }
    }

    func setVerified(_ id: String, _ isVerified: Bool) {
        if isVerified { verified.insert(id) } else { verified.remove(id) }
    }

    func block(_ member: ChatMember) {
        guard member.id != myID else { return }
        blocked[member.id] = member.name
        ChatBlockList.save(blocked)
        if isHost, let peer = peerIDs.first(where: { $0.value == member.id })?.key {
            remove(peer, id: member.id, name: member.name)
        }
    }

    func unblock(_ id: String) {
        blocked[id] = nil
        ChatBlockList.save(blocked)
    }

    func stop() {
        connection.stop()
        files = [:]
    }

    // MARK: - Handshake

    private func resetLink() {
        keys = [:]
        channels = [:]
        hostCommitment = nil
        hostCode = nil
        admitted = false
    }

    /// Host: start the key exchange with every newly connected guest.
    private func startHandshakes() {
        for peer in connection.guests where !started.contains(peer) {
            started.insert(peer)
            let key = Curve25519.KeyAgreement.PrivateKey()
            keys[peer] = key
            sendRaw(.commit(SecureChannel.commitment(to: key.publicKey.rawRepresentation)), to: peer)
        }
    }

    private func handle(_ data: Data, from peer: MCPeerID) {
        guard let envelope = try? PropertyListDecoder().decode(ChatEnvelope.self, from: data) else { return }
        switch envelope {
        case .commit(let commitment):
            guard !isHost, channels[peer] == nil else { return }
            hostCommitment = commitment
            let key = Curve25519.KeyAgreement.PrivateKey()
            keys[peer] = key
            sendRaw(.guestKey(key.publicKey.rawRepresentation), to: peer)
        case .guestKey(let guestKey):
            guard isHost, channels[peer] == nil, !rejected.contains(peer), let key = keys[peer],
                  let channel = SecureChannel(mine: key, hostKey: key.publicKey.rawRepresentation, guestKey: guestKey)
            else { return }
            channels[peer] = channel
            sendRaw(.hostKey(key.publicKey.rawRepresentation), to: peer)
        case .hostKey(let hostKey):
            guard !isHost, channels[peer] == nil, let key = keys[peer], let commitment = hostCommitment else { return }
            guard SecureChannel.commitment(to: hostKey) == commitment,
                  let channel = SecureChannel(mine: key, hostKey: hostKey, guestKey: key.publicKey.rawRepresentation) else {
                joinProblem = "The secure connection couldn't be set up. Try again."
                connection.browse()
                return
            }
            channels[peer] = channel
            hostCode = channel.safetyCode
            toHost(.join(id: myID, name: connection.myName, code: enteredCode))
        case .sealed(let sealed):
            guard let channel = channels[peer], let plain = channel.open(sealed),
                  let message = try? PropertyListDecoder().decode(ChatWire.self, from: plain) else { return }
            if isHost { hostReceived(message, from: peer) } else { guestReceived(message) }
        }
    }

    // MARK: - Host

    private func hostReceived(_ message: ChatWire, from peer: MCPeerID) {
        if case .join(let id, let name, let code) = message {
            join(from: peer, id: id, name: name, code: code)
            return
        }
        guard let id = peerIDs[peer] else { return }
        switch message {
        case .send(let text): post(text, from: id)
        case .react(let itemID, let emoji): react(itemID, emoji, from: id)
        case .sendFile(let name, let data): postFile(name, data, from: id)
        default: break
        }
    }

    private func join(from peer: MCPeerID, id: String, name: String, code: String) {
        guard peerIDs[peer] == nil, id != myID, !rejected.contains(peer) else { return }
        if blocked[id] != nil {
            send(.removed, to: peer)
            rejected.insert(peer)
            return
        }
        guard code == roomCode else {
            // One try per connection: the guest has to reconnect to try again.
            send(.wrongCode, to: peer)
            rejected.insert(peer)
            append(system("Someone nearby tried to join with the wrong room code"))
            return
        }
        let clean = ChatFilter.clean(String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)))
        let display = clean.isEmpty ? peer.displayName : clean
        peerIDs[peer] = id
        guestCodes[id] = channels[peer]?.safetyCode
        members.removeAll { $0.id == id }
        members.append(ChatMember(id: id, name: display))
        send(.welcome(history: items, members: members), to: peer)
        broadcast(.members(members))
        append(system("\(display) joined"))
    }

    private func guestLeft(_ peer: MCPeerID) {
        started.remove(peer)
        rejected.remove(peer)
        keys[peer] = nil
        channels[peer] = nil
        guard let id = peerIDs.removeValue(forKey: peer) else { return }
        let name = name(for: id)
        members.removeAll { $0.id == id }
        guestCodes[id] = nil
        broadcast(.members(members))
        append(system("\(name) left"))
    }

    private func remove(_ peer: MCPeerID, id: String, name: String) {
        send(.removed, to: peer)
        rejected.insert(peer)
        peerIDs[peer] = nil
        members.removeAll { $0.id == id }
        broadcast(.members(members))
        append(system("\(name) was removed"))
    }

    private func allowed(_ id: String) -> Bool {
        // At most two messages a second from anyone.
        let now = Date()
        if let last = lastMessage[id], now.timeIntervalSince(last) < 0.5 { return false }
        lastMessage[id] = now
        return true
    }

    private func post(_ text: String, from id: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, allowed(id) else { return }
        let clean = ChatFilter.clean(String(trimmed.prefix(Self.maxLength)))
        append(ChatItem(id: UUID(), kind: .message, senderID: id, senderName: name(for: id), text: clean, date: Date()))
    }

    private func postFile(_ fileName: String, _ data: Data, from id: String) {
        // PDFs only, so a file can't be anything that runs.
        guard data.count <= Self.maxFileSize, data.starts(with: Data("%PDF".utf8)), allowed(id) else { return }
        var title = ChatFilter.clean(String(fileName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)))
        if title.isEmpty { title = "Document" }
        let item = ChatItem(id: UUID(), kind: .file, senderID: id, senderName: name(for: id), text: title,
                            date: Date(), fileSize: data.count)
        files[item.id] = data
        receive(item)
        broadcast(.file(item, data))
    }

    private func react(_ itemID: UUID, _ emoji: String, from id: String) {
        guard Self.reactions.contains(emoji), let i = items.firstIndex(where: { $0.id == itemID }),
              items[i].kind != .system else { return }
        var people = items[i].reactions[emoji] ?? []
        if let j = people.firstIndex(of: id) { people.remove(at: j) } else { people.append(id) }
        items[i].reactions[emoji] = people.isEmpty ? nil : people
        broadcast(.item(items[i]))
    }

    /// Host: add an item here and send it to every guest.
    private func append(_ item: ChatItem) {
        receive(item)
        broadcast(.item(item))
    }

    private func broadcast(_ message: ChatWire) {
        for peer in peerIDs.keys { send(message, to: peer) }
    }

    private func system(_ text: String) -> ChatItem {
        ChatItem(id: UUID(), kind: .system, senderID: "", senderName: "", text: text, date: Date())
    }

    // MARK: - Guest

    private func guestReceived(_ message: ChatWire) {
        switch message {
        case .welcome(let history, let members):
            items = history
            self.members = members
            admitted = true
        case .members(let members):
            self.members = members
        case .item(let item):
            receive(item)
        case .file(let item, let data):
            files[item.id] = data
            receive(item)
        case .removed:
            wasRemoved = true
            stop()
        case .wrongCode:
            joinProblem = "That room code didn't match. Check it with the host and try again."
            resetLink()
            connection.browse()
        default:
            break
        }
    }

    // MARK: - Both

    private func receive(_ item: ChatItem) {
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            items[i] = item
            return
        }
        items.append(item)
        if items.count > Self.historyLimit {
            for old in items.prefix(items.count - Self.historyLimit) { files[old.id] = nil }
            items.removeFirst(items.count - Self.historyLimit)
        }
    }

    private func toHost(_ message: ChatWire) {
        guard let peer = channels.keys.first else { return }
        send(message, to: peer)
    }

    private func send(_ message: ChatWire, to peer: MCPeerID) {
        guard let channel = channels[peer], let plain = try? Self.encoder.encode(message),
              let sealed = channel.seal(plain) else { return }
        sendRaw(.sealed(sealed), to: peer)
    }

    private func sendRaw(_ envelope: ChatEnvelope, to peer: MCPeerID) {
        guard let data = try? Self.encoder.encode(envelope) else { return }
        if isHost { connection.send(data, to: peer) } else { connection.sendToHost(data) }
    }

    /// Binary property lists keep files from growing by a third, as base64 in JSON would.
    private static let encoder: PropertyListEncoder = {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return encoder
    }()
}
