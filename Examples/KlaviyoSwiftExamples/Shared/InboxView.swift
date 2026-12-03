//
//  InboxView.swift
//  KlaviyoSwiftExamples
//

@_spi(KlaviyoPrivate) import KlaviyoInbox
import KlaviyoSwift
import SwiftUI

// MARK: - InboxModel

/// SETUP NOTE: Drives the sample's Mobile Inbox screen. Mobile Inbox gives your app the messages and their
/// read and archived state; the list, the swipe actions and the detail screen below are this sample's own
/// UI, so build yours however suits your app. The SDK never opens a message's destination: when the user
/// taps one, your app decides where it goes.
///
/// The calls it shows:
/// - `fetchPage`, one page at a time with a cursor, and `fetchUnreadCount`
/// - `setMessageState` for one message, and for every message that matches an `InboxFilter`
/// - `changes`, which also fires for pushes the Notification Service Extension captured
/// - `trackMessageClick`, kept separate from message state
///
/// Every call is `async`, safe from the main thread, and throws `InboxError` on failure.
@MainActor
final class InboxModel: ObservableObject {
    /// Which messages the list shows, as the filters the SDK's queries take.
    enum Mailbox: String, CaseIterable, Identifiable {
        case inbox = "Inbox"
        case unread = "Unread"
        case archived = "Archived"

        var id: String { rawValue }
        var readFilter: InboxReadFilter { self == .unread ? .unread : .all }
        var archiveFilter: InboxArchiveFilter { self == .archived ? .archived : .active }
    }

    @Published var mailbox: Mailbox = .inbox
    @Published private(set) var messages: [InboxMessage] = []
    @Published private(set) var unreadCount = 0
    @Published private(set) var pageCount = 0
    @Published private(set) var hasMore = false
    @Published private(set) var hasLoaded = false
    @Published private(set) var changeSignals = 0
    @Published private(set) var notice: String?
    @Published private(set) var errorMessage: String?
    @Published var pageSize = 20

    private var inbox: MobileInbox { KlaviyoSDK().mobileInbox }
    private var nextCursor: InboxCursor?
    private var latestRead = 0
    private var latestNotice = 0

    /// Reads the unread count and the first page of the current mailbox again.
    ///
    /// The cursor goes first: it belongs to the mailbox that issued it, so "Load more" must not use it
    /// while this read is deciding what the current mailbox's first page is.
    func reload() async {
        nextCursor = nil
        hasMore = false
        latestRead += 1
        let request = latestRead
        do {
            let count = try await inbox.fetchUnreadCount()
            let page = try await fetchPage(after: nil)
            // A read that finishes after a newer one began is stale
            guard request == latestRead else { return }
            unreadCount = count
            messages = page.messages
            pageCount = 1
            nextCursor = page.nextCursor
            hasMore = page.nextCursor != nil
            errorMessage = nil
        } catch {
            guard request == latestRead else { return }
            errorMessage = "Couldn't load the inbox: \(error)"
        }
        hasLoaded = true
    }

    /// Reads the page after the ones loaded, from the cursor the last page returned. Like any read, it
    /// supersedes a read still in flight.
    func loadMore() async {
        guard let cursor = nextCursor else { return }
        latestRead += 1
        let request = latestRead
        do {
            let page = try await fetchPage(after: cursor)
            guard request == latestRead else { return }
            messages += page.messages
            pageCount += 1
            nextCursor = page.nextCursor
            hasMore = page.nextCursor != nil
            errorMessage = nil
        } catch {
            guard request == latestRead else { return }
            errorMessage = "Couldn't load more: \(error)"
        }
    }

    /// One page with the current mailbox's filters. A cursor only continues the query it came from, so the
    /// same filters and page size go with it.
    private func fetchPage(after cursor: InboxCursor?) async throws -> InboxPage {
        try await inbox.fetchPage(
            InboxQuery(
                pageSize: pageSize,
                cursor: cursor,
                readFilter: mailbox.readFilter,
                archiveFilter: mailbox.archiveFilter
            )
        )
    }

    /// Reads again whenever the inbox changes, including from the extension. The signal carries no data
    /// and nothing is replayed, so this starts listening before the first read.
    func observeChanges() async {
        let changes = inbox.changes
        await reload()
        for await _ in changes {
            changeSignals += 1
            await reload()
        }
    }

    /// Read and archived are independent, so each change leaves the other alone.
    func set(_ state: InboxMessageState, for message: InboxMessage) {
        perform {
            let exists = try await self.inbox.setMessageState(state, for: message.id)
            return exists ? nil : "That message is no longer stored"
        }
    }

    /// Marks every unread message that is not archived as read.
    func markAllRead() {
        perform {
            let count = try await self.inbox.setMessageState(.read, matching: .where(read: .unread, archive: .active))
            return "Marked \(count) message(s) read"
        }
    }

    /// Archives every message that is not archived yet, read or unread.
    func archiveAll() {
        perform {
            let count = try await self.inbox.setMessageState(.archived, matching: .where(read: .all, archive: .active))
            return "Archived \(count) message(s)"
        }
    }

    /// Brings back every archived message. The filter has to include archived messages.
    func unarchiveAll() {
        perform {
            let count = try await self.inbox.setMessageState(.unarchived, matching: .where(read: .all, archive: .archived))
            return "Restored \(count) message(s)"
        }
    }

    /// Removes the current company's messages from this device, without resetting the profile.
    func clearAll() {
        perform {
            let count = try await self.inbox.clearAll()
            return "Removed \(count) message(s)"
        }
    }

    /// The user opened `message`: record the click, then mark it read. A click never changes message
    /// state, so the two are separate calls.
    func open(_ message: InboxMessage) {
        inbox.trackMessageClick(message)
        if !message.isRead { set(.read, for: message) }
    }

    /// The user tapped one of the message's buttons.
    func tap(_ action: InboxAction, label: String, on message: InboxMessage) {
        inbox.trackMessageClick(message, action: action)
        show("Click tracked for \"\(label)\"")
    }

    /// Loads the bundled mock server page into the store, so the inbox can be seen without a real server.
    func loadMockServer() {
        perform {
            guard let url = Bundle.main.url(forResource: "inbox-server-page", withExtension: "json"),
                  let json = try? Data(contentsOf: url) else {
                return "Mock server page is not bundled"
            }
            let result = try await self.inbox.refreshFromServer(MockInboxServerClient(pages: [json]))
            return "Loaded \(result.inserted) new, \(result.updated) updated, \(result.skipped) skipped"
        }
    }

    private func perform(_ work: @escaping () async throws -> String?) {
        Task {
            do {
                if let text = try await work() { show(text) }
            } catch {
                show("Failed: \(error)")
            }
            await reload()
        }
    }

    private func show(_ text: String) {
        latestNotice += 1
        let request = latestNotice
        notice = text
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if request == latestNotice { notice = nil }
        }
    }
}

// MARK: - InboxView

struct InboxView: View {
    @StateObject private var model = InboxModel()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var selected: SelectedMessage?
    @State private var showingDeveloper = false

    private struct SelectedMessage: Identifiable {
        let message: InboxMessage
        var id: String { message.id }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Mailbox", selection: $model.mailbox) {
                    ForEach(InboxModel.Mailbox.allCases) { mailbox in
                        Text(label(for: mailbox)).tag(mailbox)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .accessibilityIdentifier("inbox_mailbox_picker")

                List {
                    if let error = model.errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundColor(.red)
                            .accessibilityIdentifier("inbox_error_label")
                    }
                    ForEach(model.messages, id: \.id) { message in
                        InboxMessageRow(message: message, model: model) {
                            model.open(message)
                            selected = SelectedMessage(message: message)
                        }
                    }
                    if model.hasMore {
                        Button("Load more") { Task { await model.loadMore() } }
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("inbox_load_more_button")
                    }
                }
                .listStyle(.plain)
                .overlay { if model.hasLoaded, model.messages.isEmpty, model.errorMessage == nil { emptyState } }
                .refreshable { await model.reload() }
                .accessibilityIdentifier("inbox_screen")
            }
            .navigationTitle("Inbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("inbox_done_button")
                }
                ToolbarItem(placement: .navigationBarTrailing) { moreMenu }
            }
            .overlay(alignment: .bottom) { noticeBanner }
            .animation(.default, value: model.notice)
        }
        .sheet(item: $selected) { InboxDetailView(snapshot: $0.message, model: model) }
        .sheet(isPresented: $showingDeveloper) { InboxDeveloperView(model: model) }
        // Collect the change stream first, then read: see InboxModel.observeChanges
        .task { await model.observeChanges() }
        .task(id: "\(model.mailbox)-\(model.pageSize)") { await model.reload() }
        // A suspended app does not hear changes that happened while it was suspended
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await model.reload() } }
        }
    }

    private func label(for mailbox: InboxModel.Mailbox) -> String {
        mailbox == .unread && model.unreadCount > 0 ? "Unread (\(model.unreadCount))" : mailbox.rawValue
    }

    private var moreMenu: some View {
        Menu {
            Button("Mark all as read", systemImage: "envelope.open") { model.markAllRead() }
                .accessibilityIdentifier("inbox_mark_all_read_button")
            Button("Archive all", systemImage: "archivebox") { model.archiveAll() }
                .accessibilityIdentifier("inbox_archive_all_button")
            Button("Restore archived", systemImage: "tray.and.arrow.up") { model.unarchiveAll() }
                .accessibilityIdentifier("inbox_unarchive_all_button")
            Divider()
            Button("Clear all", systemImage: "trash", role: .destructive) { model.clearAll() }
                .accessibilityIdentifier("inbox_clear_all_button")
            Divider()
            Button("Load mock server", systemImage: "server.rack") { model.loadMockServer() }
                .accessibilityIdentifier("inbox_load_mock_server_button")
            Divider()
            Button("Developer info", systemImage: "wrench.and.screwdriver") { showingDeveloper = true }
                .accessibilityIdentifier("inbox_developer_button")
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityIdentifier("inbox_more_menu")
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: model.mailbox == .archived ? "archivebox" : "tray")
                .font(.system(size: 44))
                .foregroundColor(.secondary)
            Text(model.mailbox == .archived ? "Nothing archived" : "No messages")
                .font(.headline)
            Text("Push notifications from Klaviyo show up here.")
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("inbox_empty_label")
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice = model.notice {
            Text(notice)
                .font(.footnote)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.thinMaterial, in: Capsule())
                .padding(.bottom, 12)
                .transition(.opacity)
                .accessibilityIdentifier("inbox_state_notice")
        }
    }
}

// MARK: - Row

/// One message, laid out the way a mail client shows it: a dot for unread, the title in bold until it is
/// read, a two line preview, and when it was sent. Swipe right to toggle read, left to archive.
private struct InboxMessageRow: View {
    let message: InboxMessage
    @ObservedObject var model: InboxModel
    let onOpen: () -> Void

    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .fill(message.isRead ? Color.clear : Color.accentColor)
                    .frame(width: 10, height: 10)
                    .padding(.top, 6)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(message.content.title)
                            .font(.headline)
                            .fontWeight(message.isRead ? .regular : .bold)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(Self.relative.localizedString(for: message.createdAt ?? message.receivedAt, relativeTo: Date()))
                            .font(.caption)
                            .foregroundColor(message.isRead ? .secondary : .accentColor)
                    }
                    if let preview = message.content.preview {
                        Text(preview)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                    Text(message.source.channel.rawValue)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    if message.isArchived {
                        Label("Archived", systemImage: "archivebox")
                            .font(.caption2)
                            .foregroundColor(.orange)
                    }
                }

                if let url = message.content.imageURL {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.secondary.opacity(0.15)
                    }
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .leading, allowsFullSwipe: true) { toggleRead }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) { toggleArchive }
        .contextMenu {
            toggleRead
            toggleArchive
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inbox_message_\(message.id)")
    }

    private var toggleRead: some View {
        Button {
            model.set(message.isRead ? .unread : .read, for: message)
        } label: {
            Label(
                message.isRead ? "Mark unread" : "Mark read",
                systemImage: message.isRead ? "envelope.badge" : "envelope.open"
            )
        }
        .tint(.blue)
        .accessibilityIdentifier("inbox_read_toggle_\(message.id)")
    }

    private var toggleArchive: some View {
        Button {
            model.set(message.isArchived ? .unarchived : .archived, for: message)
        } label: {
            Label(
                message.isArchived ? "Unarchive" : "Archive",
                systemImage: message.isArchived ? "tray.and.arrow.up" : "archivebox"
            )
        }
        .tint(.orange)
        .accessibilityIdentifier("inbox_archive_toggle_\(message.id)")
    }
}

// MARK: - Detail

/// SETUP NOTE: What your app shows when a message is opened. The SDK hands over the message's content,
/// buttons and destinations, and records clicks when you ask; it never navigates. A real app would route
/// `defaultDestination` and each `action.destination` through its own deep link handling here.
private struct InboxDetailView: View {
    let snapshot: InboxMessage
    @ObservedObject var model: InboxModel
    @Environment(\.dismiss) private var dismiss

    /// The stored copy, so the read and archived state shown here stays current
    private var message: InboxMessage {
        model.messages.first { $0.id == snapshot.id } ?? snapshot
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let url = message.content.imageURL {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    Text(message.content.title)
                        .font(.title2.bold())
                    Text((message.createdAt ?? message.receivedAt).formatted(date: .long, time: .shortened))
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    if let preview = message.content.preview {
                        Text(preview)
                    }

                    ForEach(Array(buttons.enumerated()), id: \.offset) { _, button in
                        Button(button.label) { model.tap(button.action, label: button.label, on: message) }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("inbox_action_\(button.id)")
                    }

                    Text(destinationNote)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.top, 8)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("inbox_detail_done_button")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(message.isArchived ? "Unarchive" : "Archive") {
                        model.set(message.isArchived ? .unarchived : .archived, for: message)
                        dismiss()
                    }
                    .accessibilityIdentifier("inbox_detail_archive_button")
                }
            }
        }
        .accessibilityIdentifier("inbox_detail_screen")
    }

    /// The message's button blocks, in content order.
    private var buttons: [(id: String, label: String, action: InboxAction)] {
        message.content.blocks.compactMap { block in
            guard case let .button(id, label, action) = block else { return nil }
            return (id: id, label: label, action: action)
        }
    }

    private var destinationNote: String {
        let action = message.content.actions.first
        let type = action?.type.rawValue ?? "open_app"
        let target = action?.url?.absoluteString ?? "the app"
        return "Tapping this message leads to \(type) → \(target). The SDK does not navigate; your app does."
    }
}

// MARK: - Developer info

/// The knobs and counters a developer checks while integrating, kept out of the inbox itself.
private struct InboxDeveloperView: View {
    @ObservedObject var model: InboxModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Reads") {
                    Text("\(model.messages.count) message(s) on \(model.pageCount) page(s)")
                        .accessibilityIdentifier("inbox_pages_result")
                    Text("Unread count: \(model.unreadCount)")
                        .accessibilityIdentifier("inbox_unread_badge")
                    Stepper(
                        "Page size: \(model.pageSize)",
                        value: $model.pageSize,
                        in: InboxQuery.minPageSize...InboxQuery.maxPageSize
                    )
                    .accessibilityIdentifier("inbox_page_size_stepper")
                }
                Section("Changes") {
                    Text("Change signals: \(model.changeSignals)")
                        .accessibilityIdentifier("inbox_change_signal_count_text")
                    Text("Counts pushes the Notification Service Extension captured as well as changes made here.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Developer info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("inbox_developer_done_button")
                }
            }
        }
    }
}
