//
//  InboxView.swift
//  KlaviyoSwiftExamples
//

import KlaviyoInbox
import KlaviyoSwift
import SwiftUI

// MARK: - InboxModel

/// SETUP NOTE: Drives the Mobile Inbox validation screen. This is a developer tool for exercising the
/// SDK's Inbox API, not a customer inbox UI: it never opens a message's destination.
///
/// It shows the whole Mobile Inbox surface in one place:
/// - `fetchPage` walked page by page with a cursor, and `fetchUnreadCount`
/// - `setMessageState` for one message, and for every message that matches an `InboxFilter`
/// - `changes`, which also fires for pushes the Notification Service Extension captured
/// - `trackMessageClick`, kept separate from message state
///
/// Every call is `async`, safe from the main thread, and throws `InboxError` on failure.
@MainActor
final class InboxModel: ObservableObject {
    @Published var unreadCount: Int?
    @Published var pages: [[InboxMessage]] = []
    @Published var readFilter: InboxReadFilter = .all
    @Published var archiveFilter: InboxArchiveFilter = .active
    @Published var pageSize = 5
    @Published var changeSignals = 0
    @Published var notice: String?
    @Published var errorMessage: String?

    private var inbox: MobileInbox { KlaviyoSDK().mobileInbox }
    private var latestRead = 0

    /// Reads the unread count and every page again.
    func reload() async {
        latestRead += 1
        let request = latestRead
        do {
            let count = try await inbox.fetchUnreadCount()
            let loaded = try await fetchAllPages()
            // A read that finishes after a newer one began is stale
            guard request == latestRead else { return }
            unreadCount = count
            pages = loaded
            errorMessage = nil
        } catch {
            guard request == latestRead else { return }
            errorMessage = "Failed: \(error)"
        }
    }

    /// Walks `nextCursor` until the last page. Every page uses the same filters, since a cursor only
    /// continues the query it came from.
    private func fetchAllPages() async throws -> [[InboxMessage]] {
        var result: [[InboxMessage]] = []
        var cursor: InboxCursor?
        repeat {
            let page = try await inbox.fetchPage(
                InboxQuery(pageSize: pageSize, cursor: cursor, readFilter: readFilter, archiveFilter: archiveFilter)
            )
            result.append(page.messages)
            cursor = page.nextCursor
        } while cursor != nil && result.count < 100
        return result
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

    func set(_ state: InboxMessageState, for message: InboxMessage) {
        perform {
            let exists = try await self.inbox.setMessageState(state, for: message.id)
            return exists ? "\(state) applied" : "Message \(message.id) is not stored"
        }
    }

    /// Archives every message that is not archived yet, read or unread.
    func archiveAll() {
        perform {
            let count = try await self.inbox.setMessageState(.archived, matching: .where(read: .all, archive: .active))
            return "Archived \(count) message(s)"
        }
    }

    /// Marks every unread message that is not archived as read.
    func markAllRead() {
        perform {
            let count = try await self.inbox.setMessageState(.read, matching: .where(read: .unread, archive: .active))
            return "Marked \(count) message(s) read"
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
        perform { "Removed \(try await self.inbox.clearAll()) message(s)" }
    }

    /// Records a tap on `message` as a Clicked App Inbox Message event. A click never changes message
    /// state, and the SDK never opens the destination: navigation stays with the app.
    func trackClick(_ message: InboxMessage) {
        inbox.trackMessageClick(message)
        let destination = message.defaultDestination
        notice = "Click tracked. Destination: \(destination.type.rawValue) \(destination.url?.absoluteString ?? "")"
    }

    private func perform(_ work: @escaping () async throws -> String) {
        Task {
            do {
                notice = try await work()
            } catch {
                notice = "Failed: \(error)"
            }
            await reload()
        }
    }
}

// MARK: - InboxView

struct InboxView: View {
    @StateObject private var model = InboxModel()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Unread: \(model.unreadCount.map(String.init) ?? "-")")
                        .accessibilityIdentifier("inbox_unread_badge")
                    Text("\(model.pages.joined().count) message(s) on \(model.pages.count) page(s)")
                        .accessibilityIdentifier("inbox_pages_result")
                    Text("Change signals: \(model.changeSignals)")
                        .font(.caption)
                        .accessibilityIdentifier("inbox_change_signal_count_text")
                    if let error = model.errorMessage {
                        Text(error).foregroundColor(.red).accessibilityIdentifier("inbox_error_label")
                    }
                    if let notice = model.notice {
                        Text(notice).accessibilityIdentifier("inbox_state_notice")
                    }
                }

                Section("Filters") {
                    Picker("Read", selection: $model.readFilter) {
                        Text("All").tag(InboxReadFilter.all)
                            .accessibilityIdentifier("inbox_read_filter_all")
                        Text("Unread").tag(InboxReadFilter.unread)
                            .accessibilityIdentifier("inbox_read_filter_unread")
                        Text("Read").tag(InboxReadFilter.read)
                            .accessibilityIdentifier("inbox_read_filter_read")
                    }
                    Picker("Archive", selection: $model.archiveFilter) {
                        Text("Active").tag(InboxArchiveFilter.active)
                            .accessibilityIdentifier("inbox_archive_filter_active")
                        Text("Archived").tag(InboxArchiveFilter.archived)
                            .accessibilityIdentifier("inbox_archive_filter_archived")
                        Text("All").tag(InboxArchiveFilter.all)
                            .accessibilityIdentifier("inbox_archive_filter_all")
                    }
                    Stepper(
                        "Page size: \(model.pageSize)",
                        value: $model.pageSize,
                        in: InboxQuery.minPageSize...InboxQuery.maxPageSize
                    )
                    .accessibilityIdentifier("inbox_page_size_stepper")
                }

                Section("Bulk actions") {
                    HStack {
                        Button("Archive all") { model.archiveAll() }
                            .accessibilityIdentifier("inbox_archive_all_button")
                        Spacer()
                        Button("Read all") { model.markAllRead() }
                            .accessibilityIdentifier("inbox_mark_all_read_button")
                    }
                    HStack {
                        Button("Unarchive all") { model.unarchiveAll() }
                            .accessibilityIdentifier("inbox_unarchive_all_button")
                        Spacer()
                        Button("Clear all", role: .destructive) { model.clearAll() }
                            .accessibilityIdentifier("inbox_clear_all_button")
                    }
                }
                .buttonStyle(.borderless)

                if model.pages.allSatisfy(\.isEmpty), model.errorMessage == nil {
                    Text("No messages. Send a push from Klaviyo, then return to this screen.")
                        .accessibilityIdentifier("inbox_empty_label")
                }

                ForEach(Array(model.pages.enumerated()), id: \.offset) { index, page in
                    Section("Page \(index + 1)") {
                        ForEach(page, id: \.id) { message in
                            InboxMessageRow(message: message, model: model)
                        }
                    }
                    .accessibilityIdentifier("inbox_page_header_\(index)")
                }
            }
            .accessibilityIdentifier("inbox_screen")
            .navigationTitle("Mobile Inbox")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
            .refreshable { await model.reload() }
        }
        // Collect the change stream first, then read: see InboxModel.observeChanges
        .task { await model.observeChanges() }
        .task(id: "\(model.readFilter)-\(model.archiveFilter)-\(model.pageSize)") { await model.reload() }
        // A suspended app does not hear changes that happened while it was suspended
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await model.reload() } }
        }
    }
}

/// One message. Unread is bold and archived is labelled. The buttons are named for the change a tap
/// makes, and "Tap" records a click without touching state, since the two are independent.
private struct InboxMessageRow: View {
    let message: InboxMessage
    @ObservedObject var model: InboxModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(message.title ?? "(no title)")
                .fontWeight(message.isRead ? .regular : .bold)
            if let body = message.body {
                Text(body).font(.subheadline)
            }
            Text(
                message.sentAt.formatted(date: .abbreviated, time: .shortened)
                    + (message.isArchived ? "  ·  archived" : "")
                    + "  ·  \(message.defaultDestination.type.rawValue)"
            )
            .font(.caption)
            .foregroundColor(.secondary)
            HStack {
                Button(message.isRead ? "Mark unread" : "Mark read") {
                    model.set(message.isRead ? .unread : .read, for: message)
                }
                .accessibilityIdentifier("inbox_read_toggle_\(message.id)")
                Button(message.isArchived ? "Unarchive" : "Archive") {
                    model.set(message.isArchived ? .unarchived : .archived, for: message)
                }
                .accessibilityIdentifier("inbox_archive_toggle_\(message.id)")
                Button("Tap") { model.trackClick(message) }
            }
            .buttonStyle(.borderless)
            .font(.footnote)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inbox_message_\(message.id)")
    }
}
