# Ofertownia na Windows: uruchamia ./ofertownia.sh w WSL2 (Windows Subsystem for Linux).
#
# Użycie (PowerShell, w katalogu ofertownia-platform):
#   .\ofertownia.ps1 <komenda> [argumenty]       np. .\ofertownia.ps1 setup
#
# Wszystkie argumenty trafiają bez zmian do ./ofertownia.sh. Skrypt działa w Linuksie, więc ścieżki
# do plików podawaj w formie linuksowej (np. /mnt/c/Users/...), a nie C:\Users\...

$ErrorActionPreference = 'Stop'

if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    Write-Host 'Ten skrypt potrzebuje WSL2 z dystrybucją Linuksa (np. Ubuntu).'
    Write-Host 'Instalacja: uruchom PowerShell jako administrator, wpisz "wsl --install" i uruchom komputer ponownie.'
    Write-Host 'Potem w Ubuntu zainstaluj git, gh, python3 i curl, a w Docker Desktop włącz integrację z WSL2.'
    exit 1
}

Write-Host 'Uruchamiam ./ofertownia.sh w WSL2. Wygodniej jest pracować od razu w terminalu Ubuntu.'

Push-Location -LiteralPath $PSScriptRoot
try {
    & wsl.exe --exec bash ./ofertownia.sh @args
    $exitCode = $LASTEXITCODE
}
finally {
    Pop-Location
}
exit $exitCode
