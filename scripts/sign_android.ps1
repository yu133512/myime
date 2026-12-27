<#
  给安卓正式包签名。首次运行会创建签名密钥，之后每次都用同一个密钥。

    pwsh -File scripts\sign_android.ps1 -Apk <未签名.apk> -Keystore <密钥.jks> -Out <正式包.apk>

  密码只在本窗口输入，只通过环境变量交给签名工具，不写入文件。
  密钥或密码丢失后，新包无法覆盖安装旧包，请把两者分开备份。
#>
param(
    [Parameter(Mandatory)][string]$Apk,
    [Parameter(Mandatory)][string]$Keystore,
    [Parameter(Mandatory)][string]$Out
)
$ErrorActionPreference = 'Stop'
$alias = 'myime'

function Read-Password([string]$Prompt) {
    $secure = Read-Host $Prompt -AsSecureString
    [System.Net.NetworkCredential]::new('', $secure).Password
}

$Apk = (Resolve-Path -LiteralPath $Apk).Path
$Keystore = [IO.Path]::GetFullPath($Keystore)
$Out = [IO.Path]::GetFullPath($Out)
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')).TrimEnd('\') + '\'
if ($Keystore.StartsWith($repo, [StringComparison]::OrdinalIgnoreCase)) { throw '密钥不能放在代码仓库里。' }

if (-not $env:JAVA_HOME) { $env:JAVA_HOME = Join-Path $env:ProgramFiles 'Android\Android Studio\jbr' }
$keytool = Join-Path $env:JAVA_HOME 'bin\keytool.exe'
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
$apksigner = Get-ChildItem (Join-Path $sdk 'build-tools\*\apksigner.bat') |
    Sort-Object { [version]($_.Directory.Name -replace '-.*') } | Select-Object -Last 1 -ExpandProperty FullName
if (-not (Test-Path -LiteralPath $keytool) -or -not $apksigner) { throw '找不到 keytool 或 apksigner，请先安装 Android Studio 和 build-tools。' }

$partial = "$Out.partial"
try {
    if (Test-Path -LiteralPath $Keystore) {
        $env:MYIME_KEY_PASSWORD = Read-Password '输入签名密码'
    } else {
        Write-Host "将创建签名密钥：$Keystore"
        $env:MYIME_KEY_PASSWORD = Read-Password '设置签名密码（至少 8 位，只用英文字母、数字和符号）'
        if ($env:MYIME_KEY_PASSWORD -notmatch '^[\x21-\x7E]{8,}$') { throw '密码至少 8 位，只能用英文字母、数字和符号，不能有空格。' }
        if ((Read-Password '再输入一次') -cne $env:MYIME_KEY_PASSWORD) { throw '两次输入的密码不一致，没有创建密钥。' }
        New-Item -ItemType Directory -Force -Path (Split-Path $Keystore) | Out-Null
        & $keytool -genkeypair -keystore $Keystore -storetype PKCS12 -alias $alias -keyalg RSA -keysize 4096 `
            -validity 36500 -dname 'CN=MyIME' -storepass:env MYIME_KEY_PASSWORD
        if ($LASTEXITCODE -ne 0) { throw '创建密钥失败。' }
    }

    New-Item -ItemType Directory -Force -Path (Split-Path $Out) | Out-Null
    & $apksigner sign --ks $Keystore --ks-key-alias $alias --ks-pass env:MYIME_KEY_PASSWORD `
        --v4-signing-enabled false --out $partial $Apk
    if ($LASTEXITCODE -ne 0) { throw '签名失败，请确认密码正确。' }
    $report = & $apksigner verify --verbose --print-certs $partial
    if ($LASTEXITCODE -ne 0) { throw '签名校验失败。' }
    Move-Item -LiteralPath $partial -Destination $Out -Force
} finally {
    Remove-Item Env:MYIME_KEY_PASSWORD -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial }
}

Write-Host "`n已生成正式包：$Out" -ForegroundColor Green
$report | Select-String 'certificate SHA-256' | ForEach-Object { Write-Host $_.Line }
Write-Host "请备份密钥文件和密码，两者分开保存：$Keystore" -ForegroundColor Yellow
