<#
  RemindSync 官网 → GitHub Pages 一键部署
  ------------------------------------------------------------
  做的事：连通性检查 → 建立/整理本地 git 仓库 → 推送 main →
          调用 GitHub API 开启 Pages（main / 根目录）→ 等构建 → 校验线上地址

  用法（在本目录打开 PowerShell）：
      .\deploy-pages.ps1
      脚本会安全地提示输入 PAT（不回显、不落盘）。

  可选参数：
      -Token   <PAT>        直接传 PAT（不想交互时用；注意会留在命令行历史里）
      -Proxy   http://127.0.0.1:7890   走代理推送
      -Force                远端已有冲突提交时强制覆盖（会丢远端历史，慎用）
      -Owner / -Repo        默认 reaiwaris / RemindSync

  PAT 需要的权限（Fine-grained token，只选 RemindSync 这个仓库）：
      Contents: Read and write
      Pages:    Read and write
      Metadata: Read-only（自动带上）
  用 Classic token 则勾选 repo 一项即可。
#>
[CmdletBinding()]
param(
  [string]$Owner = 'reaiwaris',
  [string]$Repo  = 'RemindSync',
  [string]$Token,
  [string]$Proxy,
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

function Step($n, $m) { Write-Host "`n[$n] $m" -ForegroundColor Cyan }
function Ok($m)   { Write-Host "  OK  $m" -ForegroundColor Green }
function Info($m) { Write-Host "      $m" -ForegroundColor Gray }
function Warn($m) { Write-Host "  !   $m" -ForegroundColor Yellow }
function Fail($m) { Write-Host "  X   $m" -ForegroundColor Red }

$SiteDir = $PSScriptRoot
if (-not $SiteDir) { $SiteDir = Split-Path -Parent $MyInvocation.MyCommand.Definition }
Set-Location -LiteralPath $SiteDir

Write-Host "=== RemindSync 官网 → GitHub Pages ===" -ForegroundColor White
Info "仓库 $Owner/$Repo  →  站点 https://$Owner.github.io/$Repo/"

# ---------------------------------------------------------------- 1 网络
Step '1/5' '检查 GitHub 连通性'
$online = $false
try {
  $probe = @{ Uri = 'https://api.github.com/'; UseBasicParsing = $true; TimeoutSec = 12; UserAgent = 'RemindSync-deploy-script' }
  if ($Proxy) { $probe['Proxy'] = $Proxy }
  $resp = Invoke-WebRequest @probe
  $online = ($resp.StatusCode -ge 200 -and $resp.StatusCode -lt 500)
} catch {
  # 能拿到 HTTP 状态码（如 403 限流）也说明链路是通的
  if ($_.Exception.Response) { $online = $true }
}

if (-not $online) {
  Fail 'github.com:443 连不上，先解决网络再跑这个脚本。'
  Info '本机已装 Steam++（Watt Toolkit）：以管理员身份运行 → 勾选「GitHub」→ 一键加速，然后重试。'
  Info '有其它代理时：.\deploy-pages.ps1 -Proxy http://127.0.0.1:7890'
  exit 1
}
Ok 'GitHub 可达'

# ---------------------------------------------------------------- 2 PAT
if (-not $Token) {
  $sec = Read-Host -Prompt '粘贴 GitHub PAT（回车确认，输入不回显）' -AsSecureString
  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
  try   { $Token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
  finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}
$Token = ($Token -as [string])
if ($Token) { $Token = $Token.Trim() }
if (-not $Token) { Fail '没有提供 PAT，中止。'; exit 1 }
Ok '已取得 PAT（仅本次进程内存使用，不写入 git 配置）'

# ---------------------------------------------------------------- 3 仓库
Step '2/5' '准备本地仓库'
if (-not (Test-Path -LiteralPath (Join-Path $SiteDir '.git'))) {
  git init -q
  Ok '已初始化 git 仓库'
}
git config user.name  "$Owner" | Out-Null
git config user.email "$Owner@users.noreply.github.com" | Out-Null

git rev-parse --verify HEAD 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
  git add -A
  git commit -q -m 'docs: RemindSync 官网静态站'
  Ok '已创建首次提交'
} else {
  Ok "已有提交：$((git log --oneline -1))"
}
git branch -M main 2>$null | Out-Null

$originUrl = "https://github.com/$Owner/$Repo.git"
$existing = git remote get-url origin 2>$null
if ($LASTEXITCODE -ne 0) { git remote add origin $originUrl } else { git remote set-url origin $originUrl }
Ok "remote origin = $originUrl"

# ---------------------------------------------------------------- 4 推送
Step '3/5' '推送到 main'
$b64 = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("${Owner}:${Token}"))
$authArgs = @('-c', "http.extraHeader=Authorization: Basic $b64")
if ($Proxy) { $authArgs += @('-c', "http.proxy=$Proxy") }

& git @authArgs push -u origin main
if ($LASTEXITCODE -ne 0) {
  if ($Force) {
    Warn '推送失败，按 -Force 覆盖远端…'
    & git @authArgs push --force -u origin main
  } else {
    Fail '推送被拒绝。常见原因：远端仓库已有提交（例如建仓时生成的 README），与本地历史不一致。'
    Info '二选一：① 在 GitHub 网页删掉远端多余文件后重跑；② 确认可丢弃远端历史时加 -Force 重跑。'
    exit 1
  }
}
if ($LASTEXITCODE -ne 0) { Fail '推送失败，检查 PAT 权限（Contents: Read and write）或网络代理。'; exit 1 }
Ok "已推送 → https://github.com/$Owner/$Repo"

# ---------------------------------------------------------------- 5 Pages
Step '4/5' '开启 GitHub Pages（main / 根目录）'
$api = "https://api.github.com/repos/$Owner/$Repo/pages"
$headers = @{
  Authorization = "token $Token"
  Accept        = 'application/vnd.github+json'
  'User-Agent'  = 'RemindSync-deploy-script'
}
$irm = @{ Headers = $headers; UseBasicParsing = $true }
if ($Proxy) { $irm['Proxy'] = $Proxy }

$payload = @{ source = @{ branch = 'main'; path = '/' } } | ConvertTo-Json -Depth 5

$pagesExists = $false
try {
  $cur = Invoke-RestMethod -Uri $api @irm
  $pagesExists = $true
  Ok "Pages 已存在：$($cur.html_url)（分支 $($cur.source.branch) / $($cur.source.path)）"
} catch {
  $code = 0
  if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
  if ($code -eq 404) {
    try {
      $created = Invoke-RestMethod -Uri $api -Method Post -Body $payload -ContentType 'application/json' @irm
      Ok "已创建 Pages 站点：$($created.html_url)"
    } catch {
      $c2 = 0; if ($_.Exception.Response) { $c2 = [int]$_.Exception.Response.StatusCode }
      if ($c2 -eq 403 -or $c2 -eq 404) { Fail 'PAT 权限不足：需要 Contents 与 Pages 的 Read and write。'; exit 1 }
      Fail ("创建 Pages 失败：" + $_.Exception.Message); exit 1
    }
  } elseif ($code -eq 403) {
    Fail 'PAT 权限不足或已过期，无法访问 Pages 接口。'; exit 1
  } else {
    Warn ("查询 Pages 状态失败（HTTP $code）：" + $_.Exception.Message)
    Info '不影响代码推送，可稍后到仓库 Settings → Pages 手动选 main / (root)。'
  }
}

if ($pagesExists) {
  try { Invoke-RestMethod -Uri $api -Method Put -Body $payload -ContentType 'application/json' @irm | Out-Null; Ok '已确保源为 main / 根目录' }
  catch { Warn '更新 Pages 源失败，若非 main/(root) 请到 Settings → Pages 手动改。' }
}

# ---------------------------------------------------------------- 6 构建
Step '5/5' '等待构建并校验线上地址'
$buildApi = "$api/builds/latest"
$built = $false
for ($i = 1; $i -le 40; $i++) {
  Start-Sleep -Seconds 6
  try {
    $b = Invoke-RestMethod -Uri $buildApi @irm
    Info ("第 {0} 次查询：build {1} / {2}" -f $i, $b.status, $b.commit)
    if ($b.status -eq 'built') { $built = $true; break }
    if ($b.status -eq 'errored') { Fail 'Pages 构建失败，到仓库 Actions 页看日志。'; exit 1 }
  } catch { Info '构建记录还没生成，继续等…' }
}

$site = "https://$Owner.github.io/$Repo/"
$live = $false
for ($i = 1; $i -le 20; $i++) {
  try {
    $r = Invoke-WebRequest -Uri $site -UseBasicParsing -MaximumRedirection 3 -TimeoutSec 15
    if ($r.StatusCode -eq 200) { $live = $true; break }
  } catch {}
  Start-Sleep -Seconds 6
}

Write-Host ''
if ($live) {
  Ok "上线成功：$site"
} elseif ($built) {
  Warn "构建完成，但 $site 还返回非 200。CDN 生效可能要再等 1–2 分钟，稍后刷新。"
} else {
  Warn "推送已完成，构建仍在进行。1–2 分钟后访问：$site"
}
Write-Host "仓库：https://github.com/$Owner/$Repo" -ForegroundColor Gray
Write-Host '提示：首次开启 Pages 可能要求验证邮箱，去邮箱点一下确认链接即可。' -ForegroundColor Gray
