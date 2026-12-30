//
//  LaTeXOCRTests.swift
//  LaTeXOCRTests
//
//  Created by 颜家俊 on 2024/10/20.
//

import AppKit
import JavaScriptCore
import XCTest
@testable import LaTeXOCR

final class LaTeXOCRTests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testExample() throws {
        // This is an example of a functional test case.
        // Use XCTAssert and related functions to verify your tests produce the correct results.
        // Any test you write for XCTest can be annotated as throws and async.
        // Mark your test throws to produce an unexpected failure when your test encounters an uncaught error.
        // Mark your test async to allow awaiting for asynchronous code to complete. Check the results with assertions afterwards.
    }

    func testPerformanceExample() throws {
        // This is an example of a performance test case.
        self.measure {
            // Put the code you want to measure the time of here.
        }
    }

}

/// 请求体构建测试：只检查发出的 JSON，不发真实网络请求。
final class OCRRequestTests: XCTestCase {

    func testGLMChatRequestDisablesThinkingOnTheWire() throws {
        let body = OCRRequest.makeBody(model: "glm-4.6v", format: "chat", imageBase64: "AAAA", disableThinking: true)
        // 序列化后再解析，确认实际发出的 JSON 里带有 thinking.type = disabled
        let data = try JSONSerialization.data(withJSONObject: body)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let thinking = try XCTUnwrap(json["thinking"] as? [String: Any])
        XCTAssertEqual(thinking["type"] as? String, "disabled")
    }

    func testToggleOffLeavesGLMRequestUnchanged() {
        let body = OCRRequest.makeBody(model: "glm-4.6v", format: "chat", imageBase64: "AAAA", disableThinking: false)
        XCTAssertEqual(Set(body.keys), ["model", "messages"])
    }

    func testOtherModelsAndFormatsGetNoExtraParameters() {
        XCTAssertTrue(OCRRequest.thinkingOffParameters(model: "gpt-5.2", format: "chat").isEmpty)
        XCTAssertTrue(OCRRequest.thinkingOffParameters(model: "gpt-5.4", format: "responses").isEmpty)
        XCTAssertTrue(OCRRequest.thinkingOffParameters(model: "glm-4.6v", format: "responses").isEmpty)
        let body = OCRRequest.makeBody(model: "gpt-5.2", format: "responses", imageBase64: "AAAA", disableThinking: true)
        XCTAssertEqual(Set(body.keys), ["model", "input"])
    }

    func testGLMDetectionIgnoresCaseAndProviderPrefix() {
        XCTAssertFalse(OCRRequest.thinkingOffParameters(model: "GLM-4.6V", format: "chat").isEmpty)
        XCTAssertFalse(OCRRequest.thinkingOffParameters(model: "zhipu/glm-4.6v-flashx", format: "chat").isEmpty)
    }

    func testImageIsSentAsPNGDataURL() throws {
        let chat = OCRRequest.makeBody(model: "glm-4.6v", format: "chat", imageBase64: "AAAA", disableThinking: true)
        let message = try XCTUnwrap((chat["messages"] as? [[String: Any]])?.first)
        let chatImage = try XCTUnwrap((message["content"] as? [[String: Any]])?.last)
        let imageURL = try XCTUnwrap(chatImage["image_url"] as? [String: Any])
        XCTAssertEqual(imageURL["url"] as? String, "data:image/png;base64,AAAA")

        let responses = OCRRequest.makeBody(model: "gpt-5.2", format: "responses", imageBase64: "AAAA", disableThinking: true)
        let input = try XCTUnwrap((responses["input"] as? [[String: Any]])?.first)
        let inputImage = try XCTUnwrap((input["content"] as? [[String: Any]])?.last)
        XCTAssertEqual(inputImage["image_url"] as? String, "data:image/png;base64,AAAA")
    }
}

/// 截图加载测试：取消截图（没有新文件）时不应触发识别。
final class ScreenshotLoadingTests: XCTestCase {

    func testMissingScreenshotIsReportedAsCancelled() {
        let process = IdentifyProcess()
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-\(UUID().uuidString).png").path
        XCTAssertFalse(process.loadImage(from: missing))
        XCTAssertNil(process.image)
    }

    func testPNGScreenshotIsLoaded() throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ocr-test-\(UUID().uuidString).png")
        try png.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let process = IdentifyProcess()
        XCTAssertTrue(process.loadImage(from: url.path))
        XCTAssertNotNil(process.image)
    }
}

/// LaTeX 包裹与 PPT 转换测试。
final class LatexFormatterTests: XCTestCase {

    func testCleanModelOutputRemovesFencesAndDisplayDelimiters() {
        XCTAssertEqual(LatexFormatter.cleanModelOutput("```latex\n\\[ x^2 \\]\n```"), "x^2")
        XCTAssertEqual(LatexFormatter.cleanModelOutput("$$\\frac{a}{b}$$"), "\\frac{a}{b}")
    }

    func testStripKeepsSeparateFormulasAndEscapedDelimiters() {
        XCTAssertEqual(LatexFormatter.stripOuterDelimiters("$a$ + $b$"), "$a$ + $b$")
        XCTAssertEqual(LatexFormatter.stripOuterDelimiters("$5\\$"), "$5\\$")
        // \\[2pt] 是带间距的换行，不是 \[ 定界符
        XCTAssertEqual(LatexFormatter.stripOuterDelimiters("\\[a \\\\[2pt] b\\]"), "a \\\\[2pt] b")
    }

    func testWrapStyles() {
        XCTAssertEqual(LatexFormatter.wrap("x^2", style: .plain), "x^2")
        XCTAssertEqual(LatexFormatter.wrap("x^2", style: .dollar), "$x^2$")
        XCTAssertEqual(LatexFormatter.wrap("x^2", style: .doubleDollar), "$$x^2$$")
        XCTAssertEqual(LatexFormatter.wrap("x^2", style: .paren), "\\(x^2\\)")
        XCTAssertEqual(LatexFormatter.wrap("x^2", style: .bracket), "\\[x^2\\]")
    }

    func testWrapAvoidsDoubleDelimitersAndKeepsPlainText() {
        XCTAssertEqual(LatexFormatter.wrap("$$x$$", style: .dollar), "$x$")
        XCTAssertEqual(LatexFormatter.wrap(" $x$ \n", style: .plain), "$x$")
        XCTAssertEqual(LatexFormatter.wrap("  ", style: .dollar), "")
        // 已经含有定界符的混合文本不再包裹
        XCTAssertEqual(LatexFormatter.wrap("$a$ + $b$", style: .dollar), "$a$ + $b$")
    }

    func testInlineWrapUsesInlineEnvironments() {
        let align = "\\begin{align*} a &= b \\\\ c &= d \\end{align*}"
        XCTAssertEqual(LatexFormatter.wrap(align, style: .dollar),
                       "$\\begin{aligned} a &= b \\\\ c &= d \\end{aligned}$")
        // 独立公式定界符可以直接用 align*
        XCTAssertEqual(LatexFormatter.wrap(align, style: .doubleDollar), "$$\(align)$$")
    }

    func testPowerPointFlattensAlignedToOneLine() {
        let latex = "\\begin{aligned}\n a &= b + c \\\\\n d &= e\n\\end{aligned}"
        XCTAssertEqual(LatexFormatter.powerPoint(latex), "$a = b + c \\quad d = e$")
    }

    func testPowerPointConvertsMatrixCasesAndArray() {
        XCTAssertEqual(LatexFormatter.powerPoint("\\begin{pmatrix} 1 & 2 \\\\ 3 & 4 \\end{pmatrix}"),
                       "$\\pmatrix{1 & 2 \\\\ 3 & 4}$")
        XCTAssertEqual(LatexFormatter.powerPoint("f(x) = \\begin{cases} x, & x > 0 \\\\ -x, & x \\le 0 \\end{cases}"),
                       "$f(x) = \\left\\{\\matrix{x, & x > 0 \\\\ -x, & x \\le 0}\\right.$")
        XCTAssertEqual(LatexFormatter.powerPoint("\\left[\\begin{array}{cc} a & b \\\\ c & d \\end{array}\\right]"),
                       "$\\left[ \\matrix{a & b \\\\ c & d} \\right]$")
    }

    func testPowerPointHandlesNestedEnvironments() {
        let latex = "\\begin{aligned} A &= \\begin{pmatrix} 1 & 0 \\\\ 0 & 1 \\end{pmatrix} \\\\ B &= 0 \\end{aligned}"
        XCTAssertEqual(LatexFormatter.powerPoint(latex), "$A = \\pmatrix{1 & 0 \\\\ 0 & 1} \\quad B = 0$")
    }

    func testPowerPointRemovesUnsupportedCommandsAndNewlines() {
        XCTAssertEqual(LatexFormatter.powerPoint("E = mc^2 \\tag{1} % 注释\n\\label{eq:e}"), "$E = mc^2$")
        XCTAssertEqual(LatexFormatter.powerPoint("\\displaystyle \\dfrac{1}{2}"), "$\\frac{1}{2}$")
        XCTAssertEqual(LatexFormatter.powerPoint("a &= b \\\\[4pt]\n c &= d"), "$a = b \\quad c = d$")
        XCTAssertEqual(LatexFormatter.powerPoint("A \\& B"), "$A \\& B$")
        XCTAssertEqual(LatexFormatter.powerPoint("  "), "")
        XCTAssertEqual(LatexFormatter.powerPoint("x = 1 \\tag{\\text{a}}"), "$x = 1$")
        XCTAssertEqual(LatexFormatter.powerPoint("a \\\\[0.5\\baselineskip] b"), "$a \\quad b$")
    }

    func testPowerPointHandlesUnusualInput() {
        // 已有定界符的混合文本：只合并成一行
        XCTAssertEqual(LatexFormatter.powerPoint("$a$ +\n $b$"), "$a$ + $b$")
        XCTAssertEqual(LatexFormatter.powerPoint("\\begin {aligned} a &= b \\\\ c &= d \\end {aligned}"),
                       "$a = b \\quad c = d$")
        XCTAssertEqual(LatexFormatter.powerPoint("\\begin{pmatrix*}[r] -1 & 2 \\\\ 3 & -4 \\end{pmatrix*}"),
                       "$\\pmatrix{-1 & 2 \\\\ 3 & -4}$")
        // 括号不配对时保留后面的内容
        let broken = LatexFormatter.powerPoint("x + \\begin{array}{cc a & b \\end{array} + y")
        XCTAssertTrue(broken.contains("a & b"), broken)
        XCTAssertTrue(broken.hasSuffix("+ y$"), broken)
    }
}

/// 识别状态文字测试。
final class RecognitionStatusTests: XCTestCase {

    func testRunningSummaryShowsCurrentStep() {
        var status = RecognitionStatus()
        status.begin(step: .prepare, detail: "截图 12 KB", at: Date(timeIntervalSince1970: 0))
        status.advance(to: .model, detail: "等待识别结果…")
        XCTAssertTrue(status.isRunning)
        XCTAssertEqual(status.summary, "模型识别（3/4）：等待识别结果…")
    }

    func testFinishRecordsElapsedAndFailedStep() {
        var status = RecognitionStatus()
        status.begin(step: .prepare, detail: "", at: Date(timeIntervalSince1970: 0))
        status.finish(.failed(.model), detail: RecognitionError.emptyResult.message,
                      at: Date(timeIntervalSince1970: 2.5))
        XCTAssertFalse(status.isRunning)
        XCTAssertEqual(status.elapsed, 2.5)
        XCTAssertTrue(status.summary.hasPrefix("模型识别失败："))
    }
}

/// 接口返回解析测试：构造返回数据，不发真实网络请求。
final class OCRResponseParsingTests: XCTestCase {

    private func json(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    func testChatResponseIsCleaned() throws {
        let data = try json(["choices": [["message": ["content": "```latex\n\\frac{a}{b}\n```"]]]])
        let parsed = OCRRequest.parseResponse(data: data, statusCode: 200, error: nil, format: "chat", thinkingOff: true)
        XCTAssertEqual(try parsed.result.get(), "\\frac{a}{b}")
    }

    func testResponsesOutputTextIsExtracted() throws {
        let data = try json(["output": [["content": [["type": "output_text", "text": "x^2"]]]]])
        let parsed = OCRRequest.parseResponse(data: data, statusCode: 200, error: nil, format: "responses", thinkingOff: false)
        XCTAssertEqual(try parsed.result.get(), "x^2")
    }

    func testHTTPErrorUsesAPIMessageAndThinkingHint() throws {
        let data = try json(["error": ["message": "unknown parameter: thinking"]])
        let parsed = OCRRequest.parseResponse(data: data, statusCode: 400, error: nil, format: "chat", thinkingOff: true)
        XCTAssertEqual(parsed.result,
                       .failure(.http(statusCode: 400, message: "unknown parameter: thinking", thinkingHint: true)))
    }

    func testLoadConfigNormalizesURLAndUsesDefaults() throws {
        let suiteName = "OCRConfigTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        XCTAssertNil(OCRRequest.loadConfig(from: defaults))

        defaults.set(" https://example.com/v1/chat/completions/ ", forKey: "apiBaseURL")
        defaults.set("placeholder", forKey: "apiKey")
        defaults.set("chat", forKey: "apiFormat")
        let config = try XCTUnwrap(OCRRequest.loadConfig(from: defaults))
        XCTAssertEqual(config.url.absoluteString, "https://example.com/v1/chat/completions")
        XCTAssertEqual(config.model, "gpt-5.2")
        XCTAssertTrue(config.disableThinking)
    }

    func testHTTPErrorWithEmptyBodyKeepsStatusCode() {
        let parsed = OCRRequest.parseResponse(data: Data(), statusCode: 502, error: nil, format: "chat", thinkingOff: false)
        let expected = HTTPURLResponse.localizedString(forStatusCode: 502)
        XCTAssertEqual(parsed.result, .failure(.http(statusCode: 502, message: expected, thinkingHint: false)))
    }

    func testEmptyContentAndNetworkErrors() throws {
        let empty = try json(["choices": [["message": ["content": "  "]]]])
        XCTAssertEqual(OCRRequest.parseResponse(data: empty, statusCode: 200, error: nil,
                                                format: "chat", thinkingOff: false).result,
                       .failure(.emptyResult))
        let offline = URLError(.notConnectedToInternet)
        let parsed = OCRRequest.parseResponse(data: nil, statusCode: nil, error: offline,
                                              format: "chat", thinkingOff: false)
        XCTAssertEqual(parsed.result, .failure(.network(offline.localizedDescription)))
    }
}

// MARK: - KaTeX 页面脚本

/// 公式要嵌进 KaTeX 页面的 <script>：生成的字面量必须是合法的 JS 字符串，求值后与原公式一致。
final class KaTeXScriptLiteralTests: XCTestCase {

    /// 用 JavaScriptCore 求值字面量；语法错误时测试失败并返回 nil。
    private func evaluate(_ literal: String) -> String? {
        guard let context = JSContext() else {
            XCTFail("无法创建 JSContext")
            return nil
        }
        let value = context.evaluateScript("(\(literal))")
        if let exception = context.exception {
            XCTFail("JS 解析失败：\(exception)")
            return nil
        }
        return value?.toString()
    }

    func testLineBreaksSurviveAsJavaScriptString() {
        for formula in ["\\begin{aligned}\na &= b \\\\\nc &= d\n\\end{aligned}", "a \\\\\r\nb"] {
            XCTAssertEqual(evaluate(KaTeXView.javaScriptStringLiteral(formula)), formula)
        }
    }

    func testBackslashesAndQuotesSurviveAsJavaScriptString() {
        let formula = #"\text{"a"} + \frac{1}{2} \\ c"#
        XCTAssertEqual(evaluate(KaTeXView.javaScriptStringLiteral(formula)), formula)
    }

    /// 页面脚本里只要出现 "<"，"</script"、"<!--<script" 这类序列就会改变 HTML 解析：脚本提前结束，或一直吞到页面末尾。
    func testHTMLMarkupInFormulaCannotBreakPageScript() {
        for formula in [#"\text{</script><b>x</b>}"#, #"\text{<!--<script>}"#, "a <!-- b <SCRIPT> c"] {
            let literal = KaTeXView.javaScriptStringLiteral(formula)
            XCTAssertFalse(literal.contains("<"), literal)
            XCTAssertEqual(evaluate(literal), formula)
        }
    }
}
