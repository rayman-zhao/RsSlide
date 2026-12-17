import Foundation
import FoundationNetworking
import LibJPEGTurbo
import RsFoundation
import Testing

@testable import RsSlide

struct RemoteSlide: CustomTestStringConvertible {
    let name: String
    let id: UUID
    let token: CloudToken

    var testDescription: String { name }
}

/// 令牌留空, 填入有效令牌后各用例才能通过(令牌约 24 小时失效, 过期后在取数处失败属预期)。
let remoteSlides = [
    // 荧光切片
    RemoteSlide(
        name: "bmp-qptiff",
        id: UUID(uuidString: "FF28F0E6-2A37-4625-B400-76281B106741")!,
        token: CloudToken(
            url: "https://med2.motic.com",
            appId: "common",
            token: "",
            se: 1_797_578_025_147,
            addits: ["userId": "6CFD2634-E04A-4B6E-8670-0F0C256726AD"],
            digest: "sha256"
        )
    ),
    // 明场切片
    RemoteSlide(
        name: "slide2",
        id: UUID(uuidString: "d0792729-ba22-67b4-90f0-a4b888888888")!,
        token: CloudToken(
            url: "https://med2.motic.com",
            appId: "common",
            token: "",
            se: 1_797_578_157_241,
            addits: ["userId": "6CFD2634-E04A-4B6E-8670-0F0C256726AD"],
            digest: "sha256"
        )
    ),
]

/// 远程切片联调, 访问真实服务端。
@Suite
struct CloudSlideTests {
    private func open(_ slide: RemoteSlide) async throws -> Slide {
        try #require(await SlideFactory(slideId: slide.id, token: slide.token).makeSlideAsync())
    }

    private static func outputURL(_ name: String) -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "RsSlideCloudTests", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        return directory.appending(path: name)
    }

    @Test(arguments: remoteSlides)
    func metadata(slide remote: RemoteSlide) async throws {
        let slide = try await open(remote)

        print("[\(remote.name)] name \(slide.name) format \(slide.format) size \(slide.dataSize)")
        print("[\(remote.name)] modified \(slide.modifyTime) channels \(slide.channelTrait.count)")
        print("[\(remote.name)] objective \(slide.scanObjective) mpp \(slide.scanScale)")
        print("[\(remote.name)] tile \(slide.tileTrait)")
        print("[\(remote.name)] layers \(slide.layerImageSize)")
        print("[\(remote.name)] tiles \(slide.layerTileSize)")

        #expect(slide.layerImageSize.count > 1)
        #expect(slide.layerTileSize.count == slide.layerImageSize.count)
        #expect(slide.scanScale > 0)
        let tileSize = slide.tileTrait.size
        #expect(tileSize.w > 0 && tileSize.h > 0)
        for (layer, size) in slide.layerImageSize.enumerated() {
            let grid = slide.layerTileSize[layer]
            #expect(grid.r == (size.h + tileSize.h - 1) / tileSize.h)
            #expect(grid.c == (size.w + tileSize.w - 1) / tileSize.w)
        }
    }

    @Test(arguments: remoteSlides)
    func preview(slide remote: RemoteSlide) async throws {
        let factory = SlideFactory(slideId: remote.id, token: remote.token)
        // 远程来源没有同步构造路径
        #expect(factory.makePreview() == nil)

        let preview = try #require(await factory.makePreviewAsync())
        // 预览的文件级属性应与切片一致
        let slide = try await open(remote)
        #expect(preview.name == slide.name)
        #expect(preview.format == slide.format)
        #expect(preview.dataSize == slide.dataSize)
        #expect(preview.modifyTime == slide.modifyTime)
        #expect(Data(preview.fetchMacroJPEGImage() ?? []).isJPEG)
    }

    @Test(arguments: remoteSlides)
    func tiles(slide: RemoteSlide) async throws {
        let slide = try await open(slide)

        let (tileWidth, tileHeight) = (slide.tileTrait.size.w, slide.tileTrait.size.h)
        let grid = slide.layerTileSize[0]
        let top = slide.layerTileSize.count - 1
        // 服务器对不满一块的瓦片按实际尺寸裁边, 这里只断言取回的是不超过整块的 JPEG
        let coords = [
            TileCoordinate(layer: 0, row: 0, col: 0),
            TileCoordinate(layer: 0, row: grid.r - 1, col: grid.c - 1),
            TileCoordinate(layer: top, row: 0, col: 0),
        ]
        for coord in coords {
            let tile = try #require(await slide.fetchTileRawImageAsync(for: coord), "\(coord)")
            let (width, height) = tjDecompressHeader(tile)
            #expect(
                1...tileWidth ~= width && 1...tileHeight ~= height, "\(coord): \(width)x\(height)")
        }
    }

    @Test(arguments: remoteSlides)
    func macroAndThumbnail(slide remote: RemoteSlide) async throws {
        let slide = try await open(remote)

        let label = try #require(await slide.fetchLabelJPEGImageAsync())
        #expect(Data(label).isJPEG)

        let macro = try #require(await slide.fetchMacroJPEGImageAsync())
        #expect(Data(macro).isJPEG)

        let thumbnail = try #require(await slide.fetchThumbnailJPEGImageAsync())
        #expect(Data(thumbnail).isJPEG)
    }

    @Test(arguments: remoteSlides)
    func cropROI(slide remote: RemoteSlide) async throws {
        let slide = try await open(remote)

        let size = slide.layerImageSize[0]
        let rect = CGRect(x: 0, y: 0, width: min(1024, size.w), height: min(1024, size.h))
        let jpegURL = Self.outputURL("\(remote.name)-roi.jpg")
        try await slide.crop(rect: rect, to: jpegURL)
        let (width, height) = tjDecompressHeader(Array(try Data(contentsOf: jpegURL)))
        #expect(width == Int(rect.width) && height == Int(rect.height))

        let tiffURL = Self.outputURL("\(remote.name)-roi.tif")
        try await slide.crop(rect: rect, to: tiffURL)
    }
}
