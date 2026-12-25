//
//  OceanBackgroundScene.swift
//  StepViewer
//
//  Created by Pavel Dolgopolov on 26.12.2026.
//

import Foundation
import SceneKit
import simd

final class OceanBackgroundScene {

    struct Config {
        var gridWidth: Int = 60 
        var gridDepth: Int = 40 
        var planeWidth: Float = 60 
        var planeDepth: Float = 40 
        var baseAmplitude: Float = 0.6 
        var farAmplitude: Float = 2.4 
        var baseFrequency: Float = 0.18
        var lineAlpha: CGFloat = 0.55
        var seed: UInt64 = 0 
    }

    private var config: Config
    private var phaseOffset: Float = 0
    private var seedValue: UInt64
    private var waveParams: [Wave]

    struct Wave {
        var dir: SIMD2<Float>
        var freq: Float
        var amp: Float
        var speed: Float
        var phase: Float
    }

    private(set) var scene: SCNScene
    private var gridNode: SCNNode?
    private var time: Float = 0

    init(config: Config = Config()) {
        self.config = config
        self.seedValue = config.seed == 0 ? UInt64.random(in: 1...UInt64.max) : config.seed
        self.waveParams = OceanBackgroundScene.makeWaves(seed: seedValue)
        self.scene = SCNScene()
        buildScene()
    }

    // MARK: - Public

private var frameCounter = 0

    func update(deltaTime: Float) {
        time += deltaTime
        frameCounter += 1
        if frameCounter % 2 == 0 { 
            rebuildGeometry()
        }
    }

    // MARK: - Build

    private static func makeWaves(seed: UInt64) -> [Wave] {
        var rng = SplitMix64(seed: seed)
        func rand(_ range: ClosedRange<Float>) -> Float {
            let r = Float(rng.next() % 10000) / 10000.0
            return range.lowerBound + r * (range.upperBound - range.lowerBound)
        }

        var waves: [Wave] = []
 
        let count = 5
        for i in 0..<count {
            let angle = rand(0...(2 * .pi))
            let freq = rand(0.08...0.35) * (1.0 + Float(i) * 0.15)
            let amp = rand(0.3...1.0) / (1.0 + Float(i) * 0.4)
            let speed = rand(0.4...1.2)
            let phase = rand(0...(2 * .pi))
            waves.append(Wave(
                dir: SIMD2<Float>(cos(angle), sin(angle)),
                freq: freq,
                amp: amp,
                speed: speed,
                phase: phase
            ))
        }
        return waves
    }

    private func buildScene() {
        scene.background.contents = NSColor.windowBackgroundColor

        let geometry = makeGridGeometry()
        let node = SCNNode(geometry: geometry)
        node.name = "OceanGrid"
        scene.rootNode.addChildNode(node)
        gridNode = node

let cameraNode = SCNNode()
        cameraNode.name = "MainCamera"
        let camera = SCNCamera()
        camera.fieldOfView = 45
        camera.zNear = 0.1
        camera.zFar = 500
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 14, 26)
        cameraNode.look(at: SCNVector3(0, 0, -2))
        scene.rootNode.addChildNode(cameraNode)

let ambient = SCNLight()
        ambient.type = .ambient
        ambient.color = NSColor(white: 0.8, alpha: 1.0)
        ambient.intensity = 300
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)
    }

    private func makeGridGeometry() -> SCNGeometry {
        let w = config.gridWidth
        let d = config.gridDepth
        let totalVerts = (w + 1) * (d + 1)

        var vertices: [SCNVector3] = []
        vertices.reserveCapacity(totalVerts)

        let halfW = config.planeWidth * 0.5
        let halfD = config.planeDepth * 0.5

        for zi in 0...d {
            let tz = Float(zi) / Float(d)
            let z = -halfD + tz * config.planeDepth
            for xi in 0...w {
                let tx = Float(xi) / Float(w)
                let x = -halfW + tx * config.planeWidth
                let y = heightAt(x: x, z: z, tz: tz, time: time)
                vertices.append(SCNVector3(x, y, z))
            }
        }

var indices: [Int32] = []
        indices.reserveCapacity((w * (d + 1) + d * (w + 1)) * 2)

        for zi in 0...d {
            for xi in 0..<w {
                let a = Int32(zi * (w + 1) + xi)
                let b = a + 1
                indices.append(a); indices.append(b)
            }
        }
        for xi in 0...w {
            for zi in 0..<d {
                let a = Int32(zi * (w + 1) + xi)
                let b = a + Int32(w + 1)
                indices.append(a); indices.append(b)
            }
        }

        let vSource = SCNGeometrySource(vertices: vertices)
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geometry = SCNGeometry(sources: [vSource], elements: [element])

        let material = SCNMaterial()
        material.diffuse.contents = NSColor(red: 0.35, green: 0.62, blue: 0.95, alpha: config.lineAlpha)
        material.emission.contents = NSColor(red: 0.10, green: 0.35, blue: 0.75, alpha: 1.0)
        material.emission.intensity = 0.35
        material.lightingModel = .constant
        material.isDoubleSided = true
        geometry.materials = [material]

        return geometry
    }
    
    private func rebuildGeometry() {
        guard let node = gridNode else { return }
        node.geometry = makeGridGeometry()
    }

private func heightAt(x: Float, z: Float, tz: Float, time: Float) -> Float {
        var y: Float = 0
        for w in waveParams {
            let dot = w.dir.x * x + w.dir.y * z
            let phase = dot * w.freq + w.phase + time * w.speed
            y += sin(phase) * w.amp
        }
 
        let amplitudeScale = config.baseAmplitude + (config.farAmplitude - config.baseAmplitude) * tz
        return y * amplitudeScale
    }
}

private struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}
