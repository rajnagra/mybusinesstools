import MultipeerConnectivity
import PDFKit
import SwiftUI

struct NearbyChatView: View {
    static let roomKind = "nearby-chat"

    @AppStorage("nearby.name") private var myName = ""
    @State private var room: ChatRoom?
    @State private var confirmLeave = false
    @State private var showPeople = false
    @State private var joining: MCPeerID?
    @State private var code = ""
    @FocusState private var nameFocused: Bool

    private var trimmedName: String { myName.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// In a room (hosting, or let in as a guest).
    private var inRoom: Bool {
        guard let room else { return false }
        if room.isHost { return true }
        switch room.connection.status {
        case .joined: return room.admitted
        case .hostLost: return true
        default: return false
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let room, room.wasRemoved {
                    removed
                } else if let room, inRoom {
                    ChatRoomView(room: room)
                } else if let room {
                    joinList(room)
                } else {
                    startPanel
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(navTitle)
            .navigationBarTitleDisplayMode(inRoom ? .inline : .large)
            .toolbar {
                if let room, inRoom, !room.wasRemoved {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            showPeople = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "person.2.fill")
                                Text("\(room.members.count)").monospacedDigit()
                            }
                        }
                        .accessibilityLabel("People and safety codes")
                        Button("Leave") { confirmLeave = true }
                    }
                }
            }
            .confirmationDialog("Leave the room?", isPresented: $confirmLeave, titleVisibility: .visible) {
                Button(room?.isHost == true ? "Close Room" : "Leave Room", role: .destructive) { leave() }
            } message: {
                Text(room?.isHost == true
                     ? "You're the host. The room closes for everyone and the messages and files are gone."
                     : "Nothing is saved, so you won't see this conversation again.")
            }
            .sheet(isPresented: $showPeople) {
                if let room { ChatPeopleSheet(room: room) }
            }
            .alert("Room Code", isPresented: Binding(get: { joining != nil }, set: { if !$0 { joining = nil } })) {
                TextField("4 digits", text: $code).keyboardType(.numberPad)
                Button("Cancel", role: .cancel) { joining = nil }
                Button("Join") {
                    if let host = joining { room?.join(host, code: code.trimmingCharacters(in: .whitespaces)) }
                    joining = nil
                }
            } message: {
                Text("Ask \(joining?.displayName ?? "the host") for the code shown at the top of their room.")
            }
        }
        .onDisappear { room?.stop() }
        #if DEBUG
        // Testing aid: `-autoChat host` starts a room; `-autoChat join -joinCode 1234` joins the first
        // room found and `-autoMessage text` sends a message once inside.
        .onAppear {
            switch UserDefaults.standard.string(forKey: "autoChat") {
            case "host": startRoom()
            case "join": findRooms()
            default: break
            }
        }
        .onChange(of: room?.connection.hosts.count) { _, count in
            guard let room, (count ?? 0) > 0, let host = room.connection.hosts.first,
                  case .browsing = room.connection.status, room.joinProblem == nil,
                  let code = UserDefaults.standard.string(forKey: "joinCode") else { return }
            room.join(host, code: code)
        }
        .onChange(of: room?.admitted) { _, admitted in
            if admitted == true, let text = UserDefaults.standard.string(forKey: "autoMessage") { room?.send(text) }
        }
        #endif
    }

    private var navTitle: String {
        guard let room, inRoom else { return "Nearby Chat" }
        return room.isHost ? "Your Room" : "\(room.members.first { $0.isHost }?.name ?? "Host")'s Room"
    }

    // MARK: - Start

    private func startRoom() {
        guard !trimmedName.isEmpty else { return }
        nameFocused = false
        let connection = PartyConnection(gameID: Self.roomKind, name: trimmedName)
        connection.host()
        room = ChatRoom(connection: connection)
    }

    private func findRooms() {
        guard !trimmedName.isEmpty else { return }
        nameFocused = false
        let connection = PartyConnection(gameID: Self.roomKind, name: trimmedName)
        connection.browse()
        room = ChatRoom(connection: connection)
    }

    private func leave() {
        room?.stop()
        room = nil
    }

    private var startPanel: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text("Message people in the same room, even with no cell signal or Wi-Fi network. Up to 8 phones.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 12) {
                    TextField("Your name", text: $myName)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.words)
                        .focused($nameFocused)
                        .submitLabel(.done)
                    HStack(spacing: 10) {
                        Button(action: startRoom) {
                            Label("Start a Room", systemImage: "plus.bubble.fill")
                                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        Button(action: findRooms) {
                            Label("Join", systemImage: "person.badge.plus")
                                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered)
                    }
                    .disabled(trimmedName.isEmpty)
                    if trimmedName.isEmpty {
                        Text("Enter your name to start or join a room.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                VStack(alignment: .leading, spacing: 12) {
                    safetyRow("antenna.radiowaves.left.and.right", "Phones connect directly over Bluetooth and Wi-Fi. Nothing goes to a server.")
                    safetyRow("lock.fill", "Every message and file is end-to-end encrypted. Compare safety codes to be sure you're talking to the right phone.")
                    safetyRow("number", "Guests need the host's 4-digit room code to get in.")
                    safetyRow("trash.fill", "Nothing is saved. Messages and files are gone when the room closes.")
                    safetyRow("hand.raised.fill", "Mute or block anyone. Offensive words are hidden automatically.")
                }
                .padding(16)
                .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func safetyRow(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 24)
            Text(text).font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: - Join

    @ViewBuilder
    private func joinList(_ room: ChatRoom) -> some View {
        let connection = room.connection
        ScrollView {
            VStack(spacing: 18) {
                switch connection.status {
                case .browsing:
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Looking for rooms nearby…").foregroundStyle(.secondary)
                    }
                    if let problem = room.joinProblem ?? connection.joinError {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    if connection.hosts.isEmpty {
                        Text("Ask the host to tap Start a Room on their phone.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(connection.hosts, id: \.self) { host in
                                Button {
                                    code = ""
                                    joining = host
                                } label: {
                                    HStack {
                                        Image(systemName: "bubble.left.and.bubble.right.fill").foregroundStyle(.tint)
                                        Text("\(host.displayName)'s room").font(.headline)
                                        Spacer()
                                        Text("Join").fontWeight(.semibold).foregroundStyle(.tint)
                                    }
                                    .padding(14)
                                    .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                case .joining(let name), .joined(let name):
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Joining \(name)'s room securely…")
                    }
                case .failed(let message):
                    VStack(spacing: 6) {
                        Text("Couldn't use Nearby Chat.").font(.headline)
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                        Text("Check that Local Network access is on for My Business Tools in Settings › Privacy & Security › Local Network.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    Button("Try Again") { connection.browse() }.buttonStyle(.borderedProminent)
                default:
                    EmptyView()
                }

                Button("Cancel", role: .cancel) { leave() }
            }
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }

    private var removed: some View {
        VStack(spacing: 14) {
            Image(systemName: "hand.raised.fill").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("You were removed from the room").font(.title3.bold())
            Button("OK") { leave() }.buttonStyle(.borderedProminent)
        }
        .padding(20)
    }
}

// MARK: - Room

struct ChatRoomView: View {
    let room: ChatRoom

    @State private var draft = ""
    @State private var pickFile = false
    @State private var openFile: ChatItem?
    @FocusState private var typing: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(room.visibleItems) { item in
                        row(item).id(item.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: room.visibleItems.last?.id) { _, id in
                if let id { withAnimation { proxy.scrollTo(id, anchor: .bottom) } }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { banner }
        .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
        .sheet(isPresented: $pickFile) {
            FilePickerSheet { name, data in room.sendFile(name: name, data: data) }
        }
        .sheet(item: $openFile) { item in
            if let data = room.files[item.id] { ReceivedFileView(name: item.text, data: data) }
        }
    }

    @ViewBuilder
    private var banner: some View {
        if case .hostLost(let name) = room.connection.status {
            Text("\(name) closed the room. Tap Leave to go back.")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(10)
                .background(.orange)
                .foregroundStyle(.black)
        } else if room.isHost {
            HStack(spacing: 10) {
                Image(systemName: "number.square.fill").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Room code").font(.caption).foregroundStyle(.secondary)
                    Text(room.roomCode).font(.title3.monospacedDigit().bold())
                }
                Spacer()
                Text("Only give it to the\npeople you're meeting.")
                    .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.bar)
        } else if let host = room.members.first(where: \.isHost), let code = room.hostCode, !room.verified.contains(host.id) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.shield.fill").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Safety code with \(host.name)").font(.caption).foregroundStyle(.secondary)
                    Text(code).font(.title3.monospacedDigit().bold())
                }
                Spacer()
                Button("Matches") { room.setVerified(host.id, true) }
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.bar)
        }
    }

    @ViewBuilder
    private func row(_ item: ChatItem) -> some View {
        switch item.kind {
        case .system:
            Text(item.text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.vertical, 4)
        case .message, .file:
            ChatBubble(item: item, room: room) { openFile = item }
        }
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button {
                pickFile = true
            } label: {
                Image(systemName: "paperclip").font(.title3).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Send a scan")
            TextField("Message", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .focused($typing)
                .onChange(of: draft) { _, text in
                    if text.count > ChatRoom.maxLength { draft = String(text.prefix(ChatRoom.maxLength)) }
                }
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 34))
            }
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
        .disabled(isClosed)
    }

    private var isClosed: Bool {
        if case .hostLost = room.connection.status { return true }
        return false
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        room.send(text)
        draft = ""
    }
}

private struct ChatBubble: View {
    let item: ChatItem
    let room: ChatRoom
    let open: () -> Void

    private var isMine: Bool { item.senderID == room.myID }

    var body: some View {
        HStack {
            if isMine { Spacer(minLength: 50) }
            VStack(alignment: isMine ? .trailing : .leading, spacing: 3) {
                if !isMine {
                    Text(item.senderName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                }
                content
                    .contextMenu { menu }
                if !item.reactions.isEmpty { reactions }
                Text(item.date, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
            }
            if !isMine { Spacer(minLength: 50) }
        }
    }

    @ViewBuilder
    private var content: some View {
        if item.kind == .file {
            let available = room.files[item.id] != nil
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(systemName: "doc.richtext.fill").font(.title)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.text).font(.subheadline.weight(.semibold)).lineLimit(2)
                        Text(available
                             ? "PDF · \(ByteCountFormatter.string(fromByteCount: Int64(item.fileSize ?? 0), countStyle: .file))"
                             : "Shared before you joined")
                            .font(.caption)
                            .opacity(0.8)
                    }
                }
                .padding(12)
                .frame(maxWidth: 260, alignment: .leading)
                .background(isMine ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .foregroundStyle(isMine ? .white : .primary)
            }
            .buttonStyle(.plain)
            .disabled(!available)
        } else {
            Text(item.text)
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(isMine ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .foregroundStyle(isMine ? .white : .primary)
        }
    }

    private var reactions: some View {
        HStack(spacing: 4) {
            ForEach(ChatRoom.reactions.filter { item.reactions[$0] != nil }, id: \.self) { emoji in
                let people = item.reactions[emoji] ?? []
                Button {
                    room.react(to: item, with: emoji)
                } label: {
                    Text("\(emoji) \(people.count)")
                        .font(.caption)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(people.contains(room.myID) ? AnyShapeStyle(.tint.opacity(0.3)) : AnyShapeStyle(.fill.tertiary),
                                    in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var menu: some View {
        ControlGroup {
            ForEach(ChatRoom.reactions, id: \.self) { emoji in
                Button(emoji) { room.react(to: item, with: emoji) }
            }
        }
        if item.kind == .message {
            Button {
                UIPasteboard.general.string = item.text
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
        }
        if !isMine {
            Button {
                room.toggleMute(item.senderID)
            } label: {
                Label("Mute \(item.senderName)", systemImage: "speaker.slash")
            }
            Button(role: .destructive) {
                room.block(ChatMember(id: item.senderID, name: item.senderName))
            } label: {
                Label("Block \(item.senderName)", systemImage: "hand.raised")
            }
        }
    }
}

// MARK: - Files

/// Choose one of your scans to send to the room.
private struct FilePickerSheet: View {
    let onPick: (String, Data) -> Void

    @Environment(ScanLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if library.docs.isEmpty {
                    Text("You haven't scanned anything yet. Scans you make in the Scans tab can be sent here.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach(library.docs) { doc in
                        let tooBig = doc.byteCount > ChatRoom.maxFileSize
                        Button {
                            if let data = library.data(doc) { onPick(doc.name, data) }
                            dismiss()
                        } label: {
                            ScanRow(doc: doc)
                        }
                        .buttonStyle(.plain)
                        .disabled(tooBig)
                        .opacity(tooBig ? 0.4 : 1)
                    }
                } footer: {
                    Text("Up to 8 MB. Everyone in the room can open and save it. It's sent encrypted and isn't kept after the room closes.")
                }
            }
            .navigationTitle("Send a Scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

/// A PDF someone sent: read it, save it to Scans or share it.
private struct ReceivedFileView: View {
    let name: String
    let data: Data

    @Environment(ScanLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var saved = false

    var body: some View {
        NavigationStack {
            Group {
                if let document = PDFDocument(data: data) {
                    PDFKitView(document: document).ignoresSafeArea(edges: .bottom)
                } else {
                    ContentUnavailableView("Can't Open This File", systemImage: "doc.questionmark")
                }
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saved ? "Saved" : "Save to Scans") {
                        if library.add(data, name: name) != nil { saved = true }
                    }
                    .disabled(saved)
                }
            }
        }
    }
}

// MARK: - People

struct ChatPeopleSheet: View {
    let room: ChatRoom
    @Environment(\.dismiss) private var dismiss
    @State private var confirmBlock: ChatMember?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(room.members) { member in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: member.isHost ? "crown.fill" : "iphone")
                                    .foregroundStyle(member.isHost ? .yellow : .accentColor)
                                    .frame(width: 24)
                                Text(member.name)
                                if member.id == room.myID {
                                    Text("You").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if member.id != room.myID {
                                    Button(room.muted.contains(member.id) ? "Unmute" : "Mute") {
                                        room.toggleMute(member.id)
                                    }
                                    .buttonStyle(.bordered)
                                    Button("Block", role: .destructive) { confirmBlock = member }
                                        .buttonStyle(.bordered)
                                }
                            }
                            if let code = room.safetyCode(for: member) {
                                safetyCode(code, for: member)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("In the room")
                } footer: {
                    Text(room.isHost
                         ? "Room code \(room.roomCode). Ask each guest to read out the safety code on their phone. If it matches yours, nobody is in between. Block also removes someone from this room."
                         : "If the safety code on the host's phone matches yours, your messages go straight to them with nobody in between. The host passes messages to everyone else in the room.")
                }

                if !room.blocked.isEmpty {
                    Section("Blocked") {
                        ForEach(room.blocked.sorted { $0.value < $1.value }, id: \.key) { id, name in
                            HStack {
                                Text(name)
                                Spacer()
                                Button("Unblock") { room.unblock(id) }.buttonStyle(.bordered)
                            }
                        }
                    }
                }
            }
            .navigationTitle("People")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Block \(confirmBlock?.name ?? "")?", isPresented: Binding(
                get: { confirmBlock != nil }, set: { if !$0 { confirmBlock = nil } }
            ), titleVisibility: .visible) {
                Button("Block", role: .destructive) {
                    if let member = confirmBlock { room.block(member) }
                    confirmBlock = nil
                }
            } message: {
                Text(room.isHost
                     ? "They'll be removed from this room and can't rejoin, and you won't see their messages in any room on this phone."
                     : "You won't see their messages in any room on this phone. You can unblock them here later.")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func safetyCode(_ code: String, for member: ChatMember) -> some View {
        let isVerified = room.verified.contains(member.id)
        return HStack(spacing: 8) {
            Image(systemName: isVerified ? "checkmark.shield.fill" : "shield")
                .foregroundStyle(isVerified ? .green : .secondary)
            Text("Safety code").font(.caption).foregroundStyle(.secondary)
            Text(code).font(.subheadline.monospacedDigit().bold())
            Spacer()
            Button(isVerified ? "Verified" : "Matches") { room.setVerified(member.id, !isVerified) }
                .font(.caption)
                .buttonStyle(.bordered)
                .tint(isVerified ? .green : .accentColor)
        }
        .padding(.leading, 32)
    }
}
