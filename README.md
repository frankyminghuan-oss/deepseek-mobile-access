# 把本机的 AI 装进口袋：手机随时调度你的 DeepSeek 主机

> 一套可复用的方案：让手机在外网（4G / 任意 Wi-Fi）打开你家里那台电脑上的 AI 服务，
> **不装任何 App、地址永久固定、不暴露家庭公网 IP、零成本**。
>
> 本文以 DeepSeek Harness（下称 DSH，本地端口 `8790`）为例，原理适用于任何跑在本机的 Web 服务（Stable Diffusion、Ollama WebUI、Jupyter、自己的 Agent 后台……）。
>
> 🚧 **这是一份持续完善的实践文档**：每一步都来自真实踩坑，但仍在补充 macOS/Linux 细节与自动化脚本。欢迎提 Issue 讨论、提 PR 完善。

---

## 零、先确认这份文档适不适合你

写清楚边界，省得你读到最后才发现不是自己要的：

| 问题 | 答案 |
|---|---|
| 仓库里包含 DeepSeek Harness（DSH）本身吗？ | **不包含**。DSH 是独立软件，本仓库只讲"怎么把它放到公网上"。 |
| 包含它的「随身访问 / Pocket」插件吗？ | **不包含**。那是 DSH 桌面端自带的插件，不是独立项目。 |
| 换一个别的本地服务能用吗？ | **能**。Jupyter、Ollama WebUI、Open WebUI、NAS 面板、Stable Diffusion、自建后台……只要它在本机某个端口上提供 HTTP，改一下 `-LocalPort` 即可。 |
| 手机上能"执行命令"是因为这个方案吗？ | **不是**。隧道只负责把 HTTP 请求送到你的电脑；**能不能执行命令、能执行什么，取决于你电脑上跑的那个应用**。 |
| 这是"多端口"方案吗？ | 不是，是**单端口穿透**。多台机器 = 多个域名（每台一个隧道），不是一台机器开多个端口。 |

一句话：**本仓库解决"怎么连上"，不解决"连上之后能干什么"**——后者由你自己的服务决定。

---

## 目录

- [一、这篇文档解决什么问题](#一这篇文档解决什么问题)
- [二、最终形态](#二最终形态)
- [三、动手前必须先想清楚的四件事](#三动手前必须先想清楚的四件事)
- [四、四条路线对比](#四四条路线对比)
- [五、方案 A 完整步骤（推荐）](#五方案-a-完整步骤推荐)
- [六、多机扩展：一台机器一个域名](#六多机扩展一台机器一个域名)
- [七、入口页：手机上只记一个网址](#七入口页手机上只记一个网址)
- [八、踩坑清单（照这篇做能少走一周弯路）](#八踩坑清单照这篇做能少走一周弯路)
- [九、安全检查清单](#九安全检查清单)
- [十、常见问题](#十常见问题)
- [十一、成本与耗时](#十一成本与耗时)
- [十二、什么时候该上更稳的国内方案](#十二什么时候该上更稳的国内方案)
- [十三、参与讨论与完善](#十三参与讨论与完善)

**仓库结构**

```
.
├── README.md                 ← 本文
├── assets/
│   └── preview.png           ← 入口页示意（不含任何真实信息）
├── docs/
│   └── troubleshooting.md    ← 故障排查索引：按报错原文搜
├── examples/
│   └── index.html            ← 入口页完整示例，改掉域名即可用
└── scripts/
    └── setup-tunnel.ps1      ← 一键建隧道 + 绑域名 + 开机自启
```

---

## 一、这篇文档解决什么问题

你有一台常开的电脑，上面跑着自己的 AI 环境——会话历史、技能库、本地文件、私有的提示词都在里面。

但一出门就断了：**手机打不开，等于这个 AI 只在家里有用。**

常见的三个错误起点：

1. **开路由器端口映射** → 家庭公网 IP 暴露在互联网上，而且国内宽带大概率是动态 IP + CGNAT，折腾半天还不通。
2. **用免费临时隧道**（`trycloudflare`、`ngrok` 免费版、`localhost.run`）→ 地址每次重启就变，你在外面打开书签就是一片报错。
3. **用组网工具**（Tailscale / ZeroTier）→ 思路对，但**手机端要装客户端**，而且国区 App Store 基本搜不到。

本文给的是第四条路：**Cloudflare 命名隧道 + 自有域名 + 一个入口页**。

- 手机端：**零 App**，浏览器打开即用
- 地址：永久固定，电脑重启不变
- 暴露面：**不开放任何入站端口**，隧道由本机主动外连
- 成本：**0 元**（Cloudflare 免费套餐够用）

---

## 二、最终形态

```
┌─────────────┐
│  手机 4G/5G │
└──────┬──────┘
       │ HTTPS 443
       ▼
┌─────────────────────────┐
│  Cloudflare 边缘节点      │  ← 免费 SSL 证书、免费 CDN、隐藏源站
│  hub.example.com         │  ← 入口页（静态，永远在线）
│  dsh.example.com         │  ← 指向家里的机器
│  dsh-office.example.com  │  ← 指向办公室的机器
└──────┬──────────────────┘
       │ 隧道（本机主动外连，无入站端口）
       ▼
┌─────────────────────────┐
│  家里电脑 127.0.0.1:8790 │
│  └─ DeepSeek Harness     │
└─────────────────────────┘
```

手机上的实际体验：

```
点桌面图标 hub.example.com
  → 三台机器，绿点表示在线
  → 点「家里台式机」
  → 直接进入，不再有任何登录步骤
```

![手机端入口页示例](assets/preview.png)

<sub>入口页示意：一台在线（显示往返延迟），两台未接入。页面本身不包含任何密钥。</sub>

---

## 三、动手前必须先想清楚的四件事

这四条决定了你会不会白干一遍。**尤其是第 4 条，血泪教训。**

### 1. 手机端能不能接受"装 App"？

- 能 → 优先考虑 [Tailscale](https://tailscale.com/)：私有网络、P2P、最安全
- 不能 → 走本文的公网域名方案

> 中国大陆区 App Store **没有上架** Tailscale / ZeroTier，iOS 用户基本装不了。这一条直接决定路线。

### 2. 你有没有一个自己的域名？

- 有 → 走方案 A，地址可以永久固定（如 `dsh.example.com`）
- 没有 → 可以买一个（`.com` 约 70 元/年），或者先用临时隧道过渡

### 3. 你能不能接受"电脑必须开机"？

公网入口只是"能连到"，**本机不开机就是连不上**。如果你需要 7×24 可用，得考虑一台常开的小主机或云服务器。

### 4. ⚠️ 这个域名上有没有正在跑的业务？

**这一步必须最先做。** 很多人为了给自己开个端口，把整个域名的 NS 搬到 Cloudflare，结果**公司企业邮箱当场停止收信**。

动手前先盘一遍记录（3 分钟）：

```bash
# Linux / macOS
dig +short NS   example.com
dig +short A    example.com
dig +short MX   example.com
dig +short TXT  example.com
dig +short CNAME mail.example.com
```

```powershell
# Windows
Resolve-DnsName example.com -Type NS
Resolve-DnsName example.com -Type MX
Resolve-DnsName example.com -Type TXT
Resolve-DnsName mail.example.com -Type CNAME
```

**如果你看到 MX 记录（尤其指向 `mx*.qq.com`、`mx.google.com`、`mx.feishu.cn` 之类），说明这个域名在收邮件。** 迁移时必须把 MX / SPF 的 TXT / `mail` 子域一条不落地带过去，否则迁移那一刻全公司收不到信。

> 本文的方案会让域名的 NS 从原服务商切到 Cloudflare。如果你不想动根域，还有一条"只委派一个子域"的路，但 Cloudflare 新版控制台的图形界面已经不允许直接添加子域了（API 仍可以），所以本文按"整域迁移"写。

---

## 四、四条路线对比

| 方案 | 手机要装 App | 地址固定 | 暴露公网 IP | 成本 | 适合谁 |
|---|---|---|---|---|---|
| **路由器端口映射 + DDNS** | 否 | 是（需 DDNS） | **是** | 0 | 有固定公网 IP 且懂网络的人 |
| **免费临时隧道**（trycloudflare 等） | 否 | **否** | 否 | 0 | 临时演示、自己调试 |
| **组网**（Tailscale / ZeroTier） | **是** | 是 | 否 | 0 | 手机端能装 App，追求私密 |
| **Cloudflare 命名隧道 + 自有域名** ⭐ | **否** | **是** | 否 | 0 | **大多数个人与小团队** |
| 云服务器 + frp 中转 | 否 | 是 | 只暴露服务器 | ~¥24/月起 | 要求国内链路稳定 |

**为什么不推荐端口映射**：家庭宽带大多数是动态 IP，部分地区还是 CGNAT（根本没有独立公网 IP）；就算通了，家里的机器就直接暴露在互联网上，任何端口扫描都能看到它。

---

## 五、方案 A 完整步骤（推荐）

### 5.0 前置条件

- [ ] 一个自有域名（已注册，能改 NS）
- [ ] 家里电脑常开，且本地服务可访问（`http://127.0.0.1:8790` 能打开）
- [ ] Cloudflare 免费账号
- [ ] 电脑的本地管理权限（要装一个常驻服务）

### 5.1 把域名接入 Cloudflare

1. 注册 / 登录 [Cloudflare Dashboard](https://dash.cloudflare.com/)
2. **Add a site** → 输入你的**根域名**（`example.com`，不是子域）
   > 新版控制台只接受根域；直接填 `dsh.example.com` 会报 `No zones match`。
3. 选 **Free** 计划
4. 到 **Review your DNS records** 这一步，**逐条核对**第 3 章盘出来的记录是否都被扫到了
5. 拿到 Cloudflare 分配的两条 NS（形如 `xxx.ns.cloudflare.com`）
6. 回你的域名注册商，把原有 NS **替换**成这两条
7. 回 Cloudflare 点 **Check nameservers**，等状态变 **Active**（`.cn` 一般 5–30 分钟，`.com` 更快）

**迁移期间邮件会断吗？** 如果记录一条不落地搬过去了，不会。Cloudflare 接管后提供的记录与原服务商一致。

### 5.2 ⚠️ 邮件相关记录必须改灰云

这是最容易翻车的一步。

Cloudflare 扫描导入时，会**默认把 CNAME 记录设为「已代理 / Proxied」（橙色云）**。代理只处理 HTTP/HTTPS，一旦 `mail.your-domain.com`（邮件客户端入口）被代理：

- IMAP / SMTP / POP 直接连不上 → **邮件客户端收发全断**
- 网页邮箱也可能因证书或 Host 校验失败打不开

**处理**：在 **DNS → Records** 里，把 `mail` 那条 CNAME（以及任何非 HTTP 用途的记录）点成**灰色云 = DNS only**。

> 一条通用规则：**非 HTTP(S) 的用途（邮件、FTP、游戏、SSH、数据库），永远用 DNS only。**

### 5.3 安装 cloudflared 并登录

**Windows**（本文环境）：

```powershell
# 下载（也可从 GitHub Releases 手动下载）
Invoke-WebRequest -Uri "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-windows-amd64.exe" `
  -OutFile "C:\ProgramData\dsh-tunnel\cloudflared.exe"

# 登录（会弹出浏览器，选中你的域名并授权）
& "C:\ProgramData\dsh-tunnel\cloudflared.exe" tunnel login
```

```bash
# macOS / Linux
brew install cloudflared      # 或从 Releases 下载对应二进制
cloudflared tunnel login
```

授权成功后凭证保存在 `~/.cloudflared/cert.pem`。

> ⚠️ 这个 `cert.pem` 包含账号级的隧道管理权。**不要通过聊天工具传输，不要进代码仓库**（写进 `.gitignore`）。

### 5.4 创建隧道并绑定域名

```bash
cloudflared tunnel create dsh
# 输出：Created tunnel dsh with id 2f3a... 并生成 <UUID>.json 凭证

cloudflared tunnel route dns dsh dsh.example.com
# 输出：Added CNAME dsh.example.com which will route to this tunnel
```

> 嫌一步步敲麻烦？[`scripts/setup-tunnel.ps1`](scripts/setup-tunnel.ps1) 会把 **5.4–5.6 全做完**（建隧道 → 写配置 → 绑 DNS → 装自启 → 自检），支持 `-DryRun` 先看计划：
>
> ```powershell
> .\scripts\setup-tunnel.ps1 -Hostname dsh.example.com -LocalPort 8790 -DryRun
> .\scripts\setup-tunnel.ps1 -Hostname dsh.example.com -LocalPort 8790
> ```

**注意"一机一域一隧道"**：一个隧道挂多台机器，Cloudflare 会做**负载均衡**——手机会随机连到不同机器。要"选机器"，必须一台机器一个隧道 + 一个域名。详见第六章。

### 5.5 写配置文件

`config.yml`（Windows 放 `C:\ProgramData\dsh-tunnel\`）：

```yaml
tunnel: <你的隧道UUID>
credentials-file: C:\ProgramData\dsh-tunnel\<UUID>.json

ingress:
  - hostname: dsh.example.com
    service: http://127.0.0.1:8790
    originRequest:
      connectTimeout: 30s
      httpHostHeader: dsh.example.com
  - service: http_status:404
```

先手动跑一次验证：

```bash
cloudflared --config config.yml tunnel run
```

看到 4 条 `Registered tunnel connection` 就是通了。此时访问 `https://dsh.example.com` 应该能看到你的服务。

### 5.6 做成开机自启（Windows 的坑在这）

**先说结论：Windows 上用「计划任务」，不要用 `cloudflared service install`。**

我们实测：`cloudflared.exe --config xxx service install` 装成服务后，进程会不断自己退出（事件日志 7031），而同样的命令放进计划任务就稳。

```powershell
$cf  = "C:\ProgramData\dsh-tunnel\cloudflared.exe"
$cfg = "C:\ProgramData\dsh-tunnel\config.yml"

$action    = New-ScheduledTaskAction -Execute $cf -Argument "--config `"$cfg`" tunnel run"
$trigger   = New-ScheduledTaskTrigger -AtStartup
$settings  = New-ScheduledTaskSettingsSet -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
                -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                -ExecutionTimeLimit ([TimeSpan]::Zero)
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest

Register-ScheduledTask -TaskName "DSH Tunnel" -Action $action -Trigger $trigger `
  -Settings $settings -Principal $principal -Force

Start-ScheduledTask -TaskName "DSH Tunnel"
```

**Linux** 用 systemd：

```ini
# /etc/systemd/system/dsh-tunnel.service
[Unit]
Description=Cloudflare Tunnel for DSH
After=network-online.target

[Service]
Type=simple
User=your-user
ExecStart=/usr/local/bin/cloudflared --config /etc/cloudflared/config.yml tunnel run
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl enable --now dsh-tunnel
```

### 5.7 手机端访问与令牌

第一次用 `https://dsh.example.com/?token=<你的令牌>` 打开（**带参数**），本地服务会把这个令牌记成 Cookie，有效期通常 30 天。

**不要依赖"输入令牌再点解锁"那个表单**——原因见第八章第 5 条。

---

## 六、多机扩展：一台机器一个域名

假设你有三台：家里台式、笔记本、办公室主机。

| 机器 | 域名 | 隧道名 |
|---|---|---|
| 家里台式 | `dsh.example.com` | `dsh` |
| 笔记本 | `dsh-laptop.example.com` | `dsh-laptop` |
| 办公室主机 | `dsh-office.example.com` | `dsh-office` |

原因：**Cloudflare 隧道的多个连接器 = 负载均衡，不是路由**。同一个隧道挂两台机器，你会随机落到不同机器上，会话列表忽隐忽现——技术上"能跑"，但语义是错的。

新机器的接入只需要三步：

1. 装好本地服务，确认 `http://127.0.0.1:8790` 可用
2. 把任意一台已完成配置的机器上的 `~/.cloudflared/cert.pem` 复制到新机器同一路径
3. 用同一套命令建隧道、绑域名、装自启

**公司/校园网络注意**：这类网络常屏蔽 UDP 7844（cloudflared 默认走 QUIC），需要加参数强制走 TCP：

```bash
cloudflared --protocol http2 --config config.yml tunnel run
```

---

## 七、入口页：手机上只记一个网址

机器一多，"记三个域名"就很烦。做一个入口页，一次解决：

- 页面放在 **Cloudflare Worker / Pages**（静态，永远在线，不依赖你哪台电脑开机）
- 列表显示每台机器 + **实时在线状态**
- 点一下进对应机器

### 关键设计：**页面公开，钥匙在设备上**

很容易犯的错：把每台机器的访问令牌直接写进入口页的链接里。**入口页是公开的，等于把所有机器的钥匙一起公开。**

正确做法（本文采用）：

```
入口页（公开，源码里没有任何密钥）
   │  首次点某台机器
   ▼
弹框：粘贴这台机器的令牌
   │
   ▼
存进手机浏览器的 localStorage（不上传、不进源码）
   │
   ▼
之后点卡片 → 自动拼成 https://dsh.example.com/?token=***
```

好处：

- 页面可以放心公开，被人看到也没事
- 令牌只存在于你自己的设备上
- 每次访问都带令牌 → **Cookie 自动续期**，不会 30 天到期又要重登

### 在线状态怎么测（不用服务端支持）

客户端探测即可，不需要目标服务配置 CORS：

```js
async function probe(host) {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), 4500);
  const t0 = performance.now();
  try {
    await fetch(`https://${host}/?probe=${Date.now()}`, {
      mode: 'no-cors', cache: 'no-store', signal: ctrl.signal
    });
    clearTimeout(timer);
    return { online: true, ms: Math.round(performance.now() - t0) };
  } catch {
    clearTimeout(timer);
    return { online: false };
  }
}
```

> 局限：`no-cors` 拿不到状态码，只能判断"有没有响应"。隧道挂了、本机睡着时会显示"无响应"，这正是我们要的信号；但目标返回 502 时也可能被当成在线。

部署（Cloudflare 免费额度足够）：

> 完整可运行的单文件示例见 [`examples/index.html`](examples/index.html)：改掉 `MACHINES` 里的域名即可用，页面不含任何密钥。

1. Workers & Pages → **Create** → **Upload your static files**
2. 项目名随意，**只上传 `index.html` 一个文件**（不要传整个文件夹，否则首页会 404）
3. 绑域名：项目 → **Settings → Domains & Routes** → Add custom domain
   - ⚠️ 界面要先填**父域**（`example.com`），再在弹窗里填子域前缀（`hub`）
   - 直接填 `hub.example.com` 会报 `No zones match`

---

## 八、踩坑清单（照这篇做能少走一周弯路）

> 遇到具体报错请先查 **[`docs/troubleshooting.md`](docs/troubleshooting.md)**——它按"你看到的原文"组织，`Ctrl+F` 搜报错就能定位到原因和解法。下表是浓缩版。

| # | 现象 | 真实原因 | 解法 |
|---|---|---|---|
| 1 | 手机报 **Error 1033 · Cloudflare Tunnel error** | 用的是 `trycloudflare` **临时隧道**：域名每次重启随机生成、无 SLA、会被限流 | 换命名隧道 + 自有域名 |
| 2 | iPhone 搜不到 Tailscale | 大陆区 App Store 未上架 | 放弃组网，走公网域名 |
| 3 | 添加子域时报 `No zones match` | 新版控制台只接受**根域** | 先加根域，再在子域弹窗里填前缀 |
| 4 | 切完 NS，**公司邮箱收不到信了** | 迁移时漏了 MX / SPF / `mail` CNAME | 迁移前逐条盘记录（第 3 章） |
| 5 | 手机提交令牌报 `{"ok":false,"error":"无效的 Origin"}` | 微信/飞书/主屏 Web Clip 等**内嵌浏览器**提交表单时发 `Origin: null`，服务的防 CSRF 校验无法解析 | 用带 `?token=` 的链接（GET，不走表单）；或在入口页做本地存令牌 |
| 6 | 令牌明明复制对了，还是提示错误 | 32 位大小写混合，**iOS 输入框会自动首字母大写** | 永远粘贴，不要手打 |
| 7 | `cloudflared service install` 后服务反复自动退出 | Windows SCM 模式 + `--config` 参数不兼容（事件 7031） | 改用计划任务（5.6） |
| 8 | 偶尔打不开，刷新一下就好 | 国内网络对**部分 Cloudflare 边缘 IP** 存在干扰，换 IP 即可恢复 | 刷新；或考虑第十二章的国内中转 |
| 9 | 隧道莫名断了 | 本机开了系统代理（Clash 等），cloudflared 跟随系统代理出网 | 代理规则加白名单，或重启隧道任务 |
| 10 | 域名解析正常但访问 502 | 隧道连接器没起来（本机服务没开 / 计划任务停了） | 查隧道指标，重启任务 |

---

## 九、安全检查清单

上线前逐条过一遍：

- [ ] **本地服务本身有访问控制**（令牌 / 密码 / 登录），不是裸奔
- [ ] 访问令牌 ≥ 32 位随机串，且**不在任何公开页面、截图、聊天记录里**
- [ ] `cert.pem`、`*.json` 隧道凭证**不在代码仓库**里（写 `.gitignore`）
- [ ] 入口页源码里**没有任何密钥**
- [ ] 非 HTTP(S) 记录全部是 **DNS only（灰云）**
- [ ] 知道怎么回滚：NS 改回原服务商即可
- [ ] 知道怎么封停：删计划任务 + `cloudflared tunnel delete <name>`
- [ ] 定期检查依赖更新，尤其是打过的本地补丁

> **一句话原则**：把"入口"做得越方便，越要确认"门锁"是好的。方便和安全不是对立的，但你必须知道锁在哪。

---

## 十、常见问题

**Q：一定要有自己的域名吗？**
不一定。没有域名可以先用 `trycloudflare` 临时隧道顶着，但地址会变。想要"永久固定"，域名是最简单的解法。

**Q：Cloudflare 会不会看到我的流量？**
隧道在 Cloudflare 边缘终结 TLS，理论上 Cloudflare 能看到明文。如果你的内容极其敏感，建议用组网方案（Tailscale）而不是公网隧道。

**Q：家里断电/断网怎么办？**
入口页（如果放在 Worker/Pages）不受影响，只是机器显示"无响应"。想让服务更可用，需要 UPS + 双网，或者把服务放到云服务器上。

**Q：为什么不能直接用 IP 访问？**
家庭宽带 IP 会变（动态），且多数在 CGNAT 后面没有独立公网 IP；另外裸 HTTP 会让令牌明文传输。

**Q：手机上能不能像 App 一样用？**
可以。Safari 打开入口页 → 分享 → **添加到主屏幕**，就是一个图标，点开即用。进阶可以加 PWA manifest 去掉地址栏。

**Q：国内访问 Cloudflare 慢怎么办？**
见下一章。

---

## 十一、成本与耗时

| 项 | 实测 |
|---|---|
| 现金成本 | **0 元**（Cloudflare Free + 已有域名） |
| 首次配置 | 约 1.5–2.5 小时（含 DNS 迁移与排障） |
| 第二台机器接入 | 约 10 分钟 |
| 日常维护 | 基本为零；DSH 升级后检查本地补丁是否被覆盖 |

> 注：耗时的大头不是敲命令，是**发现约束**（域名上有邮箱、手机装不了 App、WebView 不共享 Cookie）。第一次做预留 2 小时，别卡在"应该 10 分钟搞定"的预期里。

---

## 十二、什么时候该上更稳的国内方案

Cloudflare 边缘在国内的可达性**不稳定但通常可用**：实测会出现"某些边缘 IP 被重置、刷新换了 IP 就好了"的情况。如果以下任意一条成立，建议换国内中转：

- 一周内出现 ≥3 次"打不开，刷新才好"
- 需要稳定给客户/同事演示，不能接受偶发失败
- 对首包延迟敏感（需要 <2 秒打开）

**基础方案：云服务器 + frp**

```
手机 ─HTTPS─▶ 自己的云服务器（固定 IP、备案域名）
                    │ frps
                    ▼
               家里电脑 frpc ─▶ 127.0.0.1:8790
```

- 成本：轻量应用服务器约 ¥24/月起
- 优点：全程国内链路，延迟低、稳定
- 缺点：要维护一台服务器、要配证书（可用 Let's Encrypt 自动化）

---

## 十三、参与讨论与完善

这份文档来自一次真实的踩坑记录（从「手机报 1033」到「手机上一点直达」）。以下几个方向欢迎一起完善：

- [x] ~~Windows 一键接入脚本~~ → [`scripts/setup-tunnel.ps1`](scripts/setup-tunnel.ps1)
- [x] ~~按报错原文的排查索引~~ → [`docs/troubleshooting.md`](docs/troubleshooting.md)
- [ ] macOS / Linux 客户端的完整验证截图
- [ ] 用 Terraform / Cloudflare API 一键创建隧道与 DNS
- [ ] 入口页的 PWA 版本（离线壳 + 自定义图标）
- [ ] 国内中转（frp / 自建 WireGuard）的标准化脚本
- [ ] 企业场景：多用户、权限分级、审计日志

**提 PR 请遵守一条**：不要提交任何真实域名、令牌、IP、账号信息，一律用 `example.com` / `<token>` 占位。

---

## 许可

文档采用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.zh) 许可，可自由转载与改编，请保留出处。
文中提到的脚本片段可自由用于商业项目。

---

## English Abstract

A practical guide to exposing a locally-running AI service (e.g. an LLM agent UI on `127.0.0.1:8790`) to your phone over the internet:

**Cloudflare Named Tunnel + Your Own Domain + a static entry page.**

- No mobile app required — any browser works
- Permanent hostname, survives reboots
- No inbound ports opened; the host dials out to Cloudflare
- Zero cost on the Free plan

The document focuses on the parts that actually cost time: DNS migration risk (live e-mail records!), proxied vs. DNS-only records, Windows service vs. scheduled task, and why cross-origin checks break inside in-app browsers.
Since Cloudflare edge reachability in mainland China is intermittent, a self-hosted relay (frp on a cheap VPS) is discussed as the more stable alternative.
