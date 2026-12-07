import Testing
@testable import DiskGraphCore
@testable import DiskGraphLayout

@Suite struct LayoutEdgeCaseTests {
    @Test(arguments: [1, 8])
    func sunburstMergesUsingTheRadiusThatFitsInTheView(levels: Int) {
        let tree = flatTree([999, 1])
        var options = logicalOptions
        options.graphLevels = levels
        options.mergeThreshold = 1.5

        let cells = SunburstLayout().layout(
            tree: tree, root: 0, options: options, viewSize: viewSize).cells

        // At a 144.2-point outer radius a one-thousandth turn is about 0.91 points.
        #expect(cells.first { $0.cellFlags.contains(.merged) }?.mergedSize == 1)
    }

    @Test(arguments: [0.0, 1.5])
    func sunburstDoesNotEmitZeroWidthArcs(threshold: Double) {
        let tree = flatTree([1 << 55, 1, 1])
        var options = logicalOptions
        options.mergeThreshold = threshold

        let cells = SunburstLayout().layout(
            tree: tree, root: 0, options: options, viewSize: viewSize).cells

        #expect(cells.map(\.node) == [1])
        #expect(cells.allSatisfy { $0.startAngle.isFinite && $0.endAngle > $0.startAngle })
    }

    @Test(arguments: TreemapStrategy.allCases)
    func treemapRetainsTinyPositiveAreas(strategy: TreemapStrategy) throws {
        let tree = flatTree([1 << 26, 1])
        var options = logicalOptions
        options.mergeThreshold = 0
        options.treemapLayout = strategy

        let cells = TreemapLayout().layout(
            tree: tree, root: 0, options: options, viewSize: viewSize).cells

        let rect = try #require(cells.first { $0.node == 2 }?.rect)
        let expectedArea = 1.0 / 67_108_865
        let area = Double(rect.z) * Double(rect.w)
        #expect(abs(area - expectedArea) < expectedArea * 0.001)
    }

    @Test(arguments: TreemapStrategy.allCases)
    func treemapDoesNotPublishDegenerateRectangles(strategy: TreemapStrategy) {
        let tree = flatTree([1 << 62, 1])
        var options = logicalOptions
        options.treemapLayout = strategy

        let cells = TreemapLayout().layout(
            tree: tree, root: 0, options: options, viewSize: viewSize).cells

        #expect(cells.map(\.node) == [1])
        #expect(cells.allSatisfy { $0.rect.z > 0 && $0.rect.w > 0 })
    }

    @Test(arguments: [TreemapStrategy.spiral, .snakeSpiral])
    func spiralKeepsWindingClockwiseOnItsSecondCircuit(strategy: TreemapStrategy) throws {
        let tree = flatTree([
            1_000_000, 600_000, 360_000, 216_000, 129_600, 77_760, 46_656, 27_994,
            16_796, 10_078, 6_047, 3_628, 2_177, 1_306, 784, 470,
        ])
        var options = logicalOptions
        options.mergeThreshold = 0
        options.treemapLayout = strategy

        let cells = TreemapLayout().layout(
            tree: tree, root: 0, options: options, viewSize: viewSize).cells

        // Nodes 11 through 15 form the bottom strip on the second circuit.
        let bottomStrip = cells.filter { (11 ... 15).contains($0.node) }.map(\.rect)
        try #require(bottomStrip.count == 5)
        #expect(bottomStrip.allSatisfy { $0.y == bottomStrip[0].y })
        for (right, left) in zip(bottomStrip, bottomStrip.dropFirst()) {
            #expect(left.x < right.x)
        }
    }

    @Test(arguments: [Float.nan, Float.infinity])
    func nonFiniteStartAngleFallsBackToThreeOClock(angle: Float) throws {
        let tree = flatTree([1, 1])
        var options = logicalOptions
        options.startAngle = angle
        options.colorMode = .creationDate
        let pie = SunburstLayout().layout(
            tree: tree, root: 0, options: options, viewSize: viewSize)
        let first = try #require(pie.cells.first)
        try #require(first.startAngle.isFinite)
        #expect(first.startAngle == .pi / 2)

        options.colorMode = .hueWheel
        let huePie = SunburstLayout().layout(
            tree: tree, root: 0, options: options, viewSize: viewSize)
        let map = TreemapLayout().layout(
            tree: tree, root: 0, options: options, viewSize: viewSize)
        #expect(huePie.cells.map(\.color) == map.cells.map(\.color))
    }

    @Test func sunburstSkipsRingsWithNoDrawableRadius() {
        let tree = flatTree([1, 1])
        var options = logicalOptions
        options.holeRadiusFraction = 0
        options.ringWidthFraction = 0

        let pie = SunburstLayout().layout(
            tree: tree, root: 0, options: options, viewSize: viewSize)
        #expect(pie.cells.isEmpty)
    }

    @Test(arguments: [GraphType.pieChart, .treeMap])
    func nonFiniteViewportIsNotLaidOut(graphType: GraphType) {
        var options = logicalOptions
        options.graphType = graphType
        let result = GraphLayoutEngine().layout(
            tree: flatTree([4, 1]), root: 0, options: options,
            viewSize: SIMD2(700, .infinity))

        #expect(result.cells.isEmpty)
    }

    @Test(arguments: [GraphType.pieChart, .treeMap])
    func zeroSizeDirectoriesDoNotProduceCells(graphType: GraphType) {
        var options = logicalOptions
        options.graphType = graphType
        let engine = GraphLayoutEngine()

        let empty = engine.layout(tree: flatTree([0]), root: 0, options: options, viewSize: viewSize)
        #expect(empty.cells.isEmpty)
        let mixed = engine.layout(tree: flatTree([4, 0]), root: 0, options: options, viewSize: viewSize)
        #expect(mixed.cells.map(\.node) == [1])
    }

    private var logicalOptions: GraphOptions {
        var options = GraphOptions()
        options.sizeMode = .logical
        return options
    }

    private let viewSize = SIMD2<Float>(700, 800)

    private func flatTree(_ sizes: [Int64]) -> FileTree {
        let flags = [NodeFlags.directory] + sizes.map { $0 == 0 ? .directory : [] }
        let allSizes = [sizes.reduce(0, +)] + sizes
        var storage = FileTreeStorage()
        for (index, flag) in flags.enumerated() {
            let name = "node-\(index)".utf8
            storage.nameOffset.append(UInt32(storage.nameBytes.count))
            storage.nameLength.append(UInt16(name.count))
            storage.nameBytes.append(contentsOf: name)
            storage.parent.append(index == 0 ? -1 : 0)
            storage.firstChild.append(index == 0 ? 1 : -1)
            storage.childCount.append(index == 0 ? UInt32(sizes.count) : 0)
            storage.logicalSize.append(allSizes[index])
            storage.allocatedSize.append(allSizes[index])
            storage.fileCount.append(index == 0 ? Int64(sizes.filter { $0 > 0 }.count)
                                     : flag.contains(.directory) ? 0 : 1)
            storage.creationTime.append(1)
            storage.modificationTime.append(1)
            storage.flags.append(flag.rawValue)
            storage.depth.append(index == 0 ? 0 : 1)
        }
        return FileTree(rootPath: "/fixture", storage: storage, errors: [])
    }
}
