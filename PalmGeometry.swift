import simd

struct Tree {
    var location: SIMD4<Float>
    var motion: SIMD4<Float>
    var silhouette: SIMD4<Float>
}

final class PalmMesh {
    // Shared edges now need just one position and wind weight, regardless of face orientation.
    var vertices = [SIMD4<Float>]()
    var indices = [UInt16]()
    private var lookup = [SIMD4<Float>: UInt16]()

    func triangle(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, wind: SIMD3<Float>) {
        if simd_length(simd_cross(b - a, c - a)) < 0.000001 { return }
        for (index, pos) in [a, b, c].enumerated() {
            let vertex = SIMD4(pos, wind[index])
            if let existing = lookup[vertex] {
                indices.append(existing)
            } else {
                let next = UInt16(vertices.count)
                lookup[vertex] = next
                vertices.append(vertex)
                indices.append(next)
            }
        }
    }

    func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>,
              wind: SIMD4<Float>) {
        triangle(a, b, c, wind: SIMD3(wind.x, wind.y, wind.z))
        triangle(a, c, d, wind: SIMD3(wind.x, wind.z, wind.w))
    }
}

func makePalm(variant: Int) -> PalmMesh {
    let mesh = PalmMesh()
    let height: Float = [15.9, 18.1, 16.8][variant]
    let lean = SIMD2<Float>([2.15, -1.67, 1.04][variant], [-0.38, 0.75, 0.98][variant])
    let arc = SIMD2<Float>([-0.41, 0.43, 0.51][variant], [0.20, -0.26, 0.24][variant])
    let trunkScale: Float = [0.99, 0.90, 0.76][variant] * 1.10
    let tubeBands = 32
    let tubeSides = 13
    var rings = [[SIMD3<Float>]]()
    for ring in 0...tubeBands {
        let u = Float(ring) / Float(tubeBands)
        let bow = lean * (0.28 * u + 0.72 * u * u) + arc * sin(.pi * u)
        let profile: Float = 0.154 + 0.091 * (1 - u) + 0.104 * pow(1 - u, 7)
        let ridge = 1 + 0.018 * sin(Float(ring) * 2.1)
        let radius = trunkScale * profile * ridge
        let current = (0..<tubeSides).map { side in
            let phi = Float(side) / Float(tubeSides) * 2 * .pi
            return SIMD3<Float>(bow.x + cos(phi) * radius, height * u, bow.y + sin(phi) * radius)
        }
        rings.append(current)
    }
    for band in 0..<tubeBands {
        for side in 0..<tubeSides {
            let neighbor = (side + 1) % tubeSides
            mesh.quad(rings[band][side], rings[band + 1][side],
                      rings[band + 1][neighbor], rings[band][neighbor], wind: .zero)
        }
    }

    let crown = SIMD3<Float>(lean.x, height, lean.y)
    let anchorU = 1 - 0.30 / height
    let anchorBow = lean * (0.28 * anchorU + 0.72 * anchorU * anchorU) + arc * sin(.pi * anchorU)
    let anchor = SIMD3(anchorBow.x, height * anchorU, anchorBow.y)
    // The younger upper fronds rise from the crown and arch outward before the tips droop.
    let poses: [(azimuth: Float, length: Float, rise: Float, fall: Float, span: Float, curl: Float)] = [
        (0.16, 5.94, 1.60, 2.49, 1.30, 0.42),
        (2.76, 6.08, 1.42, 3.36, 1.17, -0.48),
        (4.38, 3.98, 0.44, 5.34, 1.23, -0.30),
        (5.36, 4.84, 0.17, 4.36, 0.94, 0.58),
        (1.42, 5.05, 0.79, 3.72, 1.42, 0.63),
        (0.81, 3.84, 2.39, 2.19, 0.86, 0.27),
        (3.53, 5.02, 0.61, 3.49, 1.13, 0.22),
        (2.18, 3.36, 3.58, 1.80, 0.79, -0.46),
        (5.92, 3.74, 3.46, 1.68, 0.86, 0.29),
        (0.74, 3.73, 2.71, 1.92, 0.78, -0.64),
        (3.82, 3.28, 2.90, 1.67, 0.86, -0.13),
        (5.00, 4.32, 1.14, 3.81, 1.17, 0.51)
    ]
    let vertical = SIMD3<Float>(0, 1, 0)
    for (frond, pose) in poses.enumerated() {
        let f = Float(frond)
        let uniqueness = Float(variant) * 0.81 + f * 1.63
        let heading = pose.azimuth + 0.21 * sin(uniqueness)
        let forward = SIMD3<Float>(cos(heading), 0, sin(heading))
        let lateral = SIMD3<Float>(-sin(heading), 0, cos(heading))
        let length = pose.length * (0.92 + 0.16 * sin(uniqueness + 0.93))
        let rise = pose.rise * (0.87 + 0.22 * cos(uniqueness * 2.1))
        let drop = pose.fall * (0.91 + 0.17 * cos(uniqueness))
        let base = crown + forward * 0.16 + vertical * (0.36 * sin(f * 2.7) + 0.32)

        let joints = 25 + (frond * 3 + variant * 2) % 6
        var spine = [SIMD3<Float>]()
        var ribs = [SIMD3<Float>]()
        var profiles = [(envelope: Float, span: Float, core: Float, wind: Float)]()
        for joint in 0...joints {
            let u = Float(joint) / Float(joints)
            let reach = length * u
            let y = rise * sin(u * 1.90) - drop * pow(u, 2.35)
            let turn = pose.curl * u * u
            // Start the petiole inside the trunk and ease into the original curve above the crown.
            let lift = min(1, u * 6)
            let wind = lift * lift * (3 - 2 * lift)
            let start = anchor + (base - anchor) * wind
            spine.append(start + forward * reach + lateral * turn + vertical * y)
            let twist = 0.20 * sin(uniqueness) + 0.34 * u * sin(uniqueness + 0.9)
            ribs.append(lateral * cos(twist) + vertical * sin(twist))
            let envelope = pow(max(0, sin(.pi * (0.11 + 0.89 * u))), 0.68)
            let span = pose.span * envelope * (1.21 - 0.33 * u)
            let width = 1.10 * max(0.018, span * (0.26 - 0.17 * u))
            // Keep the root inside the trunk and let the stem regain width early in the bend.
            let widthBlend = lift * (2 - lift)
            let core = joint == joints ? 0.002 : 0.032 + (width - 0.032) * widthBlend
            profiles.append((envelope, span, core, wind))
        }

        for joint in 0..<joints {
            let a = spine[joint], b = spine[joint + 1]
            let u = Float(joint) / Float(joints)
            let (envelope, span, bladeCore, wind) = profiles[joint]
            let ribWidth = max(0.018, bladeCore * 0.64)
            let sideA = ribs[joint], sideB = ribs[joint + 1]
            let nextWidth = profiles[joint + 1].core
            let nextWind = profiles[joint + 1].wind
            // Adjacent strips share their edge so the spine has a continuous outline.
            mesh.quad(a - sideA * bladeCore, a + sideA * bladeCore,
                      b + sideB * nextWidth, b - sideB * nextWidth,
                      wind: SIMD4(wind, wind, nextWind, nextWind))
            if u < 0.105 { continue }

            let tangent = simd_normalize(b - a)
            for direction: Float in [-1, 1] {
                if u > 0.66 && cos(uniqueness * 2.20 + Float(joint) * 2.89 + direction) > 0.91 {
                    continue
                }
                let hand = sideA * direction
                let baseWidth = ribWidth * (0.91 + 0.10 * cos(f + direction))
                let root = a + hand * baseWidth - vertical * (0.012 + 0.012 * abs(sin(uniqueness)))
                let tooth = Float(joint)
                let irregularity: Float = 0.82 + 0.25 * sin(uniqueness * 2.94 + tooth * 3.77 + direction) +
                                           0.08 * cos(tooth * 2.27 - direction * 2)
                let reach = span * irregularity
                let flow = (0.48 + 0.46 * u + 0.09 * sin(tooth * 1.19)) * reach
                // Let the leaflets droop under their own weight, even on an ascending frond.
                let riseAlongBlade = max(0, hand.y * reach + tangent.y * flow)
                let lower = (0.66 + 0.22 * cos(uniqueness + direction)) * reach + 0.60 * riseAlongBlade
                let axis = simd_normalize(hand * 0.83 + tangent * 0.59 - vertical * 0.33)
                let flank = simd_normalize(simd_cross(axis, sideA * 0.25 + vertical))
                let fold = simd_normalize(simd_cross(flank, axis))
                var previous = [root - flank * 0.040, root, root + flank * 0.040]
                var previousWind = wind
                // Long blades need more samples along the bend to avoid visible corners up close.
                let segments = reach >= 0.58 ? 6 : 4
                let toothWidth: Float = 0.146 + 0.037 * sin(uniqueness + tooth * 2.80 - direction)
                for segment in 1...segments {
                    let t = Float(segment) / Float(segments)
                    let curve = t * t
                    let outward = reach * (1.10 * t - 0.10 * curve)
                    let ahead = flow * (0.33 * t + 0.67 * curve)
                    let sag = lower * (0.24 * t + 0.76 * curve)
                    let center = root + hand * outward + tangent * ahead - vertical * sag
                    let taper = pow(max(0, 1 - t), 0.82) * (0.62 + 0.69 * sin(.pi * t))
                    let width = toothWidth * envelope * taper
                    let row = [center - flank * width, center + fold * (width * 0.095), center + flank * width]
                    let rowWind = wind + (1 - wind) * t
                    let bladeWind = SIMD4(previousWind, rowWind, rowWind, previousWind)
                    mesh.quad(previous[0], row[0], row[1], previous[1], wind: bladeWind)
                    mesh.quad(previous[1], row[1], row[2], previous[2], wind: bladeWind)
                    previous = row
                    previousWind = rowWind
                }
            }
        }
    }
    return mesh
}
