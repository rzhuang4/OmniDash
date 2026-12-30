import Foundation
import SceneKit
import UIKit
import OmniDashCore

/// Procedurally builds sleek Tesla-style PBR 3D vehicle & road actor meshes with zero external asset downloads.
enum ProceduralCarMeshBuilder {
    static func buildEgoCar() -> SCNNode {
        let root = SCNNode()
        root.name = "ego_car"

        let bodyMat = metallicMaterial(color: UIColor(red: 0.90, green: 0.93, blue: 0.97, alpha: 1.0), metalness: 0.72, roughness: 0.22)
        let glassMat = metallicMaterial(color: UIColor(red: 0.08, green: 0.12, blue: 0.18, alpha: 0.95), metalness: 0.90, roughness: 0.08)
        let wheelMat = metallicMaterial(color: UIColor(white: 0.12, alpha: 1.0), metalness: 0.3, roughness: 0.75)

        // Lower chassis
        let chassis = SCNBox(width: 1.84, height: 0.56, length: 4.45, chamferRadius: 0.18)
        chassis.materials = [bodyMat]
        let chassisNode = SCNNode(geometry: chassis)
        chassisNode.position = SCNVector3(0, 0.56, 0)
        root.addChildNode(chassisNode)

        // Streamlined cabin canopy
        let cabin = SCNBox(width: 1.56, height: 0.52, length: 2.35, chamferRadius: 0.22)
        cabin.materials = [glassMat]
        let cabinNode = SCNNode(geometry: cabin)
        cabinNode.position = SCNVector3(0, 1.00, 0.15)
        root.addChildNode(cabinNode)

        // Roof cap
        let roof = SCNBox(width: 1.44, height: 0.08, length: 1.72, chamferRadius: 0.04)
        roof.materials = [bodyMat]
        let roofNode = SCNNode(geometry: roof)
        roofNode.position = SCNVector3(0, 1.24, 0.18)
        root.addChildNode(roofNode)

        // 4 wheels
        let wheelGeom = SCNCylinder(radius: 0.34, height: 0.24)
        wheelGeom.materials = [wheelMat]
        let wheelPositions: [(Float, Float)] = [(-0.88, -1.35), (0.88, -1.35), (-0.88, 1.35), (0.88, 1.35)]
        for (wx, wz) in wheelPositions {
            let wn = SCNNode(geometry: wheelGeom)
            wn.eulerAngles = SCNVector3(0, 0, Float.pi * 0.5)
            wn.position = SCNVector3(wx, 0.34, wz)
            root.addChildNode(wn)
        }

        // Taillight bar (faces camera at +Z)
        let tailBar = SCNBox(width: 1.62, height: 0.09, length: 0.06, chamferRadius: 0.03)
        tailBar.materials = [emissiveMaterial(color: UIColor(red: 1.0, green: 0.12, blue: 0.15, alpha: 1.0), intensity: 1.4)]
        let tailNode = SCNNode(geometry: tailBar)
        tailNode.name = "ego_taillight"
        tailNode.position = SCNVector3(0, 0.68, 2.22)
        root.addChildNode(tailNode)

        // Headlight beams (-Z forward)
        let headLight = SCNBox(width: 0.42, height: 0.08, length: 0.06, chamferRadius: 0.02)
        headLight.materials = [emissiveMaterial(color: UIColor(red: 0.85, green: 0.96, blue: 1.0, alpha: 1.0), intensity: 1.5)]
        for hx: Float in [-0.60, 0.60] {
            let hl = SCNNode(geometry: headLight)
            hl.position = SCNVector3(hx, 0.62, -2.22)
            root.addChildNode(hl)
        }

        // Turn signals
        let sigGeom = SCNBox(width: 0.28, height: 0.08, length: 0.08, chamferRadius: 0.02)
        let leftSig = SCNNode(geometry: sigGeom.copy() as? SCNGeometry)
        leftSig.name = "ego_signal_left"
        leftSig.geometry?.materials = [emissiveMaterial(color: UIColor(red: 1.0, green: 0.68, blue: 0.08, alpha: 1.0), intensity: 0.1)]
        leftSig.position = SCNVector3(-0.78, 0.68, 2.24)
        root.addChildNode(leftSig)

        let rightSig = SCNNode(geometry: sigGeom.copy() as? SCNGeometry)
        rightSig.name = "ego_signal_right"
        rightSig.geometry?.materials = [emissiveMaterial(color: UIColor(red: 1.0, green: 0.68, blue: 0.08, alpha: 1.0), intensity: 0.1)]
        rightSig.position = SCNVector3(0.78, 0.68, 2.24)
        root.addChildNode(rightSig)

        // Subtle cyan sensor halo under ego car
        let halo = SCNTorus(ringRadius: 2.35, pipeRadius: 0.03)
        halo.materials = [emissiveMaterial(color: UIColor(red: 0.16, green: 0.82, blue: 1.0, alpha: 0.55), intensity: 1.0)]
        let haloNode = SCNNode(geometry: halo)
        haloNode.position = SCNVector3(0, 0.04, 0)
        haloNode.scale = SCNVector3(0.62, 1.0, 1.20)
        root.addChildNode(haloNode)

        return root
    }

    static func buildActorNode(for objectClass: DetectedObjectClass, isRisk: Bool, lightColor: TrafficLightColor) -> SCNNode {
        let root = SCNNode()
        let tint: UIColor
        if isRisk {
            tint = UIColor(red: 1.0, green: 0.25, blue: 0.18, alpha: 1.0)
        } else {
            switch objectClass {
            case .motorcycle: tint = UIColor(red: 1.0, green: 0.72, blue: 0.18, alpha: 1.0)
            case .person: tint = UIColor(red: 0.25, green: 0.92, blue: 0.65, alpha: 1.0)
            case .bicycle: tint = UIColor(red: 0.38, green: 0.85, blue: 1.0, alpha: 1.0)
            case .bus, .truck: tint = UIColor(red: 0.64, green: 0.72, blue: 0.84, alpha: 1.0)
            default: tint = UIColor(red: 0.72, green: 0.78, blue: 0.88, alpha: 1.0)
            }
        }
        let mat = metallicMaterial(color: tint, metalness: 0.45, roughness: 0.42)

        switch objectClass {
        case .car:
            let body = SCNNode(geometry: SCNBox(width: 1.80, height: 0.62, length: 4.20, chamferRadius: 0.16))
            body.geometry?.materials = [mat]
            body.position = SCNVector3(0, 0.56, 0)
            root.addChildNode(body)

            let top = SCNNode(geometry: SCNBox(width: 1.50, height: 0.50, length: 2.15, chamferRadius: 0.20))
            top.geometry?.materials = [metallicMaterial(color: tint.withAlphaComponent(0.92), metalness: 0.75, roughness: 0.20)]
            top.position = SCNVector3(0, 1.02, 0.1)
            root.addChildNode(top)

        case .motorcycle:
            // Distinct Taiwan scooter/motorcycle silhouette with glowing amber beacon for cut-in visibility
            let scooterBody = SCNNode(geometry: SCNBox(width: 0.62, height: 0.62, length: 1.72, chamferRadius: 0.15))
            scooterBody.geometry?.materials = [mat]
            scooterBody.position = SCNVector3(0, 0.55, 0)
            root.addChildNode(scooterBody)

            let rider = SCNNode(geometry: SCNCapsule(capRadius: 0.24, height: 1.10))
            rider.geometry?.materials = [metallicMaterial(color: isRisk ? .systemRed : UIColor(white: 0.28, alpha: 1.0), metalness: 0.2, roughness: 0.7)]
            rider.position = SCNVector3(0, 1.15, 0.1)
            root.addChildNode(rider)

            let ring = SCNNode(geometry: SCNTorus(ringRadius: 0.95, pipeRadius: 0.04))
            ring.geometry?.materials = [emissiveMaterial(color: isRisk ? .red : .systemOrange, intensity: isRisk ? 2.0 : 0.9)]
            ring.position = SCNVector3(0, 0.05, 0)
            root.addChildNode(ring)

        case .bus, .truck:
            let length: CGFloat = objectClass == .bus ? 10.5 : 7.2
            let height: CGFloat = objectClass == .bus ? 2.85 : 2.65
            let hull = SCNNode(geometry: SCNBox(width: 2.40, height: height, length: length, chamferRadius: 0.16))
            hull.geometry?.materials = [mat]
            hull.position = SCNVector3(0, Float(height * 0.5) + 0.28, 0)
            root.addChildNode(hull)

        case .person:
            let body = SCNNode(geometry: SCNCapsule(capRadius: 0.24, height: 1.65))
            body.geometry?.materials = [mat]
            body.position = SCNVector3(0, 0.84, 0)
            root.addChildNode(body)

        case .bicycle:
            let frame = SCNNode(geometry: SCNBox(width: 0.48, height: 0.75, length: 1.65, chamferRadius: 0.10))
            frame.geometry?.materials = [mat]
            frame.position = SCNVector3(0, 0.62, 0)
            root.addChildNode(frame)

            let rider = SCNNode(geometry: SCNCapsule(capRadius: 0.22, height: 1.05))
            rider.geometry?.materials = [mat]
            rider.position = SCNVector3(0, 1.18, 0)
            root.addChildNode(rider)

        case .trafficLight:
            let pole = SCNNode(geometry: SCNCylinder(radius: 0.08, height: 4.8))
            pole.geometry?.materials = [metallicMaterial(color: .darkGray, metalness: 0.6, roughness: 0.5)]
            pole.position = SCNVector3(0, 2.4, 0)
            root.addChildNode(pole)

            let housing = SCNNode(geometry: SCNBox(width: 0.52, height: 1.32, length: 0.42, chamferRadius: 0.08))
            housing.geometry?.materials = [metallicMaterial(color: UIColor(white: 0.12, alpha: 1.0), metalness: 0.3, roughness: 0.6)]
            housing.position = SCNVector3(0, 4.9, 0)
            root.addChildNode(housing)

            let colors: [(Float, UIColor, Bool)] = [
                (5.30, .red, lightColor == .red),
                (4.90, .yellow, lightColor == .yellow),
                (4.50, .green, lightColor == .green)
            ]
            for (ly, col, active) in colors {
                let bulb = SCNNode(geometry: SCNSphere(radius: 0.14))
                bulb.geometry?.materials = [emissiveMaterial(color: col, intensity: active ? 2.8 : 0.12)]
                bulb.position = SCNVector3(0, ly, 0.22)
                root.addChildNode(bulb)
            }

        case .stopSign:
            let pole = SCNNode(geometry: SCNCylinder(radius: 0.06, height: 2.3))
            pole.geometry?.materials = [metallicMaterial(color: .lightGray, metalness: 0.7, roughness: 0.4)]
            pole.position = SCNVector3(0, 1.15, 0)
            root.addChildNode(pole)

            let sign = SCNNode(geometry: SCNBox(width: 0.72, height: 0.72, length: 0.08, chamferRadius: 0.12))
            sign.geometry?.materials = [emissiveMaterial(color: .systemRed, intensity: 0.8)]
            sign.position = SCNVector3(0, 2.35, 0)
            root.addChildNode(sign)
        }

        return root
    }

    static func metallicMaterial(color: UIColor, metalness: CGFloat, roughness: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.metalness.contents = metalness
        m.roughness.contents = roughness
        return m
    }

    static func emissiveMaterial(color: UIColor, intensity: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.emission.contents = color
        m.emission.intensity = intensity
        return m
    }
}
