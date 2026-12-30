# LaTeXOCR：自动公式识别的 macOS 小工具

## 项目简介

这是一个常驻状态栏的小工具，通过截图 + OCR 将图片中的公式识别为 LaTeX，并支持渲染预览、复制 LaTeX/MathML，方便粘贴到文档或 Word 中。

## 已实现功能

### 功能一：Latex 公式识别

使用快捷键：command + shift + A 调出截图工具
流程：
1. 快捷键：command + shift + A 截图
2. 调用大模型自动识别公式
3. 将识别结果复制到剪切板，并跳动Dock图标通知用户已复制

#### 设置功能

- API 地址与 API Key（不再硬编码）
- 模型选择（支持“其他”自定义模型名）
- 默认复制格式：LaTeX 或 MathML(word)

### 功能二：LaTeX 公式转 MathML (word) 公式

使用: 点击软件界面的 “复制MathML(word)” 按钮即可复制到剪贴板

### 功能三：菜单栏 GitHub 提交统计

菜单栏图标旁显示今日贡献数，点击图标查看连续天数和热力图。

- 登录：点击菜单栏图标 →「登录 GitHub」，在浏览器中粘贴验证码并确认。使用只读的 GitHub App，不能修改仓库；token 保存在系统钥匙串
- 统计范围：在设置中选择近 1、2、3、6 个月或 1 年，默认近 2 个月；不影响连续天数
- 计数方式：GitHub 贡献 + 已推送、但还没合并的分支提交，所以数字可能大于 GitHub 主页
- 私有仓库：默认分支上的提交，需要在 GitHub 个人主页的 Contribution settings 中打开 Private contributions 才会计入；未合并分支上的提交，需要把 GitHub App 安装到对应仓库
- 自己编译分发时，把 `Info.plist` 中的 `GitHubClientID` 换成自己的 GitHub App：启用 Device Flow，关闭 Expire user authorization tokens，权限设为 Contents: Read-only

## 后续功能实现

- [ ] 优化 MathML 在 Word 中的兼容性细节
- [ ] 完成 PPT 的公式插入插件开发
- [ ] 完成配套的PPT插件需要的公式代码转换
