# 故障排查索引

> **用法**：直接 `Ctrl + F` 搜你看到的**原文**——报错框里的英文、页面上的白屏提示、命令行输出的那一行。
> 本文按"现象"组织，不按"原理"组织，因为出问题的时候你手上只有现象。

---

## 一、按报错原文速查

| 你看到的原文 | 跳到 |
|---|---|
| `Error 1033` · `Cloudflare Tunnel error` | [§4.1](#41-error-1033-cloudflare-tunnel-error) |
| `Error 502` / `502 Bad Gateway` | [§4.2](#42-502-bad-gateway--521522523) |
| `{"ok":false,"error":"无效的 Origin"}` | [§2.1](#21-okfalseerror无效的-origin) |
| `{"ok":false,"error":"跨站请求被拒绝"}` | [§2.2](#22-okfalseerror跨站请求被拒绝) |
| `令牌不正确` / `未授权` | [§5.1](#51-令牌不正确或一直要求登录) |
| `No zones match` | [§3.1](#31-no-zones-match) |
| `Please ensure you are providing the root domain` | [§3.1](#31-no-zones-match) |
| `An A, AAAA or CNAME record for the www subdomain is required` | [§3.3](#33-www-记录警告) |
| `DNS_PROBE_FINISHED_NXDOMAIN` / 站点打不开 | [§3.2](#32-域名解析不到) |
| `ERR_CERT_AUTHORITY_INVALID` / `NET::ERR_CERT_*` | [§3.4](#34-证书报错) |
| `failed to dial to edge with quic: timeout` | [§4.3](#43-连接器起不来quic-超时) |
| `ERROR: Allow outbound QUIC traffic on port 7844 or use HTTP2` | [§4.3](#43-连接器起不来quic-超时) |
| `Registered tunnel connection` 一条都没有 | [§4.3](#43-连接器起不来quic-超时) |
| `服务尚未启动 1062` / 任务状态 `Ready` 但没连接 | [§6.1](#61-windows-计划任务没跑起来) |
| 事件日志 `7031`：服务意外终止 | [§6.2](#62-cloudflared-service-install-后反复自退) |
| `TypeError: Failed to fetch`（入口页红灯） | [§2.3](#23-入口页显示无响应) |
| 邮件突然收不到 | [§8](#八邮件突然收不到了) |
| 电脑重启后一切正常，但过几天隧道断了 | [§7.2](#72-系统代理导致隧道掉线) |

---

## 二、浏览器端

### 2.1 `{"ok":false,"error":"无效的 Origin"}`

**现象**：在手机上打开服务，输入访问令牌点「解锁」，页面只剩这一行 JSON。

**原因**：服务端有一道防 CSRF 校验——POST 请求的 `Origin` 必须能解析、且与 `Host` 一致。而**内嵌浏览器**（微信 / 飞书 / 夸克 / iOS「添加到主屏幕」的 Web Clip）提交表单时，发送的是字符串 `"null"`，`new URL("null")` 直接抛错。

**先确认是不是这个原因**（在电脑上执行）：

```bash
# 模拟内嵌浏览器的请求：应当复现同样的 JSON
curl -s -X POST -H "Host: dsh.example.com" -H "Origin: null" \
     -d "token=<你的令牌>" http://127.0.0.1:8790/api/unlock
```

**解法（按推荐顺序）：**

1. **改用带令牌的链接**（最省事，不改任何代码）
   ```
   https://dsh.example.com/?token=<你的令牌>
   ```
   GET 请求不经过表单校验，且成功后会把令牌记成 Cookie（通常 30 天）。

2. **在入口页做"本地存令牌"**（本仓库 `examples/index.html` 已实现）
   点击卡片时弹框粘贴令牌 → 存 `localStorage` → 之后链接自动带 `?token=`。

3. **换一个正经浏览器**：Safari / Chrome 直接打开同一个地址，表单就不会发 `null`。

4. **改服务端**（不推荐，仅在你掌控服务端时）
   把该校验的 `catch` 分支改成"仅对登录接口放行 `Origin: null`"。注意这是**修改第三方代码**，升级会被覆盖，且要评估 CSRF 风险。

**为什么不能简单地把 `Origin: null` 全放开**：`SameSite=Lax` 的 Cookie 不会随跨站 POST 发送，登录接口本身还校验令牌，所以对登录接口放行风险很低；但**其他写接口**如果不加区分地放开，就等于给所有网页开了后门。

---

### 2.2 `{"ok":false,"error":"跨站请求被拒绝"}`

**现象**：同样的表单，提示不是"无效"而是"跨站"。

**原因**：`Origin` 解析成功，但它的 host 和你访问的 host 不一致。常见于：

- 你用**内网 IP** 打开了页面（`<内网IP>:8790`），但表单提交到了**域名**
- 反向代理改写了 `Host` 头，而 `Origin` 还是原始域名
- 通过两个不同域名访问同一服务

**解法**：统一用一个入口访问；用反向代理时把 `Host` 原样透传（`proxy_set_header Host $host;`）。

---

### 2.3 入口页显示"无响应"

**现象**：入口页卡片是红色/灰色，但电脑上能打开服务。

**排查顺序：**

1. 手机浏览器直接开 `https://dsh.example.com/`——能开说明是探测逻辑的问题，打不开才是真断
2. 电脑上确认本地服务活着：`curl -I http://127.0.0.1:8790/`
3. 确认隧道连接器活着（[§9](#九诊断命令速查)）
4. 入口页的探测用的是 `fetch(mode:'no-cors')`，**只能判断"有没有响应"**。如果隧道断了返回 Cloudflare 的 502 页面，也可能被当成"有响应"——所以它是个参考，不是判据。

---

## 三、Cloudflare 与 DNS

### 3.1 `No zones match`

**现象**：在 Worker/Pages 项目里绑自定义域名，输入 `hub.example.com` 后提示：

> No zones match hub.example.com. If you already own this domain..., start by adding the domain to Cloudflare.

**原因**：Cloudflare 的「自定义域名」要的是**账号里的一个区（zone）**。`example.com` 是区，`hub.example.com` 只是子域，界面的直接输入框不认。

**解法（图形界面）：**

1. 先只填**父域** `example.com`
2. 界面会切换成「Subdomain (optional) + `.example.com`」的形式
3. 在子域框里填 `hub`（**不要留空**，留空会把根域指给这个 Worker）
4. 点 **Add domain**

**备选解法（路由方式，一定可用）：**

1. DNS 里给 `hub` 建一条 **AAAA `100::`**，**Proxy 必须打开（橙云）**
2. 该区 → **Workers Routes** → Add route：`hub.example.com/*` → 选中你的 Worker

**另一个同类报错**：`Please ensure you are providing the root domain and not any subdomains (e.g., example.com, not subdomain.example.com)` —— 同样的原因，把子域去掉即可。

> 顺带：**新版控制台已经不允许把子域当成独立区来添加了**。想只委派一个子域，只能用 API（`POST /zones`，name 填子域），并在父域加两条 NS 记录做委派。

---

### 3.2 域名解析不到

**现象**：`DNS_PROBE_FINISHED_NXDOMAIN`，或者 `ping dsh.example.com` 找不到主机。

**排查：**

```bash
dig +short NS   example.com            # 应该是 xxx.ns.cloudflare.com
dig +short A    dsh.example.com        # 应该有 IP（Cloudflare 的守护 IP）
dig @1.1.1.1 +short A dsh.example.com  # 指定公共 DNS，排除本地缓存
```

| 结果 | 说明 |
|---|---|
| NS 还是旧服务商 | 域名迁移还没生效，继续等或检查 NS 是否改对 |
| NS 是 Cloudflare，但子域无记录 | 隧道域名没绑上，重跑 `cloudflared tunnel route dns` |
| 公共 DNS 有、本机没有 | 本地缓存，换网络/等 TTL |

**国内递归 DNS 缓存**：注册局改完 NS 后，`8.8.8.8` 可能几分钟就更新，而国内某些解析器要几十分钟。这期间**旧 NS 仍能正常应答**，不影响已有业务。

---

### 3.3 `www` 记录警告

**现象**：导入 DNS 记录时提示

> An A, AAAA or CNAME record for the **www** subdomain is required for **example.com** to resolve.

**处理**：**如果你不打算用这个域名放网站，直接忽略。** 这条只影响"根域能不能打开网页"。域名只用来跑隧道和邮箱时无需处理。

---

### 3.4 证书报错

**现象**：`NET::ERR_CERT_AUTHORITY_INVALID`、`SSL_ERROR_BAD_CERT_DOMAIN`、证书过期的红色警告。

**排查：**

- 刚绑定域名时，Cloudflare 签 Universal SSL 需要 **1–15 分钟**（新域名可能更久），期间浏览器会不认
- 确认那条 DNS 记录是**橙云（Proxied）**——灰云不走 Cloudflare，就没有它的证书
- 用命令看实际证书：

```bash
openssl s_client -connect dsh.example.com:443 -servername dsh.example.com </dev/null 2>/dev/null | openssl x509 -noout -subject -issuer -dates
```

- 如果 `issuer` 不是 Let's Encrypt / Google Trust Services / Cloudflare，说明你连的不是 Cloudflare 边缘

---

## 四、隧道与连接

### 4.1 `Error 1033` · `Cloudflare Tunnel error`

**现象**：手机打开域名，Cloudflare 的错误页面：

> You've requested a page on a website (...) that is on the Cloudflare network. The host (...) is configured as a Cloudflare Tunnel, and Cloudflare is currently unable to resolve it.

**含义**：这条 DNS 指向一个隧道，但**隧道后面没有任何在线的连接器**。

**按顺序排查：**

1. **你是不是在用临时隧道？**
   `cloudflared tunnel --url http://...`（`trycloudflare.com`）生成的是**一次性域名**，进程一重启域名就变，旧链接必然 1033。
   → 换命名隧道。

2. **连接器还活着吗？**
   ```bash
   cloudflared tunnel list        # 看有没有连接（CONNECTIONS 列）
   curl -s localhost:20242/metrics | grep ha_connections   # 正常是 4
   ```

3. **本机服务活着吗？**
   ```bash
   curl -I http://127.0.0.1:8790/
   ```

4. **常驻任务还在吗？**
   ```bash
   schtasks /Query /TN "CF Tunnel dsh" /V /FO LIST   # Windows
   systemctl status dsh-tunnel                        # Linux
   ```

5. **隧道是不是被删了？**
   `cloudflared tunnel list -d` 看看是不是在已删除列表里；DNS 记录还指着它就会 1033。

---

### 4.2 `502 Bad Gateway` / `521`/`522`/`523`

| 状态码 | 含义 | 处理 |
|---|---|---|
| **502** | Cloudflare 连上了隧道，但隧道连不上本地服务 | 本地服务没起 / 端口不对 / 服务只监听 `127.0.0.1` 但被改成了别的网卡 |
| **521** | 源站拒绝连接 | 同上，多半是本地服务没在监听 |
| **522** | 连接超时 | 防火墙拦截、端口写错 |
| **523** | 源站不可达 | DNS 或网络配置错误 |

**关键检查**：`config.yml` 里的 `service` 地址要和本地服务真实监听地址一致。

```bash
# Windows
Get-NetTCPConnection -State Listen | Where-Object {$_.LocalPort -eq 8790}
# Linux
ss -lntp | grep 8790
```

> 服务监听在 `0.0.0.0` 还是 `127.0.0.1` 都可以，只要端口对。

---

### 4.3 连接器起不来（QUIC 超时）

**现象**：命令行里反复出现

```
ERR Failed to dial a quic connection error="failed to dial to edge with quic: timeout: no recent network activity"
```

以及连通性预检报告：

```
ERROR: Allow outbound QUIC traffic on port 7844 or use HTTP2.
ERROR: Allow outbound TCP on port 7844.
```

**原因**：cloudflared 默认用 QUIC（UDP 7844）。公司网络、校园网、部分运营商常封 UDP。

**解法一：强制走 HTTP/2（TCP 443）**

```bash
cloudflared --protocol http2 --config config.yml tunnel run
```

写进常驻配置（Windows 计划任务的参数、Linux 的 `ExecStart`）里，避免每次手动加。

**解法二：改用 IP 出口/端口白名单**（需要网管配合）

- 放行出站 TCP 443
- 或者放行出站 UDP 7844

> 预检里 `region1` 通、`region2` 不通是常见现象——只要有一组通，隧道就能建立。

---

## 五、本机服务与令牌

### 5.1 `令牌不正确`，或一直要求登录

**现象**：令牌明明是从面板复制的，还是提示不对；或者每次打开都要重输。

**排查清单：**

1. **32 位大小写混合，iOS 输入框会自动把首字母大写**——永远**粘贴**，不要手打。
2. 粘贴时带上了**首尾空格或换行**（部分服务会 trim，部分不会）。
3. **令牌被轮换过**：检查服务端当前令牌值，和二维码/链接里的比对。
4. **Cookie 没种上**：`Set-Cookie` 里有 `Secure`（HTTPS 才会带），如果你用 `http://` 打开，Cookie 不会被保存。→ 必须走 HTTPS。
5. **iOS 的「添加到主屏幕」Web Clip 和 Safari 不共享 Cookie**——这是两套存储。在 Safari 里登录过，不代表 Web Clip 里也登录了。→ 用带令牌的链接进一次 Web Clip。

**验证令牌本身对不对**（在电脑上）：

```bash
curl -i -X POST -H "Host: dsh.example.com" -d "token=<令牌>" http://127.0.0.1:8790/api/unlock
# 正确 → 303 + Set-Cookie
# 错误 → 401
```

---

### 5.2 服务端只监听 127.0.0.1，局域网访问不了

隧道场景**不受影响**（cloudflared 在本机连 `127.0.0.1` 即可）。但如果你还想局域网直连，需要把服务绑到 `0.0.0.0`。

---

## 六、Windows 常驻

### 6.1 Windows 计划任务没跑起来

**现象**：`schtasks /Run` 之后没反应，或者状态 `Running` 但公网还是 502。

**排查：**

```powershell
# 看任务定义与上次结果
Get-ScheduledTask -TaskName "CF Tunnel dsh" | Select-Object State
Get-ScheduledTaskInfo -TaskName "CF Tunnel dsh" | Select-Object LastRunTime, LastTaskResult
```

- `LastTaskResult = 267009`（0x41301）表示**正在运行**，正常
- 非 0 且不是 267009 → 用完整路径手动跑一次，看报错：

```powershell
& "C:\ProgramData\cloudflared\cloudflared.exe" --config "C:\ProgramData\cloudflared\config.yml" tunnel run
```

**常见原因**：`SYSTEM` 账户读不到你的用户目录（`~/.cloudflared/*.json`）。**把凭证复制到 `C:\ProgramData\` 下，并让 `config.yml` 的 `credentials-file` 指向新位置。**

---

### 6.2 `cloudflared service install` 后反复自退

**现象**：装完 Windows 服务，服务状态反复 `Running → Stopped`，事件日志：

```
服务意外地终止，这种情况已经出现了 N 次。
```

**原因**：SCM 模式 + `--config` 参数组合不稳定（实测 2026.8.2 版本）。

**解法**：改用**计划任务**（SYSTEM / 开机启动 / 失效重试），文中[主文档 §5.6](../README.md#56-做成开机自启windows-的坑在这)给了完整脚本。

---

## 七、网络与代理（中国大陆）

### 7.1 偶尔打不开，刷新就好

**现象**：`ERR_CONNECTION_RESET`、`ERR_CONNECTION_CLOSED`，刷新或过几秒恢复。

**原因**：国内到 Cloudflare 的**部分边缘 IP 会被重置**，DNS 返回多个 IP，命中坏的那一个就打不开。

**处理：**

- 刷新几次（会换 IP）
- 看是不是某个固定 IP 总失败：

```bash
curl -sv --resolve dsh.example.com:443:104.21.7.253 https://dsh.example.com/ 2>&1 | head -20
```

- **根治**：换国内中转（主文档[§12](../README.md#十二什么时候该上更稳的国内方案)），或加一层自己的代理

---

### 7.2 系统代理导致隧道掉线

**现象**：原本好好的，某天开始 502；或者 `cloudflared` 日志里出现 `tshttpproxy: using proxy ...`。

**原因**：cloudflared 会**跟随系统代理**出网（Windows 上读注册表的 Internet 设置）。如果你开着 Clash / V2Ray 之类，代理规则一变，隧道可能就连不上 Cloudflare 了。

**处理：**

1. 代理软件里给 `*.cloudflare.com`、`*.argotunnel.com`、`*.workers.dev` 加**直连**规则
2. 或者把环境变量 / 系统代理关掉后重启隧道任务
3. 检查是否为偶发：

```powershell
schtasks /End /TN "CF Tunnel dsh"
schtasks /Run /TN "CF Tunnel dsh"
```

---

## 八、邮件突然收不到了

**这是本方案最有破坏力的风险**——为了给一个端口，把整域 NS 搬到 Cloudflare，结果漏了邮件记录。

**立刻判断：**

```bash
dig +short MX  example.com        # 应当有记录
dig +short TXT example.com        # 应当有 SPF（v=spf1 ...）
dig +short CNAME mail.example.com # 邮件客户端入口
```

**如果是空的**，说明记录没迁过去。**最快的止血**：把 NS 改回原服务商（几分钟到几十分钟生效），先恢复收信，再重新规划。

**如果记录都在，但客户端连不上**：检查那条 `mail` 记录的代理状态——**必须灰云（DNS only）**。

> 非 HTTP(S) 的服务（邮件、FTP、游戏、SSH、数据库）一律 DNS only。

**迁移前的标准动作**（3 分钟，能避免 90% 的事故）：

```bash
for t in A AAAA MX TXT CNAME; do echo "== $t =="; dig +short $t example.com; done
dig +short CNAME mail.example.com
dig +short TXT _dmarc.example.com
```

把这些结果抄下来，切完之后逐条比对。

---

## 九、诊断命令速查

```bash
# ── 本地服务 ──────────────────────────────
curl -I http://127.0.0.1:8790/                 # Windows 用 curl.exe，注意加 --noproxy '*'
ss -lntp | grep 8790                           # Linux；Windows 用 Get-NetTCPConnection

# ── 隧道 ─────────────────────────────────
cloudflared tunnel list                        # 隧道 + 连接数
cloudflared tunnel info <name>                 # 某个隧道的连接详情
curl -s localhost:20242/metrics | grep ha_connections   # 4 = 健康
cloudflared --config config.yml tunnel run     # 前台跑，看实时日志

# ── DNS ─────────────────────────────────
dig +short NS  example.com
dig +short A   dsh.example.com
dig @1.1.1.1 +short A dsh.example.com          # 排除本地缓存

# ── 公网 HTTPS ───────────────────────────
curl -I https://dsh.example.com/
curl -sv --resolve dsh.example.com:443:104.21.7.253 https://dsh.example.com/ 2>&1 | head -20

# ── 常驻 ─────────────────────────────────
schtasks /Query /TN "CF Tunnel dsh" /V /FO LIST    # Windows
systemctl status dsh-tunnel && journalctl -u dsh-tunnel -n 50   # Linux
```

> **Windows 上的一个坑**：如果你的机器开着系统代理，`curl` 会走代理，导致本地测试结果不可信。加 `--noproxy '*'` 强制直连。

---

## 十、还是不行？提 Issue 请带上这些

开 Issue 时附上下面这几项，能省掉一轮来回：

1. **你看到的完整报错**（截图或原文，别只说"打不开"）
2. **`cloudflared --version`**
3. **`cloudflared tunnel list` 的输出**（连接数）
4. **`config.yml`**（把隧道路径、UUID 打码）
5. **`curl -I http://127.0.0.1:<端口>/` 的结果**
6. **`dig +short NS <你的域名>` 的结果**
7. 系统与网络环境：Windows/macOS/Linux、是否在代理后面、是否公司网络

---

## 附：症状关键词（方便搜索）

网页打不开 / 手机打不开 / 隧道断开 / 1033 / 502 / 521 / 522 / 523 / 白屏 / 无法访问此网站 / 证书无效 / 不安全连接 / 一直要登录 / 令牌错误 / 中文乱码 / 无法上传 / 上传失败 / 超时 / 连接重置 / 代理 / 公司网络 / 邮件收不到 / MX 丢失 / SPF 失败 / 域名不生效 / NS 未生效 / 待验证 / Pending / 未激活
