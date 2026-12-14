param([switch]$Test)
$ErrorActionPreference = 'Stop'
$framework = Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319'
$compiler = Join-Path $framework 'csc.exe'
$outDir = Join-Path $PSScriptRoot '..\dist\Windows'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$refs = @('System.dll','System.Core.dll','System.Drawing.dll','System.Windows.Forms.dll',
    'System.Web.Extensions.dll','System.Xaml.dll','WPF\PresentationCore.dll',
    'WPF\PresentationFramework.dll','WPF\WindowsBase.dll') |
    ForEach-Object { '/reference:' + (Join-Path $framework $_) }
$sources = (Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.cs' -File).FullName
function Build-QuotaFlow([string]$Name, [string]$Target, [string[]]$Files) {
    $path = Join-Path $outDir "$Name.exe"
    & $compiler /nologo /codepage:65001 /optimize+ /warnaserror+ /platform:x64 "/target:$Target" "/out:$path" @refs @Files
    if ($LASTEXITCODE -ne 0) { throw 'Compilation failed' }
    Write-Host $path
}
Build-QuotaFlow 'QuotaFlow' 'winexe' $sources
if ($Test) {
    $tests = Join-Path $PSScriptRoot 'Tests\Checks.cs'
    Build-QuotaFlow 'Checks' 'exe' ($sources + @($tests, '/main:QuotaFlow.Checks'))
    & (Join-Path $outDir 'Checks.exe')
    if ($LASTEXITCODE -ne 0) { throw 'Checks failed' }
}
