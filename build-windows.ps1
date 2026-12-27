$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
dotnet run --project Tests/Rules.csproj
if ($LASTEXITCODE) { throw "Input tests failed" }
dotnet publish Windows/DeskPilot.csproj -c Release -r win-x64 --self-contained true -p:DebugType=None -p:DebugSymbols=false -o build/windows
if ($LASTEXITCODE) { throw "Publish failed" }
Push-Location Link
try {
    $oldOS = $env:GOOS
    $oldArch = $env:GOARCH
    $env:GOOS = "windows"
    $env:GOARCH = "amd64"
    go build -trimpath -buildvcs=false -ldflags="-s -w" -o ../build/windows/DeskPilotLink.exe .
    if ($LASTEXITCODE) { throw "Link build failed" }
} finally {
    $env:GOOS = $oldOS
    $env:GOARCH = $oldArch
    Pop-Location
}
Copy-Item Windows/Install.cmd build/windows
Copy-Item ThirdPartyNotices.txt build/windows
