import AppKit
import Vision

// MARK: - 识别结果

/// 一行识别出来的文字
struct RecognizedLine {
    let text: String
    /// 选区本地坐标（点，左上原点），可直接映射回覆盖层视图
    let rect: CGRect
}

enum TextRecognizerError: LocalizedError {
    case empty
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .empty:
            return "没有识别到文字"
        case .failed(let message):
            return message
        }
    }
}

// MARK: - Vision 文字识别

/// 基于系统 Vision 框架的本地 OCR：不联网、不需要 API key、不需要额外权限。
enum TextRecognizer {
    /// - Parameters:
    ///   - image: 待识别的图（像素）
    ///   - scale: 像素 / 点，用来把识别框换回视图坐标
    static func recognize(in image: CGImage, scale: CGFloat) throws -> [RecognizedLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw TextRecognizerError.failed(error.localizedDescription)
        }

        guard let observations = request.results, !observations.isEmpty else {
            throw TextRecognizerError.empty
        }

        let pixelWidth = CGFloat(image.width)
        let pixelHeight = CGFloat(image.height)

        let lines: [RecognizedLine] = observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }

            // Vision 的 boundingBox 是归一化坐标（左下原点），
            // 先换成像素，再换回视图坐标（左上原点）
            let box = VNImageRectForNormalizedRect(observation.boundingBox,
                                                   Int(pixelWidth), Int(pixelHeight))
            let rect = CGRect(x: box.minX / scale,
                              y: (pixelHeight - box.maxY) / scale,
                              width: box.width / scale,
                              height: box.height / scale)
            return RecognizedLine(text: text, rect: rect)
        }

        guard !lines.isEmpty else { throw TextRecognizerError.empty }

        // Vision 一般已按阅读顺序返回，这里再按 y 稳一次
        return lines.sorted { lhs, rhs in
            if abs(lhs.rect.minY - rhs.rect.minY) > 4 {
                return lhs.rect.minY < rhs.rect.minY
            }
            return lhs.rect.minX < rhs.rect.minX
        }
    }

    /// 把识别结果拼成一段文字（保留换行）
    static func joinedText(_ lines: [RecognizedLine]) -> String {
        lines.map(\.text).joined(separator: "\n")
    }
}
