# TODO：待实现改进

## 整段/混合文本识别（不止公式）

**状态：** 待开发

### 背景
当前 OCR 只识别纯公式（`IdentifyProcess.ocrFormulaToLatex(...)` 的 prompt 面向公式），
但很多真实场景是「文字里夹着公式」——比如题目、论文段落、笔记。
纯公式模式在这种输入下会丢失文字或识别混乱。

### 目标
支持识别「文字 + 公式」的混合内容，输出为 Markdown 风格文本：
- 行内公式用 `$...$` 包裹
- 独立成行的公式用 `$$...$$` 包裹
- 普通文字原样保留

### 设计要点
- [ ] 在 `SettingsView`（`@AppStorage`）新增「识别模式」开关：
      纯公式 / 混合文本（Markdown），默认纯公式以兼容现有行为。
- [ ] 在 `IdentifyProcess` 中根据模式切换 prompt，
      混合模式让模型输出带 `$...$` / `$$...$$` 的 Markdown。
- [ ] 结果清理逻辑（现有的去除多余 LaTeX 包裹符）需按模式区分处理，
      避免把混合文本里的合法 `$` 误清理掉。
- [ ] `KaTexView` 预览需支持渲染混合文本：
      文字部分正常显示，`$...$` / `$$...$$` 内的部分交给 KaTeX 渲染。
- [ ] 复制逻辑：混合模式默认复制 Markdown 文本；
      MathML(word) 的转换在混合模式下的行为需明确（可先只对纯公式模式提供）。

### 影响的文件
- `LaTeXOCR/IdentifyProcess.swift`（prompt 与结果清理）
- `LaTeXOCR/SettingsView.swift`（模式开关）
- `LaTeXOCR/KaTexView.swift`（混合文本渲染）
- `LaTeXOCR/MainBoardView.swift`（按钮/复制行为随模式调整）

### 验收标准
- 输入一段「文字 + 公式」的截图，能正确输出保留文字、公式被正确包裹的结果。
- 切回纯公式模式时，行为与现在完全一致（无回归）。
