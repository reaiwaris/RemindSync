# 合并 发布/Windows 下的分卷压缩包，并校验大小。
#
# 用法（仓库根目录）：
#   powershell -ExecutionPolicy Bypass -File scripts\merge-windows-zip.ps1
#
# 为什么需要它：Windows 包 152 MB，超过代码托管平台单文件 100 MB 的上限，
# 仓库里存的是 .001 / .002 两个分卷。

$ErrorActionPreference = 'Stop'

$dir = Join-Path $PSScriptRoot '..\发布\Windows'
$parts = Get-ChildItem -Path $dir -Filter 'RemindSync-*-win-x64.zip.*' | Sort-Object Name

if ($parts.Count -eq 0) {
    Write-Host "没有找到分卷文件（$dir）" -ForegroundColor Yellow
    exit 1
}

$target = Join-Path $dir (($parts[0].Name -replace '\.\d{3}$', ''))

Write-Host "合并 $($parts.Count) 个分卷 → $(Split-Path $target -Leaf)"

$out = [System.IO.File]::Create($target)
try {
    foreach ($part in $parts) {
        Write-Host "  + $($part.Name) ($([math]::Round($part.Length / 1MB, 1)) MB)"
        $in = [System.IO.File]::OpenRead($part.FullName)
        try { $in.CopyTo($out) } finally { $in.Dispose() }
    }
}
finally {
    $out.Dispose()
}

$expected = 159109679
$actual = (Get-Item $target).Length

if ($actual -eq $expected) {
    Write-Host "OK  $([math]::Round($actual / 1MB, 1)) MB，大小与发布时一致" -ForegroundColor Green
    Write-Host "    解压后双击「启动 RemindSync.cmd」即可运行"
}
else {
    Write-Host "大小不符：$actual（应为 $expected），可能有一卷没下载完整" -ForegroundColor Red
    exit 2
}
