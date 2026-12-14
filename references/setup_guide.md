# CO-DL 环境安装引导（只要识字就能完成）

> 本引导配合 `scripts/check_env.ps1` 和 `scripts/setup.ps1` 使用。
> co-dl 的下载加速能力需要电脑上先装好 **Python** 和两个小库（`requests`、`truststore`）。
> 没有也没关系，跟着下面一步步点就行。**全程不需要你懂代码。**

## 目录
- 第 0 步：先让 co-dl 自己检测一下
- 先搞清楚：你的电脑是哪种情况？
- 路线 A：你的电脑有 winget（最省事）
- 路线 B：没有 winget，或路线 A 失败了
- 第 3 步：装两个小库（requests 和 truststore）
- 第 4 步：验证装好了没（三连）
- 常见问题

---

## 第 0 步：先让 co-dl 自己检测一下

在 AI 对话框里直接说：

> 用 co-dl 检测一下环境

或者你说「下载 XXX」时，co-dl 会自动先检测。检测完它会告诉你两种结果之一：

- ✅ **「环境已就绪」** → 直接用，不用看下面了。
- ⚠️ **「存在缺失项」** → 继续看下面。

---

## 先搞清楚：你的电脑是哪种情况？

co-dl 会自动检测，不用你自己查。但如果你想手动装，先看一眼：

**怎么看自己电脑的「系统类型」（x64 / ARM64 / x86）：**
1. 桌面找到「此电脑」图标 → 右键 → 点「属性」
2. 打开的页面里找「系统类型」一行
3. 会写着「基于 x64 的处理器」或「基于 ARM64 的处理器」
   - 绝大多数电脑是 **x64**（也叫 64 位）
   - 少数轻薄本/平板是 **ARM64**
   - 很老的电脑是 x86（32 位），现在很少见

> 不用记，co-dl 检测时会自动帮你选对版本。下面手动下载时才需要看。

---

## 路线 A：你的电脑有 winget（先下载，再确认安装）

Windows 10/11 较新的版本自带 winget。co-dl 检测到后会推荐这条路线。

### A-1. 打开「命令行」窗口

1. 按键盘上的 **Win 键**（键盘左下角带 Windows 图标的键）
2. 直接打字输入 `cmd` 或 `powershell`
3. 上方出现「命令提示符」或「Windows PowerShell」→ 点它打开
4. 会弹出一个黑色（或蓝色）的窗口，里面有个光标在闪

### A-2. 复制下面这行命令，粘贴进去

```
winget download --id Python.Python.3.12 -e --architecture x64 --accept-source-agreements --accept-package-agreements --download-directory ".\co-dl-python"
```

- 怎么粘贴：在黑色窗口里**右键一下**就自动粘贴了（或按 `Ctrl + V`）
- 这条命令只下载，不安装；文件在当前目录的 `co-dl-python` 子目录。
- 示例按 x64；ARM64 电脑把 `--architecture x64` 改为 `--architecture arm64`，x86 则改为 `x86`。

### A-3. 按你的选择安装

- 让 co-dl 自动安装：先听完整风险说明，第二次明确回复「仍要执行」后，由 co-dl 校验并运行安装包。
- 手动安装：打开上述目录，按路线 B 的 B-2 操作，务必勾选 **Add python.exe to PATH**。

### A-4. 关掉这个窗口，重新打开一个新的

> ⚠️ 这一步很重要！刚装完 Python，当前窗口还不认识它。**必须关掉重开一个新窗口**，后面验证才能通过。

然后跳到下面的「第 3 步：装两个小库」和「第 4 步：验证」。

---

## 路线 B：没有 winget，或路线 A 失败了（手动下载安装）

co-dl 会自动帮你从 python.org 官方下载匹配你架构的安装包，存到你的「下载」文件夹。你只需要手动运行它。

### B-1. 找到下载好的安装包

1. 打开「文件资源管理器」（任务栏上的文件夹图标，或按 `Win + E`）
2. 左边点「下载」
3. 找一个文件叫 `python-3.x.x-amd64.exe`（x64 电脑）或 `python-3.x.x-arm64.exe`（ARM 电脑）
   - 文件名里的数字是版本号，不用管
   - 图标是 Python 的蓝色/黄色标志

> 如果 co-dl 下载失败了，你也可以自己打开浏览器去下载：
> 👉 https://www.python.org/downloads/windows/
> 点页面上「Latest Python 3 Release」链接，滚到最下面「Files」区域：
> - x64 电脑点 **Windows installer (64-bit)**
> - ARM 电脑点 **Windows installer (ARM64)**
> - x86 老电脑点 **Windows installer (32-bit)**

### B-2. 运行安装包（最关键的一步在这里！）

1. **双击**那个 `python-3.x.x-xxx.exe` 文件
2. 如果弹出「是否允许此应用更改你的设备」，点 **「是」**
3. 出现安装界面，**第一页底部**有一行小字的复选框：

   ☑️ **Add python.exe to PATH**  ← ⚠️ 一定要勾选这个！非常重要！

4. 勾好之后，点上面的 **「Install Now」**（立即安装）
5. 等待进度条走完，可能 1–2 分钟
6. 出现「Setup was successful」，点 **「Close」** 关闭

> ❌ 如果你忘了勾「Add python.exe to PATH」，后面会找不到 Python。
> 解决办法：重新运行安装包，选「Modify」（修改），或者卸载重装时记得勾上。

### B-3. 关掉所有命令行窗口，重新打开一个

和路线 A 一样，装完必须**重开新窗口**刷新 PATH。

---

## 第 3 步：装两个小库（requests 和 truststore）

装好 Python 后，co-dl 会先下载这两个库。你选择自动安装并完成第二次风险确认时，它才从本地下载目录安装；选择仅下载时会报告 wheel 位置和手动命令。

如果你想自己手动装（或自动装失败了）：

1. 打开一个新的命令行窗口（Win 键 → 输入 `cmd` → 回车）
2. 复制粘贴下面这行，回车：

```
python -m pip install --upgrade requests truststore
```

3. 等它跑完（会显示 Successfully installed ...）

如果上面命令报错说「找不到 python」，说明上一步没勾 PATH 或没重开窗口，回去检查。

如果提示网络慢/失败，换国内镜像重试：

```
python -m pip install -i https://pypi.tuna.tsinghua.edu.cn/simple requests truststore
```

---

## 第 4 步：验证装好了没（三连）

打开一个**新的**命令行窗口，依次输入下面三条，每条按回车：

**① 看 Python 版本：**
```
python --version
```
✅ 成功显示：`Python 3.12.x`（或更高，3.10 以上都行）
❌ 显示「不是内部或外部命令」→ 没装好或没勾 PATH，回去重做

**② 看 pip 版本：**
```
pip --version
```
✅ 成功显示：`pip 2x.x from ...`
❌ 报错 → Python 没装完整

**③ 看两个库能不能用：**
```
python -c "import requests, truststore; print('ok')"
```
✅ 成功显示：`ok` → 全部搞定！
❌ 报错 → 回到第 3 步重装库

三条都通过了，在 AI 对话框里跟 co-dl 说一声「好了，重新检测」，它就会确认环境就绪，可以开始下载了。

---

## 常见问题

**Q：装完 Python 还是提示找不到？**
A：99% 是没重开新窗口。把所有黑色窗口都关掉，重新开一个再试。如果还不行，就是安装时没勾「Add python.exe to PATH」，重新运行安装包修复。

**Q：winget 命令报错「不是内部或外部命令」？**
A：你的系统没有 winget，走路线 B 手动下载安装。或者先从微软商店装「应用安装程序」（App Installer）就有 winget 了。

**Q：下载 Python 很慢或下不动？**
A：python.org 在国内有时偏慢。让 co-dl 重试官方直链，或稍后再试；不要把第三方“Python 绿色版”当替代品。镜像只能在确认是同一官方资产时用于传输加速，不能用来重新选择版本或发布者。

**Q：一定要装 7-Zip 吗？**
A：不必须。.zip 格式的压缩包 Python 自带就能解压。只有当你要下 .7z 或 .rar 格式的绿色软件时才需要 7-Zip。需要的话 co-dl 会给你官方直链，手动装一下即可。

**Q：我是 Mac 或 Linux？**
A：本项目只支持 Windows 10/11，不做 macOS / Linux 适配，也没有计划提供。检测、签名校验、PATH 刷新与安装编排全部依赖 Windows 原生能力（PowerShell、Authenticode、注册表），在其他平台无法正常工作；请改用对应平台的官方包管理器，不要尝试套用本 Skill。
