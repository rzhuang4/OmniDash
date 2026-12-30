import Foundation
import Combine
import SceneKit
import Metal
import UIKit
import OmniDashCore

/// Native SceneKit Metal 3D cockpit renderer displaying real-time ego vehicle,
/// OSM curved multi-lane road, glowing LDW boundaries, Road Vision tracked actors,
/// and SolarCalculator automatic day/twilight/night lighting.
/// Also provides offscreen `captureSnapshot(size:)` for Drive Video compositing.
final class CockpitSceneController: ObservableObject {
    let scene = SCNScene()
    private let roadContainer = SCNNode()
    private let actorsContainer = SCNNode()
    private let egoNode: SCNNode
    private let sunLight = SCNLight()
    private let ambientLight = SCNLight()
    private var renderer: SCNRenderer?
    private var lastPeriod: SolarPeriod?
    private var scrollOffset: Float = 0
    private var dashNodes: [SCNNode] = []

    init() {
        self.egoNode = ProceduralCarMeshBuilder.buildEgoCar()
        setupEnvironment()
        setupRoadBase(laneCount: 3, curvature: 0.0, ldwStatus: .centered)
        scene.rootNode.addChildNode(roadContainer)
        scene.rootNode.addChildNode(actorsContainer)
        scene.rootNode.addChildNode(egoNode)
        applySolarPeriod(.night)

        if let device = MTLCreateSystemDefaultDevice() {
            let r = SCNRenderer(device: device, options: nil)
            r.scene = scene
            self.renderer = r
        }
    }

    private func setupEnvironment() {
        let cameraNode = SCNNode()
        cameraNode.name = "chase_camera"
        let camera = SCNCamera()
        camera.fieldOfView = 56
        camera.zNear = 0.5
        camera.zFar = 220
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 6.2, 11.5)
        cameraNode.eulerAngles = SCNVector3(-0.34, 0, 0)
        scene.rootNode.addChildNode(cameraNode)

        let sunNode = SCNNode()
        sunLight.type = .directional
        sunLight.intensity = 1100
        sunLight.castsShadow = false
        sunNode.light = sunLight
        sunNode.eulerAngles = SCNVector3(-0.85, 0.55, 0)
        scene.rootNode.addChildNode(sunNode)

        let ambNode = SCNNode()
        ambientLight.type = .ambient
        ambientLight.intensity = 420
        ambNode.light = ambientLight
        scene.rootNode.addChildNode(ambNode)

        scene.fogStartDistance = 42
        scene.fogEndDistance = 145
    }

    func applySolarPeriod(_ period: SolarPeriod) {
        guard lastPeriod != period else { return }
        lastPeriod = period
        switch period {
        case .day:
            scene.background.contents = UIColor(red: 0.78, green: 0.86, blue: 0.94, alpha: 1.0)
            scene.fogColor = UIColor(red: 0.78, green: 0.86, blue: 0.94, alpha: 1.0)
            sunLight.color = UIColor(red: 1.0, green: 0.98, blue: 0.92, alpha: 1.0)
            sunLight.intensity = 1250
            ambientLight.color = UIColor(white: 0.85, alpha: 1.0)
            ambientLight.intensity = 520
        case .twilight:
            scene.background.contents = UIColor(red: 0.16, green: 0.17, blue: 0.28, alpha: 1.0)
            scene.fogColor = UIColor(red: 0.20, green: 0.19, blue: 0.30, alpha: 1.0)
            sunLight.color = UIColor(red: 1.0, green: 0.62, blue: 0.36, alpha: 1.0)
            sunLight.intensity = 700
            ambientLight.color = UIColor(red: 0.45, green: 0.48, blue: 0.65, alpha: 1.0)
            ambientLight.intensity = 350
        case .night:
            scene.background.contents = UIColor(red: 0.04, green: 0.06, blue: 0.11, alpha: 1.0)
            scene.fogColor = UIColor(red: 0.04, green: 0.06, blue: 0.11, alpha: 1.0)
            sunLight.color = UIColor(red: 0.62, green: 0.78, blue: 1.0, alpha: 1.0)
            sunLight.intensity = 500
            ambientLight.color = UIColor(red: 0.24, green: 0.32, blue: 0.46, alpha: 1.0)
            ambientLight.intensity = 360
        }
    }

    func update(with packet: TelemetryPacket, solarPeriod: SolarPeriod) {
        applySolarPeriod(solarPeriod)

        // Smooth ego roll into bends & lane lean
        let targetRoll = Float(-packet.egoRollDeg * .pi / 180.0) * 0.65
        egoNode.eulerAngles.z += (targetRoll - egoNode.eulerAngles.z) * 0.2

        // Update turn signals
        let blinkOn = Int(packet.timestamp * 2.4) % 2 == 0
        updateEmissive(nodeName: "ego_signal_left", intensity: (packet.turnSignal == .left || packet.turnSignal == .hazard) && blinkOn ? 2.6 : 0.08)
        updateEmissive(nodeName: "ego_signal_right", intensity: (packet.turnSignal == .right || packet.turnSignal == .hazard) && blinkOn ? 2.6 : 0.08)

        // Scroll dashed lane markings based on real speed
        let speedMps = Float(packet.speedKmh / 3.6)
        scrollOffset = (scrollOffset + speedMps * 0.06).truncatingRemainder(dividingBy: 8.0)

        setupRoadBase(
            laneCount: packet.roadGeometry.laneCount,
            curvature: Float(packet.roadGeometry.curvature),
            ldwStatus: packet.laneState.departureStatus
        )

        // Rebuild dynamic tracked actors
        actorsContainer.childNodes.forEach { $0.removeFromParentNode() }
        for obj in packet.objects {
            let isRisk = obj.isCutInRisk || ((obj.ttcSeconds ?? 99.0) <= 2.4)
            let actor = ProceduralCarMeshBuilder.buildActorNode(
                for: obj.objectClass,
                isRisk: isRisk,
                lightColor: obj.trafficLightColor
            )
            // Forward is -Z in SceneKit
            actor.position = SCNVector3(Float(obj.xMeters), 0.0, Float(-obj.zMeters))
            actorsContainer.addChildNode(actor)
        }
    }

    private func setupRoadBase(laneCount: Int, curvature: Float, ldwStatus: LaneDepartureStatus) {
        roadContainer.childNodes.forEach { $0.removeFromParentNode() }
        dashNodes.removeAll()

        let laneWidth: Float = 3.5
        let totalWidth = Float(max(2, min(6, laneCount))) * laneWidth
        let halfW = totalWidth * 0.5
        let segmentCount = 16
        let segLen: Float = 7.5

        let asphaltMat = ProceduralCarMeshBuilder.metallicMaterial(
            color: (lastPeriod == .day) ? UIColor(white: 0.24, alpha: 1.0) : UIColor(red: 0.09, green: 0.12, blue: 0.17, alpha: 1.0),
            metalness: 0.05,
            roughness: 0.90
        )

        let leftEdgeColor: UIColor = (ldwStatus == .leftWarning) ? .systemRed : UIColor(red: 0.18, green: 0.85, blue: 1.0, alpha: 0.9)
        let rightEdgeColor: UIColor = (ldwStatus == .rightWarning) ? .systemRed : UIColor(red: 0.18, green: 0.85, blue: 1.0, alpha: 0.9)
        let leftMat = ProceduralCarMeshBuilder.emissiveMaterial(color: leftEdgeColor, intensity: ldwStatus == .leftWarning ? 2.4 : 0.7)
        let rightMat = ProceduralCarMeshBuilder.emissiveMaterial(color: rightEdgeColor, intensity: ldwStatus == .rightWarning ? 2.4 : 0.7)
        let dashMat = ProceduralCarMeshBuilder.emissiveMaterial(color: UIColor(white: 0.92, alpha: 0.75), intensity: 0.45)

        for i in 0..<segmentCount {
            let z = 12.0 - Float(i) * segLen
            let curveX = curvature * z * z * 0.0018
            let nextZ = 12.0 - Float(i + 1) * segLen
            let nextCurveX = curvature * nextZ * nextZ * 0.0018
            let yaw = atan2(nextCurveX - curveX, nextZ - z)

            let segNode = SCNNode()
            segNode.position = SCNVector3(curveX, 0, z)
            segNode.eulerAngles = SCNVector3(0, yaw, 0)

            let plane = SCNBox(width: CGFloat(totalWidth), height: 0.04, length: CGFloat(segLen + 0.3), chamferRadius: 0)
            plane.materials = [asphaltMat]
            let roadSlab = SCNNode(geometry: plane)
            roadSlab.position = SCNVector3(0, -0.02, 0)
            segNode.addChildNode(roadSlab)

            // Left / right glowing LDW edges
            let edgeGeomL = SCNBox(width: 0.14, height: 0.05, length: CGFloat(segLen + 0.2), chamferRadius: 0)
            edgeGeomL.materials = [leftMat]
            let leftRail = SCNNode(geometry: edgeGeomL)
            leftRail.position = SCNVector3(-halfW + 0.1, 0.01, 0)
            segNode.addChildNode(leftRail)

            let edgeGeomR = SCNBox(width: 0.14, height: 0.05, length: CGFloat(segLen + 0.2), chamferRadius: 0)
            edgeGeomR.materials = [rightMat]
            let rightRail = SCNNode(geometry: edgeGeomR)
            rightRail.position = SCNVector3(halfW - 0.1, 0.01, 0)
            segNode.addChildNode(rightRail)

            // Dashed inner lane dividers
            if laneCount > 1 {
                for l in 1..<laneCount {
                    let laneX = -halfW + Float(l) * laneWidth
                    let dash = SCNBox(width: 0.10, height: 0.05, length: 2.8, chamferRadius: 0)
                    dash.materials = [dashMat]
                    let dn = SCNNode(geometry: dash)
                    dn.position = SCNVector3(laneX, 0.01, scrollOffset - 4.0)
                    segNode.addChildNode(dn)
                    dashNodes.append(dn)
                }
            }

            roadContainer.addChildNode(segNode)
        }
    }

    private func updateEmissive(nodeName: String, intensity: CGFloat) {
        if let mat = egoNode.childNode(withName: nodeName, recursively: true)?.geometry?.firstMaterial {
            mat.emission.intensity = intensity
        }
    }

    /// Captures an offscreen snapshot of the 3D cockpit scene for Drive Video compositing.
    func captureSnapshot(size: CGSize = CGSize(width: 1280, height: 720)) -> UIImage? {
        guard let renderer else { return nil }
        renderer.pointOfView = scene.rootNode.childNode(withName: "chase_camera", recursively: false)
        return renderer.snapshot(atTime: CACurrentMediaTime(), with: size, antialiasingMode: .multisampling2X)
    }
}
