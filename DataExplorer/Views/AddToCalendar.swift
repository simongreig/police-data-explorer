import SwiftUI
import EventKit
import EventKitUI

/// What gets put on the calendar.
struct CalendarDraft: Identifiable {
    let id = UUID()
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var location: String?
    var notes: String?
}

/// Apple's own "New Event" sheet, pre-filled. The user reviews it and taps Add, so the app
/// never reads the calendar. Since iOS 17 this sheet runs out of process and needs no permission prompt.
struct AddToCalendarSheet: UIViewControllerRepresentable {
    let draft: CalendarDraft
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: { dismiss() }) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = draft.title
        event.startDate = draft.start
        event.endDate = draft.end
        event.isAllDay = draft.allDay
        event.location = draft.location
        event.notes = draft.notes
        event.calendar = store.defaultCalendarForNewEvents
        let vc = EKEventEditViewController()
        vc.eventStore = store
        vc.event = event
        vc.editViewDelegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: EKEventEditViewController, context: Context) {}

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let dismiss: () -> Void
        init(dismiss: @escaping () -> Void) { self.dismiss = dismiss }
        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            dismiss()
        }
    }
}

extension CalendarDraft {
    /// Build a draft from a neighbourhood event. Nil when the event has no usable start date.
    init?(_ e: PoliceEvent, force: String? = nil) {
        guard let start = Fmt.ukDate(e.startDate) else { return nil }
        let dateOnly = (e.startDate ?? "").count <= 10
        var end = Fmt.ukDate(e.endDate) ?? start.addingTimeInterval(dateOnly ? 86_400 : 3_600)
        if end <= start { end = start.addingTimeInterval(3_600) }
        let desc = Fmt.plain(e.description)
        self.init(
            title: Fmt.plain(e.title).nilIfEmpty ?? "Police event",
            start: start,
            end: end,
            allDay: dateOnly,
            location: Fmt.plain(e.address).nilIfEmpty,
            notes: [desc.nilIfEmpty, "From Police Data Explorer (data.police.uk)."].compactMap { $0 }.joined(separator: "\n\n"))
    }
}
