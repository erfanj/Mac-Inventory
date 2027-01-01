import InventoryCore
import Observation

/// Asks the disk something about each of several places, and has the answers as they come.
///
/// A server that doesn't answer doesn't keep the others waiting, and isn't asked again until it has answered.
@MainActor @Observable
final class Inquiry<Place: Hashable & Sendable, Answer: Sendable> {
    private var places: [Place] = []
    private var known: [Place: Answer] = [:]
    @ObservationIgnored private var unanswered: Set<Place> = []
    /// Places that may have changed since they were asked about.
    @ObservationIgnored private var outdated: Set<Place> = []
    @ObservationIgnored private let question: @Sendable (Place) -> Answer?

    /// - Parameter question: Can take as long as it wants. Nil if there's nothing at that place.
    init(_ question: @escaping @Sendable (Place) -> Answer?) { self.question = question }

    /// What's known by now, in the order of the places.
    var answers: [Answer] { places.compactMap { known[$0] } }

    func ask(about places: [Place]) {
        self.places = places
        known = known.filter { places.contains($0.key) }
        for place in places { ask(about: place) }
    }

    private func ask(about place: Place) {
        guard unanswered.insert(place).inserted else {
            outdated.insert(place)
            return
        }
        Task {
            known[place] = await inBackground { [question] in question(place) }
            unanswered.remove(place)
            if outdated.remove(place) != nil { ask(about: place) }
        }
    }
}
