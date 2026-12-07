import DiskGraphCore
import simd

/// Lays out the pie chart: one concentric ring per directory level, each cell's sweep
/// proportional to its size within its parent.
///
/// Two behaviours here are taken from the reference app rather than invented:
///
/// * The hole radius and the ring width are fixed, so the **disc grows with the depth**
///   actually present instead of a fixed disc being divided into rings. A folder of
///   packages draws one thin donut; a deeply nested folder fills the view.
/// * A package (`.app` and friends) is one cell. Its contents count towards its size but
///   are not subdivided until you look inside — which is why `/Applications` is a single
///   ring even though every bundle is really several levels deep.
///
/// Siblings whose arc would be thinner than the merge threshold collapse into a single
/// gray cell at the end of the parent's range.
public struct SunburstLayout {
    public init() {}

    public func layout(
        tree: FileTree,
        root: NodeID,
        options: GraphOptions,
        viewSize: SIMD2<Float>
    ) -> GraphLayoutResult {
        let total = tree.size(of: root, mode: options.sizeMode)
        let hole = options.holeRadiusFraction
        guard total > 0, viewSize.x.isFinite, viewSize.y.isFinite,
              viewSize.x > 0, viewSize.y > 0,
              options.ringMetrics(visibleLevels: options.graphLevels) != nil
        else {
            return GraphLayoutResult(
                cells: [], root: root, options: options, viewSize: viewSize,
                discRadiusFraction: hole.isFinite ? max(0, hole) : 0)
        }

        let radiusInPoints = Double(min(viewSize.x, viewSize.y)) / 2
        let dateRange = CellPalette.dateRange(of: tree, root: root, mode: options.colorMode)

        // Pass one: angles, colours and the ring index for every drawable cell. Radii come
        // afterwards, because they depend on how deep the graph turned out to be.
        var cells: [CellInstance] = []
        var levels: [Int] = []
        cells.reserveCapacity(4096)
        levels.reserveCapacity(4096)
        var deepestLevel = 0

        var stack: [(node: NodeID, angles: LayoutAngleRange, level: Int)] = [
            (root, LayoutAngleRange(startAngle: options.startAngle), 0)
        ]

        while let frame = stack.popLast() {
            let level = frame.level + 1
            guard level <= options.graphLevels else { continue }

            let parentSize = tree.size(of: frame.node, mode: options.sizeMode)
            guard parentSize > 0 else { continue }

            // The ring can shrink in deeper layouts. Use its largest possible radius
            // in view points so a slice that could fit is kept.
            let ringRadius = Double(options.discRadiusFraction(visibleLevels: level)) * radiusInPoints
            let minSweep = options.mergeThreshold / ringRadius

            let children = tree.sortedChildren(of: frame.node, mode: options.sizeMode)
            var angle = frame.angles.start
            var drawnSize: Int64 = 0
            var mergedSize: Int64 = 0
            var mergedCount = 0

            for child in children {
                let size = tree.size(of: child, mode: options.sizeMode)
                guard size > 0 else { continue }
                let end = frame.angles.boundary(after: drawnSize + size, total: parentSize)
                let startAngle = Float(angle)
                let endAngle = Float(end)

                // Children are largest-first, so once one is too thin every later one is
                // too. Sum the tail into the gray cell and keep going.
                if mergedSize > 0 || end - angle < minSweep || endAngle <= startAngle {
                    mergedSize += size
                    mergedCount += 1
                    continue
                }

                var flags: CellFlags = []
                let isDirectory = tree.isDirectory(child)
                let isPackage = tree.nodeFlags(child).contains(.package)
                if isDirectory { flags.insert(.directory) }
                if isPackage { flags.insert(.package) }

                cells.append(CellInstance(
                    pie: SIMD4(0, 0, startAngle, endAngle),
                    rect: .zero,
                    color: color(
                        tree: tree, node: child, midAngle: Float((angle + end) / 2), level: level,
                        options: options, dateRange: dateRange),
                    pieAlpha: 1,
                    rectAlpha: 0,
                    nodeID: child,
                    flags: flags))
                levels.append(level)
                deepestLevel = max(deepestLevel, level)

                let subdivides = isDirectory && (options.showPackageContents || !isPackage)
                if subdivides, level < options.graphLevels {
                    stack.append((child, LayoutAngleRange(start: angle, end: end), level))
                }
                angle = end
                drawnSize += size
            }

            if mergedSize > 0, Float(frame.angles.end) > Float(angle) {
                cells.append(CellInstance(
                    pie: SIMD4(0, 0, Float(angle), Float(frame.angles.end)),
                    rect: .zero,
                    color: CellPalette.mergedGray,
                    pieAlpha: 1,
                    rectAlpha: 0,
                    nodeID: frame.node,
                    flags: [.merged],
                    mergedCount: mergedCount,
                    mergedSize: mergedSize))
                levels.append(level)
                deepestLevel = max(deepestLevel, level)
            }
        }

        // Pass two: turn ring indices into radii now that the depth is known.
        guard let metrics = options.ringMetrics(visibleLevels: deepestLevel) else {
            return GraphLayoutResult(
                cells: [], root: root, options: options, viewSize: viewSize,
                discRadiusFraction: options.holeRadiusFraction)
        }
        for index in cells.indices {
            let level = Float(levels[index] - 1)
            let inner = metrics.hole + metrics.ringWidth * level
            cells[index].pie.x = inner
            cells[index].pie.y = inner + metrics.ringWidth
        }

        return GraphLayoutResult(
            cells: cells, root: root, options: options, viewSize: viewSize,
            discRadiusFraction: options.discRadiusFraction(visibleLevels: deepestLevel))
    }

    private func color(
        tree: FileTree, node: NodeID, midAngle: Float, level: Int,
        options: GraphOptions, dateRange: (oldest: Int64, newest: Int64)
    ) -> UInt32 {
        switch options.colorMode {
        case .hueWheel:
            return CellPalette.hueWheelColor(midAngle: midAngle, depth: level)
        case .creationDate:
            return CellPalette.dateColor(
                timestamp: tree.creationTime[Int(node)],
                oldest: dateRange.oldest, newest: dateRange.newest)
        case .modificationDate:
            return CellPalette.dateColor(
                timestamp: tree.modificationTime[Int(node)],
                oldest: dateRange.oldest, newest: dateRange.newest)
        }
    }
}
