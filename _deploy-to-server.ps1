# 把「百折不孬电台」整站部署到你自己的服务器（纯静态）
# 用法示例：
#   .\deploy-to-server.ps1 -Server 1.2.3.4 -User root -Path /www/wwwroot/bgm
#   .\deploy-to-server.ps1 -Server example.com -User deploy -Path /var/www/bgm -Port 2222 -Key C:\Users\me\.ssh\id_rsa
#   .\deploy-to-server.ps1 -Server 1.2.3.4 -User root -Path /www/wwwroot/bgm -PreviewOnly   # 只传试听片（约 35MB）

[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$Server,   # 服务器 IP 或域名
  [Parameter(Mandatory = $true)][string]$User,     # 登录用户名
  [Parameter(Mandatory = $true)][string]$Path,     # 服务器目标目录，如 /www/wwwroot/bgm
  [int]$Port = 22,
  [string]$Key = '',                               # 私钥路径，留空则用密码/agent
  [switch]$PreviewOnly,                            # 只上传页面 + 32 秒试听片
  [switch]$SkipAudio                                # 只上传页面与文档
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)  # 仓库根目录
$required = @('index.html', 'nav.html', 'credits.html')

Write-Host "== 1/4 校验本地文件 ==" -ForegroundColor Cyan
foreach ($f in $required) {
  $p = Join-Path $root $f
  if (-not (Test-Path $p)) { throw "缺少 $f —— 请先运行构建脚本生成页面" }
  Write-Host ("   OK  {0}  ({1:N1} KB)" -f $f, ((Get-Item $p).Length / 1KB))
}
$prevDir = Join-Path $root 'audio\preview'
if (-not (Test-Path $prevDir)) { throw "缺少 audio\preview —— 请先运行 make_previews.py 生成试听片" }
$prevCount = (Get-ChildItem $prevDir -File -Filter *.mp3).Count
Write-Host ("   OK  audio/preview  {0} 个试听片" -f $prevCount)

# 传输清单
$include = @('index.html', 'nav.html', 'credits.html', 'README.md', 'LICENSE-NOTES.md', '.nojekyll', 'audio/preview', 'docs')
if (-not ($PreviewOnly -or $SkipAudio)) { $include += @('audio/incompetech', 'audio/opengameart') }
$include += @('audio/manifest.json', 'audio/manifest_hosted.json')

Write-Host "== 2/4 打包（tar 流式传输，避免逐个文件往返）==" -ForegroundColor Cyan
$tarArgs = @('-c', '-f', '-') + $include
$tmp = Join-Path $env:TEMP ("bgm-deploy-{0}.tar" -f (Get-Date -Format 'yyyyMMddHHmmss'))
Push-Location $root
try {
  & tar.exe @tarArgs > $tmp
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $tmp)) { throw 'tar 打包失败' }
} finally { Pop-Location }
$mb = [math]::Round((Get-Item $tmp).Length / 1MB, 1)
Write-Host ("   包大小 {0} MB" -f $mb)

Write-Host "== 3/4 上传并解包到 $User@$Server`:$Path ==" -ForegroundColor Cyan
$sshCommon = @('-o', 'StrictHostKeyChecking=accept-new', '-p', "$Port")
if ($Key) { $sshCommon += @('-i', $Key) }
# 确保目标目录存在
& ssh @sshCommon "$User@$Server" "mkdir -p '$Path'"
if ($LASTEXITCODE -ne 0) { throw 'ssh 连接失败（检查地址/端口/密钥或密码）' }
# 通过 ssh 管道把 tar 直接解到目标目录
$scpArgs = @('-o', 'StrictHostKeyChecking=accept-new', '-P', "$Port")
if ($Key) { $scpArgs += @('-i', $Key) }
& ssh @sshCommon "$User@$Server" "tar -xf - -C '$Path' && du -sh '$Path' && ls '$Path' | head -20" < $tmp
if ($LASTEXITCODE -ne 0) { throw '远程解包失败' }
Remove-Item $tmp -Force

Write-Host "== 4/4 完成 ==" -ForegroundColor Green
Write-Host @"
下一步在服务器上：
  1) nginx 站点 root 指向：$Path
  2) 重载：nginx -t && systemctl reload nginx
  3) 浏览器打开你的域名，点分类第一首应在 ~1 秒内出声
详细配置见 docs/部署到自己的服务器.md（含 nginx 片段与 HTTPS 步骤）
"@
