import Foundation
import LibJPEGTurbo
import Testing

@testable import RsSlide

/// In-memory slide implementing the synchronous face only, so the async face
/// under test is the default forwarding. The smallest layer exceeds the default
/// thumbnail size to keep the thumbnail on the downscale path; the tile at
/// `missing` is unreadable.
private final class StubSlide: Slide {
    let missing: TileCoordinate?

    let mainPath = ""
    let name = "stub"
    let format = ""
    let createTime = Date(timeIntervalSince1970: 0)
    let modifyTime = Date(timeIntervalSince1970: 0)
    let dataSize = 0

    let id = UUID()
    let tierTrait = TierTrait()
    let channelTrait = [ChannelTrait()]
    let tileTrait: TileTrait
    let tile: [UInt8]

    let scanObjective = 40.0
    let scanScale: Double
    let extendedXML = ""

    let layerImageSize: [(w: Int, h: Int)] = [(528, 528)]
    let layerTileSize: [(r: Int, c: Int)] = [(33, 33)]

    lazy var topLayerPixelData = [fetchPixelData(at: 0)]

    init(
        missing: TileCoordinate?, pixelFormat: TileTrait.PixelFormatHint = .rgb,
        scanScale: Double = 0.25
    ) {
        self.missing = missing
        self.scanScale = scanScale
        self.tileTrait = TileTrait(width: 16, height: 16, pixelFormat: pixelFormat)
        self.tile =
            pixelFormat == .gray
            ? tjCompress([UInt8](repeating: 200, count: 16 * 16), TJPF_GRAY, 16, 16)!
            : tjCompress([UInt8](repeating: 200, count: 16 * 16 * 3), TJPF_RGB, 16, 16)!
    }

    func fetchLabelJPEGImage() -> [UInt8]? {
        nil
    }

    func fetchMacroJPEGImage() -> [UInt8]? {
        nil
    }

    func fetchTileRawImage(for coord: TileCoordinate) -> [UInt8]? {
        guard case .valid = validate(coord) else { return nil }
        if let missing, missing.layer == coord.layer, missing.row == coord.row,
            missing.col == coord.col
        {
            return nil
        }
        return tile
    }
}

/// Export tolerates what the source cannot deliver: a missing tile comes out
/// in the background color, and the label / macro images may be absent.
@Suite
struct ExportEdgeCaseTests {
    private static let directory = FileManager.default.temporaryDirectory.appending(
        path: "RsSlideExportEdgeCaseTests")

    private static func outputURL(_ name: String) -> URL {
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        return directory.appending(path: name)
    }

    @Test
    func cropLeavesMissingTileBlank() async throws {
        let s = StubSlide(missing: TileCoordinate(layer: 0, row: 1, col: 1))
        let url = Self.outputURL("missing.jpg")

        try await s.crop(rect: CGRect(x: 0, y: 0, width: 24, height: 24), to: url)

        let decoded = try #require(tjDecompress(Array(try Data(contentsOf: url)), TJPF_RGB))
        #expect((decoded.width, decoded.height) == (24, 24))
        func rgb(_ x: Int, _ y: Int) -> [UInt8] {
            let offset = (y * decoded.width + x) * 3
            return Array(decoded.pixels[offset..<offset + 3])
        }
        #expect(rgb(7, 7).allSatisfy { abs(Int($0) - 200) < 10 })
        #expect(rgb(23, 23).allSatisfy { $0 == 0xFF })
    }

    /// 回归: 灰度切片(荧光)的 ROI 曾因 4:2:0 子采样压不成 JPEG
    @Test
    func cropGrayscaleToJPEG() async throws {
        let s = StubSlide(missing: nil, pixelFormat: .gray)
        let url = Self.outputURL("gray.jpg")

        try await s.crop(rect: CGRect(x: 0, y: 0, width: 24, height: 24), to: url)

        let decoded = try #require(tjDecompress(Array(try Data(contentsOf: url)), TJPF_GRAY))
        #expect((decoded.width, decoded.height) == (24, 24))
        #expect(decoded.pixels.allSatisfy { abs(Int($0) - 200) < 10 })
    }

    @Test
    func convertSkipsMissingTile() async throws {
        let s = StubSlide(missing: TileCoordinate(layer: 0, row: 0, col: 1))
        let url = Self.outputURL("missing.svs")

        try await s.convert(to: url)

        guard case .slide(let builder) = url.slideKind else {
            Issue.record("Exported file is not recognized as a slide")
            return
        }
        let reopened = try #require(builder.makeSlide())
        #expect(reopened.layerTileSize[0] == (r: 33, c: 33))

        let present = try #require(
            reopened.fetchPixelData(
                from: TileCoordinate(layer: 0, row: 0, col: 0),
                to: TileCoordinate(layer: 0, row: 0, col: 0)))
        #expect(present.pixels.allSatisfy { abs(Int($0) - 200) < 10 })

        let absent = try #require(
            reopened.fetchPixelData(
                from: TileCoordinate(layer: 0, row: 0, col: 1),
                to: TileCoordinate(layer: 0, row: 0, col: 1)))
        #expect(absent.pixels.allSatisfy { $0 == 0xFF })
    }

    @Test
    func convertWithoutLabelAndMacro() async throws {
        let s = StubSlide(missing: nil)
        let url = Self.outputURL("stub.svs")

        try await s.convert(to: url)

        guard case .slide(let builder) = url.slideKind else {
            Issue.record("Exported file is not recognized as a slide")
            return
        }
        let reopened = try #require(builder.makeSlide())
        #expect(reopened.layerImageSize.count == 1)
        #expect(reopened.layerImageSize[0] == (w: 528, h: 528))
        #expect(reopened.layerTileSize[0] == (r: 33, c: 33))
        #expect(reopened.fetchLabelJPEGImage() == nil)
        #expect(reopened.fetchMacroJPEGImage() == nil)
    }

    /// 回归: 标定为 0 (未知) 的切片导出时按 1 µm/像素写入
    @Test
    func convertWritesUnitScaleWhenUnknown() async throws {
        let s = StubSlide(missing: nil, scanScale: 0)
        let url = Self.outputURL("zero-scale.svs")

        try await s.convert(to: url)

        guard case .slide(let builder) = url.slideKind else {
            Issue.record("Exported file is not recognized as a slide")
            return
        }
        let reopened = try #require(builder.makeSlide())
        #expect(reopened.scanScale == 1)
    }
}
