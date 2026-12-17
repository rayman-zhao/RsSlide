import Foundation
import RsFoundation

public struct SlideFactory {
    public let makePreview: () -> SlidePreview?
    public let makeSlide: () -> Slide?

    /// 远程来源只支持这两条异步构造路径 (同步的 makePreview / makeSlide 返回 nil);
    /// 文件来源默认转调同步的那两条。
    public let makePreviewAsync: () async -> SlidePreview?
    public let makeSlideAsync: () async -> Slide?

    init(preview: @escaping () -> SlidePreview?, slide: @escaping () -> Slide?) {
        self.makePreview = preview
        self.makeSlide = slide
        self.makePreviewAsync = { preview() }
        self.makeSlideAsync = { slide() }
    }

    #if MORE_PROVIDERS_AVAILABLE
        public init(slideId: UUID, token: CloudToken) {
            self.makePreview = { nil }
            self.makeSlide = { nil }
            self.makePreviewAsync = { await CloudPreview(slideId: slideId, token: token) }
            self.makeSlideAsync = { await Cloud(slideId: slideId, token: token) }
        }
    #endif
}

public enum SlideKind: Equatable {
    case slide(SlideFactory)
    case metadataFolder
    case genericFolder
    case genericFile
    case notSupported

    public static func == (lhs: SlideKind, rhs: SlideKind) -> Bool {
        switch (lhs, rhs) {
        case (.slide, .slide),
            (.metadataFolder, .metadataFolder),
            (.genericFolder, .genericFolder),
            (.genericFile, .genericFile),
            (.notSupported, notSupported):
            return true
        default:
            return false
        }
    }
}

extension URL {
    /// The slide kind of this URL, detected by extension and directory inspection.
    ///
    /// - Complexity: O(*k*) file-system stat calls, where *k* is the number of candidate children inspected.
    public var slideKind: SlideKind {
        guard self.isFileURL else {
            log.trace("Not support \(self)")
            return .notSupported
        }

        let name = self.lastPathComponent.lowercased()
        if self.hasDirectoryPath {
            #if MORE_PROVIDERS_AVAILABLE
                if let url = reachableChild(named: "1.mds") {
                    log.trace("Found 1.mds in \(url.path)")
                    return .slide(
                        SlideFactory(preview: { MDSPreview(path: url) }, slide: { MDS(path: url) }))
                }
                if let url = reachableChild(named: "1.mdsx") {
                    log.trace("Found 1.mdsx in \(url.path)")
                    return .slide(
                        SlideFactory(
                            preview: { VMSDKPreview(path: url) }, slide: { VMSDK(path: url) }))
                }
            #endif
            if name.hasSuffix(".dsmeta") {
                return .metadataFolder
            }
            // cellSens companion folder (`_X_` beside `X.vsi`) holds the slide's
            // .ets pixel stacks; classify as metadata so folder walks skip it.
            if name.hasPrefix("_"), name.hasSuffix("_"), name.count > 2,
                self.deletingLastPathComponent().reachableChild(
                    named: String(name.dropFirst().dropLast()) + ".vsi") != nil
            {
                return .metadataFolder
            }
            if let url = reachableChild(matching: /(?i)\.dcm$/) {
                log.trace("Found dcm in \(url.path)")
                return .slide(
                    SlideFactory(preview: { DCMPreview(path: url) }, slide: { DCM(path: url) }))
            }

            return .genericFolder
        }

        #if MORE_PROVIDERS_AVAILABLE
            if name.hasSuffix(".mdsx") || name.hasSuffix(".mdss") {
                return .slide(
                    SlideFactory(
                        preview: { VMSDKPreview(path: self) }, slide: { VMSDK(path: self) }))
            }
            if name.hasSuffix(".mds") {
                return .slide(
                    SlideFactory(preview: { MDSPreview(path: self) }, slide: { MDS(path: self) }))
            }
        #endif
        if name.hasSuffix(".ome.tif") || name.hasSuffix(".ome.tiff") {
            return .slide(
                SlideFactory(
                    preview: { OMETIFFPreview(path: self) }, slide: { OMETIFF(path: self) }))
        }
        if name.hasSuffix(".svs") || name.hasSuffix(".tif") || name.hasSuffix(".tiff") {
            return .slide(
                SlideFactory(preview: { SVSPreview(path: self) }, slide: { SVS(path: self) }))
        }
        if name.hasSuffix(".qptiff") {
            return .slide(
                SlideFactory(preview: { QPTIFFPreview(path: self) }, slide: { QPTIFF(path: self) }))
        }
        if name.hasSuffix(".dcm") {
            return .slide(
                SlideFactory(preview: { DCMPreview(path: self) }, slide: { DCM(path: self) }))
        }
        if name.hasSuffix(".csp") {
            return .slide(
                SlideFactory(preview: { CSPPreview(path: self) }, slide: { CSP(path: self) }))
        }
        if name.hasSuffix(".vsi") {
            return .slide(
                SlideFactory(preview: { VSIPreview(path: self) }, slide: { VSI(path: self) }))
        }

        log.trace("Not slide \(self.path)")
        return .genericFile
    }
}
