import Observation
import SwiftUI

enum AppTab: Hashable {
    case today
    case garden
}

/// Soil checks for one or more plants, answered one after the other.
struct CareCheckSession: Identifiable {
    let id = UUID()
    let plantIDs: [UUID]
    /// Set when a reminder button already logged the first plant's watering.
    var watering: WateringSession?
}

enum AppSheet: Identifiable {
    case addPlant
    case settings
    case check(CareCheckSession)
    case logCare(UUID)
    case edit(UUID)
    case history(UUID)

    var id: String {
        switch self {
        case .addPlant: "addPlant"
        case .settings: "settings"
        case .check(let session): "check-\(session.id)"
        case .logCare(let id): "logCare-\(id)"
        case .edit(let id): "edit-\(id)"
        case .history(let id): "history-\(id)"
        }
    }

    /// A reminder must not throw away what someone is typing in these.
    fileprivate var holdsUnsavedWork: Bool {
        switch self {
        case .addPlant, .logCare, .edit: true
        case .settings, .check, .history: false
        }
    }
}

struct CareToast: Identifiable {
    let id = UUID()
    let message: String
    let needsAttention: Bool
    let undo: (@MainActor () async throws -> Void)?
}

/// Where the app is. A notification can set this before any view exists, so a tap that
/// launches the app lands in the same place as one that wakes it.
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()

    var tab: AppTab = .today
    var todayPath: [UUID] = []
    var gardenPath: [UUID] = []
    var sheet: AppSheet?
    private(set) var toast: CareToast?
    private var nextSheet: AppSheet?

    func check(_ plantIDs: [UUID]) {
        sheet = .check(CareCheckSession(plantIDs: plantIDs))
    }

    func openPlant(_ id: UUID) {
        sheet = nil
        switch tab {
        case .today: todayPath = [id]
        case .garden: gardenPath = [id]
        }
    }

    /// Opens a sheet for a reminder, after the person finishes any unsaved work.
    func openFromReminder(_ session: CareCheckSession) {
        if sheet?.holdsUnsavedWork == true {
            nextSheet = .check(session)
        } else {
            tab = .today
            todayPath = []
            sheet = .check(session)
        }
    }

    func openPlantFromReminder(_ id: UUID) {
        guard sheet?.holdsUnsavedWork != true else { return }
        tab = .today
        openPlant(id)
    }

    func sheetDismissed() {
        guard sheet == nil, let next = nextSheet else { return }
        nextSheet = nil
        sheet = next
    }

    func show(
        _ message: String, needsAttention: Bool = false, undo: (@MainActor () async throws -> Void)? = nil
    ) {
        toast = CareToast(message: message, needsAttention: needsAttention, undo: undo)
        AccessibilityNotification.Announcement(message).post()
    }

    func dismissToast(_ id: UUID) {
        if toast?.id == id { toast = nil }
    }
}
