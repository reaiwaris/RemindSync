# 把本地仓库推送到 Gitee，并自动创建公开仓库。
#
# 用法（仓库根目录）：
#   powershell -ExecutionPolicy Bypass -File scripts\push-to-gitee.ps1 -User 你的用户名 -Token 你的私人令牌
#
# 令牌只在这条命令里用：脚本结束前会把 remote 改回不含令牌的地址。
# 推送完成后请到 Gitee「设置 → 私人令牌」把这个令牌删掉。

param(
    [Parameter(Mandatory = $true)][string]$User,
    [Parameter(Mandatory = $true)][string]$Token,
    [string]$Repo = 'RemindSync',
    [string]$Branch = 'main'
)

$ErrorActionPreference = 'Stop'
$api = 'https://gitee.com/api/v5'

Write-Host "1/4 创建仓库 $User/$Repo（公开）"
$body = @{
    access_token = $Token
    name         = $Repo
    private      = 'false'
    auto_init    = 'false'
    description  = 'RemindSync — 本地优先、端到端加密同步的待办与提醒应用（Flutter + Electron）。PolyForm Noncommercial License：可自由使用与修改，禁止商用。'
} | ConvertTo-Json

try {
    Invoke-RestMethod -Uri "$api/user/repos" -Method Post -Body $body -ContentType 'application/json' | Out-Null
    Write-Host "    已创建"
}
catch {
    $detail = $_.ErrorDetails.Message
    if ($detail -match 'already exists|已存在|已被占用') {
        Write-Host "    已存在，直接推送"
    }
    else {
        Write-Host "    创建失败：$detail" -ForegroundColor Yellow
        Write-Host "    如果仓库已经建好，可以忽略这一步继续。"
    }
}

Write-Host "2/4 配置 remote"
$authUrl = "https://${User}:${Token}@gitee.com/${User}/${Repo}.git"
$cleanUrl = "https://gitee.com/${User}/${Repo}.git"
$existing = git remote 2>$null
if ($existing -contains 'origin') { git remote set-url origin $authUrl } else { git remote add origin $authUrl }

Write-Host "3/4 上传安装包（Git LFS，约 211 MB）"
git lfs push --all origin $Branch

Write-Host "4/4 推送代码与标签"
git push -u origin $Branch
git push origin --tags

# 把令牌从 remote 地址里去掉
git remote set-url origin $cleanUrl

$giteeUser = (Invoke-RestMethod -Uri "$api/user?access_token=$Token" -Method Get).login
Write-Host ""
Write-Host "完成：https://gitee.com/$giteeUser/$Repo" -ForegroundColor Green
Write-Host "别忘了在 Gitee 设置里删除刚用过的私人令牌。"
