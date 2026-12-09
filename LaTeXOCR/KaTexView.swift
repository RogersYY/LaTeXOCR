//
//  KaTexView.swift
//  LaTeXOCR
//
//  Created by 颜家俊 on 2025/4/14.
//

import WebKit
import SwiftUI

// KaTeX 视图实现
struct KaTeXView: NSViewRepresentable {
    var latexFormula: String
    var requestToken: Int
    var onMathMLReceived: ((String) -> Void)? // 添加回调属性
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: KaTeXView
        var webView: WKWebView? // 保存webView的引用
        var lastRequestToken: Int = 0
        var pendingRequest: Bool = false
        var lastRenderedFormula: String = ""
        
        init(_ parent: KaTeXView) {
            self.parent = parent
        }

        // 主动请求MathML
        func requestMathML() {
            webView?.evaluateJavaScript("window.getMathML && window.getMathML()") { result, error in
                // 公式无法渲染或 KaTeX 未加载时回调空字符串，让等待复制的一方及时结束
                self.parent.onMathMLReceived?(result as? String ?? "")
            }
        }
        
        // func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        //     if message.name == "mathMLHandler", let mathML = message.body as? String {
        //         parent.onMathMLReceived?(mathML)
        //     }
        // }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            // 不再自动回调
        }
        
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if pendingRequest {
                pendingRequest = false
                requestMathML()
                return
            }
            requestMathML()
        }
    }
    
    /// 把公式写成 JS 字符串字面量，嵌进页面里的 <script>。
    /// JSON 字符串就是合法的 JS 字符串：换行、引号、反斜杠都会转义。以前只转义了反斜杠和引号，
    /// 多行公式（如分行的 aligned）会让整段脚本语法错误，预览空白、MathML 也取不到。
    static func javaScriptStringLiteral(_ formula: String) -> String {
        guard let data = try? JSONEncoder().encode(formula),
              let literal = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        // 页面脚本里不能出现 "<"：公式里的 "</script>"、"<!--<script>" 会改变 HTML 解析，
        // 让脚本提前结束或一直吞到页面末尾。写成 "\u003c"，JS 里的值不变
        return literal.replacingOccurrences(of: "<", with: "\\u003c")
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let userContentController = WKUserContentController()
        userContentController.add(context.coordinator, name: "mathMLHandler")
        config.userContentController = userContentController
        
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = context.coordinator
        
        webView.autoresizingMask = [.width, .height]
        webView.translatesAutoresizingMaskIntoConstraints = true
        
        context.coordinator.webView = webView // 保存webView的引用

        return webView
    }
    
    func updateNSView(_ webView: WKWebView, context: Context) {
        if requestToken != context.coordinator.lastRequestToken {
            context.coordinator.lastRequestToken = requestToken
            if webView.isLoading {
                context.coordinator.pendingRequest = true
            } else {
                context.coordinator.requestMathML()
            }
        }
        
        guard latexFormula != context.coordinator.lastRenderedFormula else {
            return
        }
        context.coordinator.lastRenderedFormula = latexFormula
        
        let formulaLiteral = Self.javaScriptStringLiteral(latexFormula)

        let html = """
        <!DOCTYPE html>
        <html>
        <head>
            <meta charset="UTF-8">
            <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
            <link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/katex@0.16.4/dist/katex.min.css">
            <script src="https://cdn.jsdelivr.net/npm/katex@0.16.4/dist/katex.min.js"></script>
            <style>
                html, body {
                    margin: 0;
                    padding: 0;
                    width: 100%;
                    height: 100%;
                    background: transparent;
                }
                body {
                    /* 公式在卡片里上下左右居中；比卡片大时从左上角开始，可以滚动查看 */
                    display: flex;
                    overflow: auto;
                }
                #fit {
                    /* 占位盒：尺寸等于缩放后的公式，负责居中和滚动范围 */
                    margin: auto;
                    flex: none;
                    overflow: hidden;
                }
                #formula {
                    width: max-content;
                    padding: 10px;
                    box-sizing: border-box;
                    text-align: center;
                    color: #111111;
                    transform-origin: 0 0;
                }
                .katex-display {
                    margin: 0;
                }
                .katex-display > .katex > .katex-html > .tag {
                    /* 公式编号默认绝对定位在最右侧，会压在收缩宽度后的公式上：改为跟在公式后面 */
                    position: static;
                    margin-left: 1em;
                }
                .katex {
                    color: inherit;
                }
                @media (prefers-color-scheme: dark) {
                    #formula {
                        color: #f5f5f5;
                    }
                }
            </style>
        </head>
        <body>
            <div id="fit"><div id="formula"></div></div>
            <script>
                    function extractPureMathML(htmlString) {
                        try {
                            // 修改正则表达式，增加适当的转义
                            const mathmlRegex = /<math[^>]*>([\\s\\S]*?)<\\/math>/;
                            const mathMatch = htmlString.match(mathmlRegex);
        
                            if (!mathMatch || !mathMatch[0]) {
                                console.error('未找到math标签');
                                return null;
                            }
        
                            // 获取完整的 math 标签内容
                            let mathmlString = mathMatch[0];
        
                            // 移除 semantics 和 annotation 标签
                            const semanticsStartIndex = mathmlString.indexOf('<semantics>');
                            if (semanticsStartIndex !== -1) {
                                // 提取 semantics 标签之前的内容
                                const beforeSemantics = mathmlString.substring(0, semanticsStartIndex);
        
                                // 修改这个正则表达式的转义
                                const mrowRegex = /<semantics>([\\s\\S]*?)<annotation/;
                                const mrowMatch = mathmlString.match(mrowRegex);
        
                                if (mrowMatch && mrowMatch[1]) {
                                    const mainContent = mrowMatch[1];
                                    const mathEndTag = '</math>';
                                    return beforeSemantics + mainContent + mathEndTag;
                                }
                            }
        
                            return mathmlString;
                        } catch (error) {
                            console.error('MathML提取错误:', error);
                            return null;
                        }
                    }
                var source = \(formulaLiteral);
                try {
                    katex.render(source, document.getElementById("formula"), {
                        displayMode: true,
                        throwOnError: false
                    });
                    var mathmlcode = katex.renderToString(source, {
                        output: "mathml",
                        throwOnError: false
                    });
                    // align*、gather、equation 等环境只能在 display 模式下渲染：行内失败时改用 display 模式
                    if (mathmlcode.indexOf("<math") === -1) {
                        mathmlcode = katex.renderToString(source, {
                            output: "mathml",
                            displayMode: true,
                            throwOnError: false
                        });
                    }
                    // 新增: 暴露getMathML方法
                    window.getMathML = function() {
                        let pureMathML = extractPureMathML(mathmlcode);
                        return pureMathML;
                    };
                } catch (e) {
                    document.getElementById("formula").innerHTML = "公式错误: " + e.message;
                    window.getMathML = function() {
                        return null;
                    };
                }
                // 公式比卡片大时等比缩小（最小 0.5 倍）尽量完整显示；字体加载完、窗口缩放后重新计算。
                // 用 transform 而不是 CSS zoom：zoom 会让 WebKit 把缩小后的上下标抬到 9px 最小字号，位置错乱
                function fitFormula() {
                    var fit = document.getElementById("fit");
                    var el = document.getElementById("formula");
                    var width = el.offsetWidth;   // offsetWidth/offsetHeight 不受 transform 影响
                    var height = el.offsetHeight;
                    if (!width || !height) {
                        return;
                    }
                    var scale = Math.max(0.5, Math.min(1, window.innerWidth / width, window.innerHeight / height));
                    el.style.transform = "scale(" + scale + ")";
                    // 向下取整：公式正好被卡片限制时，width * scale 的浮点误差（如 322.00000000000006）
                    // 向上取整会多出 1px，出现滚动条；少的不到 1px 落在内边距里，看不出来
                    fit.style.width = Math.floor(width * scale) + "px";
                    fit.style.height = Math.floor(height * scale) + "px";
                }
                fitFormula();
                window.addEventListener("resize", fitFormula);
                if (document.fonts) {
                    document.fonts.ready.then(fitFormula);
                }
            </script>
        </body>
        </html>
        """
        
        webView.loadHTMLString(html, baseURL: nil)
    }
}
