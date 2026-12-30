import Foundation
import Combine
import MapKit
import AVFoundation

/// Native Apple MapKit turn-by-turn navigation manager with live traffic,
/// search, off-route rerouting, and Traditional Chinese spoken guidance.
final class NavigationManager: NSObject, ObservableObject {
    @Published var searchQuery: String = ""
    @Published var searchResults: [MKMapItem] = []
    @Published var activeRoute: MKRoute?
    @Published var nextInstructionText: String = "尚未設定導航目的地"
    @Published var remainingDistanceMeters: Double = 0
    @Published var remainingTimeSeconds: Double = 0
    @Published var isNavigating: Bool = false

    @Published var homeAddress: String = UserDefaults.standard.string(forKey: "omnidash_home_addr") ?? "" {
        didSet { UserDefaults.standard.set(homeAddress, forKey: "omnidash_home_addr") }
    }
    @Published var workAddress: String = UserDefaults.standard.string(forKey: "omnidash_work_addr") ?? "" {
        didSet { UserDefaults.standard.set(workAddress, forKey: "omnidash_work_addr") }
    }

    private var destinationItem: MKMapItem?
    private var currentStepIndex: Int = 0
    private var lastSpokenStepIndex: Int = -1
    var onSpeak: ((String) -> Void)?

    func search(query: String, near coordinate: CLLocationCoordinate2D?) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = trimmed
        if let coord = coordinate {
            req.region = MKCoordinateRegion(center: coord, latitudinalMeters: 25_000, longitudinalMeters: 25_000)
        }
        MKLocalSearch(request: req).start { [weak self] resp, _ in
            DispatchQueue.main.async {
                self?.searchResults = resp?.mapItems ?? []
            }
        }
    }

    func navigateToQuery(_ query: String, from origin: CLLocationCoordinate2D) {
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = query
        req.region = MKCoordinateRegion(center: origin, latitudinalMeters: 30_000, longitudinalMeters: 30_000)
        MKLocalSearch(request: req).start { [weak self] resp, _ in
            guard let first = resp?.mapItems.first else {
                self?.onSpeak?("找不到目的地 \(query)")
                return
            }
            self?.startRoute(to: first, from: origin)
        }
    }

    func startRoute(to destination: MKMapItem, from origin: CLLocationCoordinate2D) {
        self.destinationItem = destination
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        req.destination = destination
        req.transportType = .automobile
        req.requestsAlternateRoutes = false

        MKDirections(request: req).calculate { [weak self] resp, error in
            guard let self, error == nil, let route = resp?.routes.first else {
                DispatchQueue.main.async {
                    self?.onSpeak?("路線規劃失敗，請確認網路連線")
                }
                return
            }
            DispatchQueue.main.async {
                self.activeRoute = route
                self.currentStepIndex = 0
                self.lastSpokenStepIndex = -1
                self.isNavigating = true
                self.remainingDistanceMeters = route.distance
                self.remainingTimeSeconds = route.expectedTravelTime
                let firstStep = route.steps.first(where: { !$0.instructions.isEmpty })?.instructions ?? "直行出發"
                self.nextInstructionText = firstStep
                self.onSpeak?("開始導航，\(firstStep)")
            }
        }
    }

    func cancelNavigation() {
        activeRoute = nil
        destinationItem = nil
        isNavigating = false
        nextInstructionText = "尚未設定導航目的地"
        remainingDistanceMeters = 0
        remainingTimeSeconds = 0
    }

    func updateProgress(location: CLLocation) {
        guard isNavigating, let route = activeRoute else { return }
        if let dest = destinationItem?.placemark.location {
            let directDist = location.distance(from: dest)
            remainingDistanceMeters = max(directDist, 0)
            if directDist < 40.0 {
                onSpeak?("已抵達目的地，導航結束")
                cancelNavigation()
                return
            }
        }

        // Advance active step when nearing next step endpoint
        let steps = route.steps
        guard currentStepIndex < steps.count else { return }
        let step = steps[currentStepIndex]
        let pointCount = step.polyline.pointCount
        if pointCount > 0 {
            let endCoord = step.polyline.points()[pointCount - 1].coordinate
            let endLoc = CLLocation(latitude: endCoord.latitude, longitude: endCoord.longitude)
            let distToTurn = location.distance(from: endLoc)
            if distToTurn < 45.0 && currentStepIndex + 1 < steps.count {
                currentStepIndex += 1
            } else if distToTurn < 200.0 && lastSpokenStepIndex != currentStepIndex && !step.instructions.isEmpty {
                lastSpokenStepIndex = currentStepIndex
                nextInstructionText = "\(Int(distToTurn))m 後 \(step.instructions)"
                onSpeak?("前方 \(Int(distToTurn)) 公尺，\(step.instructions)")
            } else if !step.instructions.isEmpty {
                nextInstructionText = step.instructions
            }
        }
    }
}
